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

    func upload(localURL: URL, remotePath: String) async throws {
        let data = try Data(contentsOf: localURL)
        var buffer = ByteBufferAllocator().buffer(capacity: data.count)
        buffer.writeBytes(data)
        let payload = buffer
        try await client.withFile(filePath: remotePath, flags: [.write, .create, .truncate]) { file in
            try await file.write(payload)
        }
    }

    func download(remotePath: String, localURL: URL) async throws {
        let buffer = try await client.withFile(filePath: remotePath, flags: .read) { file in
            try await file.readAll()
        }
        try Data(buffer.readableBytesView).write(to: localURL, options: .atomic)
    }

    func exists(_ path: String) async -> Bool {
        (try? await client.getAttributes(at: path)) != nil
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
