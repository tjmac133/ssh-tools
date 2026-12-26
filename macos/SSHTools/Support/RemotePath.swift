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
                if let last = parts.last, last != ".." {
                    parts.removeLast()
                } else if !isAbsolute {
                    parts.append("..")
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

    /// 解析终端 OSC 7 上报的目录。常见格式是 `file://主机/路径`，也可能直接给绝对路径。
    static func directoryReportedByTerminal(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("file:") {
            guard let url = URL(string: trimmed) else { return nil }
            let path = url.path.removingPercentEncoding ?? url.path
            guard path.hasPrefix("/") else { return nil }
            return normalize(path)
        }

        if trimmed.hasPrefix("/") {
            return normalize(trimmed.removingPercentEncoding ?? trimmed)
        }
        return nil
    }

    /// 从常见窗口标题里取出目录，例如 `user@host: ~/src` 或 `user@host:/var/log`。
    static func directoryHint(fromTerminalTitle title: String) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") {
            return trimmed
        }

        guard let colon = trimmed.lastIndex(of: ":") else { return nil }
        let suffix = trimmed[trimmed.index(after: colon)...]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if suffix.hasPrefix("/") || suffix.hasPrefix("~") {
            return suffix
        }
        return nil
    }

    /// 把 `~/path` 展开成家目录下的绝对路径。
    static func expandHome(_ path: String, home: String) -> String {
        if path == "~" {
            return home
        }
        if path.hasPrefix("~/") {
            return join(home, String(path.dropFirst(2)))
        }
        return path
    }
}
