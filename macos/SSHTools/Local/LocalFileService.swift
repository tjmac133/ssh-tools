import Foundation

/// 本地控制台会话的文件浏览与文本编辑操作。
enum LocalFileService {
    static func list(directory: String) throws -> (resolvedPath: String, items: [RemoteFileItem]) {
        let expanded = (directory as NSString).expandingTildeInPath
        let resolvedURL = URL(fileURLWithPath: expanded).standardizedFileURL
        let resolvedPath = resolvedURL.path

        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .fileSizeKey,
            .contentModificationDateKey
        ]
        let urls = try FileManager.default.contentsOfDirectory(
            at: resolvedURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        )

        var items: [RemoteFileItem] = []
        for url in urls {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let permissions = (attrs?[.posixPermissions] as? NSNumber)?.uint32Value
            let isDir = values?.isDirectory ?? false
            let size = values?.fileSize.map { UInt64(max($0, 0)) }
            items.append(
                RemoteFileItem(
                    name: url.lastPathComponent,
                    path: url.path,
                    isDirectory: isDir,
                    size: isDir ? nil : size,
                    permissions: permissions,
                    modifiedAt: values?.contentModificationDate
                )
            )
        }

        let sorted = items.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return (resolvedPath, sorted)
    }

    static func readText(path: String, maxBytes: Int = 1_500_000) throws -> String {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        if let size = attrs[.size] as? NSNumber, size.intValue > maxBytes {
            throw SSHToolsError.fileTooLarge(maxBytes)
        }
        let raw = try Data(contentsOf: url)
        if raw.contains(0) {
            throw SSHToolsError.notTextFile
        }
        guard let text = String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: .isoLatin1) else {
            throw SSHToolsError.notTextFile
        }
        return text
    }

    static func writeText(path: String, text: String) throws {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    static func copyFile(from sourceURL: URL, to destinationPath: String) throws {
        let destURL = URL(fileURLWithPath: (destinationPath as NSString).expandingTildeInPath)
        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destURL)
    }

    static func createDirectory(at path: String) throws {
        let expanded = (path as NSString).expandingTildeInPath
        try FileManager.default.createDirectory(atPath: expanded, withIntermediateDirectories: true)
    }

    static func createEmptyFile(at path: String) throws {
        let expanded = (path as NSString).expandingTildeInPath
        if !FileManager.default.createFile(atPath: expanded, contents: Data()) {
            throw SSHToolsError.transferFailed("无法创建文件：\(path)")
        }
    }

    static func rename(from oldPath: String, to newPath: String) throws {
        let oldExpanded = (oldPath as NSString).expandingTildeInPath
        let newExpanded = (newPath as NSString).expandingTildeInPath
        try FileManager.default.moveItem(atPath: oldExpanded, toPath: newExpanded)
    }

    static func delete(path: String) throws {
        let expanded = (path as NSString).expandingTildeInPath
        try FileManager.default.removeItem(atPath: expanded)
    }

    static func chmod(path: String, permissions: UInt32) throws {
        let expanded = (path as NSString).expandingTildeInPath
        try FileManager.default.setAttributes([.posixPermissions: Int(permissions)], ofItemAtPath: expanded)
    }
}
