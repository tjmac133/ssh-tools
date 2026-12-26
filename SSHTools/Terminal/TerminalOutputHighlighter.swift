import Foundation

/// 高亮引擎配置快照，可跨线程安全传递。
struct OutputHighlightConfig: Equatable, Sendable {
    var enabled: Bool
    var kinds: Set<HighlightRuleKind>
}

/// 在终端输出字节流中注入 ANSI 关键词高亮，同时保护已有转义序列与全屏 TUI 程序。
final class TerminalOutputHighlighter: @unchecked Sendable {
    private var inAlternateScreen = false

    private struct Rule {
        let kind: HighlightRuleKind
        let regex: NSRegularExpression
        let ansiPrefix: String
    }

    private static let resetCode = "\u{1B}[0m"

    private static let rules: [Rule] = {
        func make(_ kind: HighlightRuleKind, _ pattern: String, _ prefix: String, caseInsensitive: Bool = false) -> Rule? {
            let options: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
            return Rule(kind: kind, regex: regex, ansiPrefix: prefix)
        }

        return [
            // 错误 / 严重失败：亮红粗体
            make(
                .errors,
                #"\b(FATAL|PANIC|CRITICAL|ERROR|ERR|FAILED|FAILURE|EXCEPTION|TRACEBACK|SEGFAULT)\b|Permission denied|Connection refused|No such file or directory"#,
                "\u{1B}[1;91m"
            ),
            // 警告 / 超时：亮黄粗体
            make(
                .warnings,
                #"\b(WARNING|WARN|DEPRECATED|TIMEOUT|TIMED OUT)\b"#,
                "\u{1B}[1;93m",
                caseInsensitive: true
            ),
            // 成功 / 正常状态：亮绿粗体
            make(
                .success,
                #"\b(SUCCESS|SUCCEEDED|PASSED|HEALTHY|CONNECTED|ACTIVE \(running\))\b"#,
                "\u{1B}[1;92m"
            ),
            // HTTP 4xx / 5xx 状态码：红底白字 / 亮红
            make(
                .network,
                #"(?<=HTTP/\d(?:\.\d)?\s)(?:4\d{2}|5\d{2})\b"#,
                "\u{1B}[1;91m"
            ),
            // IPv4 地址：青色
            make(
                .network,
                #"\b(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)\b"#,
                "\u{1B}[36m"
            )
        ].compactMap { $0 }
    }()

    /// 匹配 ANSI CSI / OSC 转义序列，避免改写控制指令内部文本。
    private static let ansiEscapeRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\u{1B}(?:\[[0-?]*[ -/]*[@-~]|\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\))"#
    )

    func process(_ bytes: [UInt8], config: OutputHighlightConfig) -> [UInt8] {
        guard config.enabled, !config.kinds.isEmpty, !bytes.isEmpty else {
            return bytes
        }
        guard let text = String(bytes: bytes, encoding: .utf8) else {
            return bytes
        }

        // 检测交替屏幕缓冲（vim / top / htop / less / tmux 等），全屏 TUI 下不注入高亮。
        if text.contains("\u{1B}[?1049h") || text.contains("\u{1B}[?47h") || text.contains("\u{1B}[?1047h") {
            inAlternateScreen = true
            return bytes
        }
        if text.contains("\u{1B}[?1049l") || text.contains("\u{1B}[?47l") || text.contains("\u{1B}[?1047l") {
            inAlternateScreen = false
            return bytes
        }
        if inAlternateScreen {
            return bytes
        }

        let activeRules = Self.rules.filter { config.kinds.contains($0.kind) }
        guard !activeRules.isEmpty else { return bytes }

        let transformed = highlightPreservingANSI(text, rules: activeRules)
        if transformed == text {
            return bytes
        }
        return Array(transformed.utf8)
    }

    func reset() {
        inAlternateScreen = false
    }

    private func highlightPreservingANSI(_ text: String, rules: [Rule]) -> String {
        guard let escapeRegex = Self.ansiEscapeRegex else {
            return applyRules(to: text, rules: rules)
        }
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        let escapes = escapeRegex.matches(in: text, range: fullRange)

        if escapes.isEmpty {
            return applyRules(to: text, rules: rules)
        }

        var result = ""
        result.reserveCapacity(text.count + 32)
        var cursor = 0
        for match in escapes {
            if match.range.location > cursor {
                let plain = nsText.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                result.append(applyRules(to: plain, rules: rules))
            }
            result.append(nsText.substring(with: match.range))
            cursor = match.range.location + match.range.length
        }
        if cursor < nsText.length {
            let tail = nsText.substring(with: NSRange(location: cursor, length: nsText.length - cursor))
            result.append(applyRules(to: tail, rules: rules))
        }
        return result
    }

    private func applyRules(to plain: String, rules: [Rule]) -> String {
        guard !plain.isEmpty else { return plain }
        let nsPlain = plain as NSString
        let length = nsPlain.length
        let fullRange = NSRange(location: 0, length: length)

        // 收集所有非重叠高亮区间，按先后顺序优先匹配前面的规则。
        var spans: [(range: NSRange, prefix: String)] = []
        for rule in rules {
            let matches = rule.regex.matches(in: plain, range: fullRange)
            for match in matches where match.range.length > 0 {
                let overlaps = spans.contains { existing in
                    NSIntersectionRange(existing.range, match.range).length > 0
                }
                if !overlaps {
                    spans.append((match.range, rule.ansiPrefix))
                }
            }
        }

        guard !spans.isEmpty else { return plain }
        spans.sort { $0.range.location < $1.range.location }

        var output = ""
        output.reserveCapacity(plain.count + spans.count * 12)
        var cursor = 0
        for span in spans {
            if span.range.location > cursor {
                output.append(nsPlain.substring(with: NSRange(location: cursor, length: span.range.location - cursor)))
            }
            output.append(span.prefix)
            output.append(nsPlain.substring(with: span.range))
            output.append(Self.resetCode)
            cursor = span.range.location + span.range.length
        }
        if cursor < length {
            output.append(nsPlain.substring(with: NSRange(location: cursor, length: length - cursor)))
        }
        return output
    }
}
