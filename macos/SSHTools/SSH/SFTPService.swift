import Citadel
import Foundation
import NIOCore

/// 一条 SSH 连接上的 SFTP 操作：浏览、读写文本、上传下载。
actor SFTPService {
    private let client: SFTPClient

    init(client: SFTPClient) {
        self.client = client
    }

    func realPath(_ path: String) async throws -> String {
        try await client.getRealPath(atPath: path)
    }

    func list(directory: String) async throws -> (resolvedPath: String, items: [RemoteFileItem]) {
        let resolved = try await client.getRealPath(atPath: directory)
        let listings = try await client.listDirectory(atPath: resolved)
        var items: [RemoteFileItem] = []

        for listing in listings {
            for component in listing.components {
                let name = component.filename
                if name == "." || name == ".." {
                    continue
                }
                let path = RemotePath.join(resolved, name)
                let isDir = await resolveIsDirectory(component, path: path)
                items.append(
                    RemoteFileItem(
                        name: name,
                        path: path,
                        isDirectory: isDir,
                        size: component.attributes.size,
                        permissions: component.attributes.permissions,
                        modifiedAt: component.attributes.accessModificationTime?.modificationTime
                    )
                )
            }
        }

        let sorted = items.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return (resolved, sorted)
    }

    func readText(path: String, maxBytes: Int = 1_500_000) async throws -> String {
        let attributes = try await client.getAttributes(at: path)
        if let size = attributes.size, size > UInt64(maxBytes) {
            throw SSHToolsError.fileTooLarge(maxBytes)
        }

        let data = try await client.withFile(filePath: path, flags: .read) { file in
            try await file.readAll()
        }
        let raw = Data(data.readableBytesView)
        if raw.contains(0) {
            throw SSHToolsError.notTextFile
        }
        guard let text = String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: .isoLatin1) else {
            throw SSHToolsError.notTextFile
        }
        return text
    }

    func writeText(path: String, text: String) async throws {
        var buffer = ByteBufferAllocator().buffer(capacity: text.utf8.count)
        buffer.writeString(text)
        let payload = buffer
        try await client.withFile(filePath: path, flags: [.write, .create, .truncate]) { file in
            try await file.write(payload)
        }
    }

    func upload(
        localURL: URL,
        remotePath: String,
        onProgress: (@Sendable (UInt64, UInt64, Bool) -> Void)? = nil
    ) async throws {
        let attrs = try FileManager.default.attributesOfItem(atPath: localURL.path)
        let totalSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let partPath = "\(remotePath).sshtools.part"
        let chunkSize = 256 * 1024

        // 检查远端是否存在未完成的临时分片文件，满足条件则自动从断点续传。
        var offset: UInt64 = 0
        var resumed = false
        if totalSize > 0,
           let partAttrs = try? await client.getAttributes(at: partPath),
           let existingSize = partAttrs.size,
           existingSize > 0,
           existingSize < totalSize {
            offset = existingSize
            resumed = true
        }

        let handle = try FileHandle(forReadingFrom: localURL)
        defer { try? handle.close() }
        if offset > 0 {
            try handle.seek(toOffset: offset)
        }

        let openFlags: SFTPOpenFileFlags = resumed ? [.write, .create] : [.write, .create, .truncate]
        try await client.withFile(filePath: partPath, flags: openFlags) { file in
            onProgress?(offset, totalSize, resumed)
            if totalSize == 0 {
                return
            }
            while offset < totalSize {
                if Task.isCancelled { throw CancellationError() }
                guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else {
                    break
                }
                var buffer = ByteBufferAllocator().buffer(capacity: chunk.count)
                buffer.writeBytes(chunk)
                let payload = buffer
                try await file.write(payload, at: offset)
                offset += UInt64(chunk.count)
                onProgress?(offset, totalSize, resumed)
            }
        }

        // 传输完成后原子替换为最终目标文件。
        if (try? await client.getAttributes(at: remotePath)) != nil {
            try? await client.remove(at: remotePath)
        }
        try await client.rename(at: partPath, to: remotePath)
    }

    func download(
        remotePath: String,
        localURL: URL,
        onProgress: (@Sendable (UInt64, UInt64, Bool) -> Void)? = nil
    ) async throws {
        let remoteAttrs = try await client.getAttributes(at: remotePath)
        let totalSize = remoteAttrs.size ?? 0
        let partURL = URL(fileURLWithPath: "\(localURL.path).sshtools.part")
        let chunkSize: UInt32 = 256 * 1024

        var offset: UInt64 = 0
        var resumed = false
        if totalSize > 0,
           FileManager.default.fileExists(atPath: partURL.path),
           let localAttrs = try? FileManager.default.attributesOfItem(atPath: partURL.path),
           let existingSize = (localAttrs[.size] as? NSNumber)?.uint64Value,
           existingSize > 0,
           existingSize < totalSize {
            offset = existingSize
            resumed = true
        } else {
            FileManager.default.createFile(atPath: partURL.path, contents: nil)
        }

        let handle = try FileHandle(forWritingTo: partURL)
        defer { try? handle.close() }
        if resumed {
            try handle.seek(toOffset: offset)
        } else {
            try handle.truncate(atOffset: 0)
        }

        try await client.withFile(filePath: remotePath, flags: .read) { file in
            onProgress?(offset, totalSize, resumed)
            while true {
                if Task.isCancelled { throw CancellationError() }
                let buffer = try await file.read(from: offset, length: chunkSize)
                let readable = buffer.readableBytes
                if readable == 0 {
                    break
                }
                let data = Data(buffer.readableBytesView)
                try handle.write(contentsOf: data)
                offset += UInt64(readable)
                onProgress?(offset, max(totalSize, offset), resumed)
                if totalSize > 0 && offset >= totalSize {
                    break
                }
            }
        }

        try handle.synchronize()
        if FileManager.default.fileExists(atPath: localURL.path) {
            try FileManager.default.removeItem(at: localURL)
        }
        try FileManager.default.moveItem(at: partURL, to: localURL)
    }

    /// 递归下载远端目录到本地（跳过软链接防止死循环，每个文件自动复用分块断点续传）。
    func downloadDirectory(
        remotePath: String,
        localURL: URL,
        onProgress: (@Sendable (Int, Int, String) -> Void)? = nil
    ) async throws -> Int {
        var subdirs: [String] = []
        var files: [(remotePath: String, relativePath: String)] = []
        try await collectDirectoryEntries(
            remoteDir: remotePath,
            relativePrefix: "",
            subdirs: &subdirs,
            files: &files
        )

        try FileManager.default.createDirectory(at: localURL, withIntermediateDirectories: true)
        for relDir in subdirs {
            let dirURL = localURL.appendingPathComponent(relDir, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        }

        let total = files.count
        onProgress?(0, total, "")
        for (index, entry) in files.enumerated() {
            if Task.isCancelled { throw CancellationError() }
            let targetFileURL = localURL.appendingPathComponent(entry.relativePath, isDirectory: false)
            let parentDir = targetFileURL.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: parentDir.path) {
                try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
            }
            onProgress?(index, total, entry.relativePath)
            try await download(remotePath: entry.remotePath, localURL: targetFileURL)
            onProgress?(index + 1, total, entry.relativePath)
        }
        return total
    }

    private func collectDirectoryEntries(
        remoteDir: String,
        relativePrefix: String,
        subdirs: inout [String],
        files: inout [(remotePath: String, relativePath: String)]
    ) async throws {
        if Task.isCancelled { throw CancellationError() }
        let listings = try await client.listDirectory(atPath: remoteDir)
        for listing in listings {
            for component in listing.components {
                let name = component.filename
                if name == "." || name == ".." { continue }
                let mode = (component.attributes.permissions ?? 0) & 0o170000
                let isSymlink = component.longname.hasPrefix("l") || mode == 0o120000
                if isSymlink { continue }

                let childRemote = RemotePath.join(remoteDir, name)
                let childRel = relativePrefix.isEmpty ? name : "\(relativePrefix)/\(name)"
                let isRealDir = component.longname.hasPrefix("d") || mode == 0o040000
                if isRealDir {
                    subdirs.append(childRel)
                    try await collectDirectoryEntries(
                        remoteDir: childRemote,
                        relativePrefix: childRel,
                        subdirs: &subdirs,
                        files: &files
                    )
                } else {
                    files.append((remotePath: childRemote, relativePath: childRel))
                }
            }
        }
    }

    func exists(_ path: String) async -> Bool {
        (try? await client.getAttributes(at: path)) != nil
    }

    func createDirectory(at path: String) async throws {
        try await client.createDirectory(atPath: path)
    }

    func createEmptyFile(at path: String) async throws {
        let empty = ByteBufferAllocator().buffer(capacity: 0)
        try await client.withFile(filePath: path, flags: [.write, .create, .truncate]) { file in
            try await file.write(empty)
        }
    }

    func rename(from oldPath: String, to newPath: String) async throws {
        try await client.rename(at: oldPath, to: newPath)
    }

    func delete(path: String, isDirectory: Bool) async throws {
        if !isDirectory {
            try await client.remove(at: path)
            return
        }
        try await removeDirectoryRecursively(at: path)
    }

    func chmod(path: String, permissions: UInt32) async throws {
        var attributes = SFTPFileAttributes()
        attributes.permissions = permissions
        try await client.setAttributes(at: path, to: attributes)
    }

    private func removeDirectoryRecursively(at dirPath: String) async throws {
        let listings = try await client.listDirectory(atPath: dirPath)
        for listing in listings {
            for component in listing.components {
                let name = component.filename
                if name == "." || name == ".." { continue }
                let childPath = RemotePath.join(dirPath, name)
                let isRealDir = component.longname.hasPrefix("d")
                    || ((component.attributes.permissions ?? 0) & 0o170000) == 0o040000
                if isRealDir {
                    try await removeDirectoryRecursively(at: childPath)
                } else {
                    try await client.remove(at: childPath)
                }
            }
        }
        try await client.rmdir(at: dirPath)
    }

    func close() async {
        try? await client.close()
    }

    private func resolveIsDirectory(_ component: SFTPPathComponent, path: String) async -> Bool {
        if component.longname.hasPrefix("d") {
            return true
        }
        if let permissions = component.attributes.permissions {
            let fileType = permissions & 0o170000
            if fileType == 0o040000 {
                return true
            }
            if fileType == 0o120000 {
                return await isSymlinkTargetDirectory(path: path)
            }
        }
        if component.longname.hasPrefix("l") {
            return await isSymlinkTargetDirectory(path: path)
        }
        return false
    }

    private func isSymlinkTargetDirectory(path: String) async -> Bool {
        guard let targetAttrs = try? await client.getAttributes(at: path),
              let permissions = targetAttrs.permissions else {
            return false
        }
        return (permissions & 0o170000) == 0o040000
    }
}
