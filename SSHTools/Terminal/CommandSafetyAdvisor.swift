import Foundation

/// 高危命令检测与实时命令联想。
enum CommandSafetyAdvisor {
    private struct DangerRule {
        let regex: NSRegularExpression
        let warning: String
    }

    private static let dangerRules: [DangerRule] = {
        func make(_ pattern: String, _ warning: String) -> DangerRule? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
            return DangerRule(regex: regex, warning: warning)
        }

        return [
            make(#"\brm\s+-[a-z]*r[a-z]*f[a-z]*\s+(/(\s|$)|/\*|\*|\.|~)"#, "高危操作：正在输入递归强制删除命令，请仔细确认目标路径！"),
            make(#"\brm\s+-[a-z]*f[a-z]*r[a-z]*\s+(/(\s|$)|/\*|\*|\.|~)"#, "高危操作：正在输入递归强制删除命令，请仔细确认目标路径！"),
            make(#"\b(mkfs\.[a-z0-9]+|fdisk|parted)\b"#, "高危操作：磁盘格式化/分区命令可能导致数据不可逆丢失！"),
            make(#"\bdd\s+if="#, "高危操作：dd 写入目标若填错将直接覆写磁盘数据！"),
            make(#"\b(shutdown|reboot|poweroff|halt|init\s+0|init\s+6)\b"#, "高危操作：该命令将重启或关闭主机，请确认业务影响！"),
            make(#"\bchmod\s+-R\s+777\s+/"#, "高危操作：递归修改根目录权限会破坏系统安全与服务运行！"),
            make(#"\b(drop\s+database|drop\s+table|truncate\s+table)\b"#, "高危操作：正在执行破坏性数据库删除语句！"),
            make(#">\s*/dev/sd[a-z]"#, "高危操作：正在直接覆写块设备！")
        ].compactMap { $0 }
    }()

    /// 检查当前输入行是否命中高危命令规则。
    static func warning(for input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4 else { return nil }
        let range = NSRange(location: 0, length: (trimmed as NSString).length)
        for rule in dangerRules {
            if rule.regex.firstMatch(in: trimmed, range: range) != nil {
                return rule.warning
            }
        }
        return nil
    }

    /// 根据当前正在输入的命令前缀，匹配最多 4 条常用命令提醒。
    static func suggestions(for input: String, snippets: [CommandSnippet], limit: Int = 4) -> [CommandSnippet] {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return [] }
        let lower = trimmed.lowercased()

        let prefixMatches = snippets.filter { snippet in
            snippet.command.lowercased().hasPrefix(lower) && snippet.command.lowercased() != lower
        }
        let containsMatches = snippets.filter { snippet in
            !prefixMatches.contains(snippet) && (
                snippet.command.lowercased().contains(lower)
                    || snippet.title.lowercased().contains(lower)
            )
        }
        return Array((prefixMatches + containsMatches).prefix(limit))
    }
}
