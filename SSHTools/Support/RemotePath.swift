import Foundation

/// 远端 POSIX 路径工具。SFTP 路径一律按 `/` 处理。
enum RemotePath {
    static func normalize(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "." {
            return "."
        }

        let isAbsolute = trimmed.hasPrefix("/")
        var parts: [String] = []
        for piece in trimmed.split(separator: "/", omittingEmptySubsequences: true) {
            if piece == "." {
                continue
            }
            if piece == ".." {
                if !parts.isEmpty {
                    parts.removeLast()
                }
                continue
            }
            parts.append(String(piece))
        }

        if parts.isEmpty {
            return isAbsolute ? "/" : "."
        }
        let joined = parts.joined(separator: "/")
        return isAbsolute ? "/\(joined)" : joined
    }

    static func join(_ directory: String, _ name: String) -> String {
        if name.hasPrefix("/") {
            return normalize(name)
        }
        if directory == "/" {
            return normalize("/\(name)")
        }
        if directory == "." || directory.isEmpty {
            return normalize(name)
        }
        return normalize("\(directory)/\(name)")
    }

    static func parent(of path: String) -> String {
        let normalized = normalize(path)
        if normalized == "/" || normalized == "." {
            return normalized
        }
        guard let index = normalized.lastIndex(of: "/") else {
            return "."
        }
        if index == normalized.startIndex {
            return "/"
        }
        return String(normalized[..<index])
    }

    static func fileName(of path: String) -> String {
        let normalized = normalize(path)
        if normalized == "/" {
            return "/"
        }
        return normalized.split(separator: "/").last.map(String.init) ?? normalized
    }
}
