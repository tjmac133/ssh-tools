import AppKit
import Foundation

/// 控制台预设主题。
enum TerminalThemeID: String, Codable, CaseIterable, Identifiable, Sendable {
    case oneDark
    case tokyoNight
    case dracula
    case solarizedDark
    case nord
    case githubLight

    var id: String { rawValue }

    var theme: TerminalTheme {
        switch self {
        case .oneDark:
            return TerminalTheme(
                id: self,
                name: "One Dark Pro",
                backgroundHex: "#1E222A",
                foregroundHex: "#ABB2BF",
                cursorHex: "#528BFF",
                selectionHex: "#3E4451",
                ansiPaletteHex: [
                    "#282C34", "#E06C75", "#98C379", "#E5C07B",
                    "#61AFEF", "#C678DD", "#56B6C2", "#ABB2BF",
                    "#5C6370", "#F47067", "#A7DA8C", "#F0C674",
                    "#7CC4FA", "#D68CEB", "#6CD4E0", "#FFFFFF"
                ]
            )
        case .tokyoNight:
            return TerminalTheme(
                id: self,
                name: "Tokyo Night",
                backgroundHex: "#1A1B26",
                foregroundHex: "#C0CAF5",
                cursorHex: "#7AA2F7",
                selectionHex: "#33467C",
                ansiPaletteHex: [
                    "#15161E", "#F7768E", "#9ECE6A", "#E0AF68",
                    "#7AA2F7", "#BB9AF7", "#7DCFFF", "#A9B1D6",
                    "#414868", "#FF899D", "#B9F27C", "#FF9E64",
                    "#8DB0FF", "#C7A9FF", "#97E2FF", "#C0CAF5"
                ]
            )
        case .dracula:
            return TerminalTheme(
                id: self,
                name: "Dracula",
                backgroundHex: "#282A36",
                foregroundHex: "#F8F8F2",
                cursorHex: "#FF79C6",
                selectionHex: "#44475A",
                ansiPaletteHex: [
                    "#21222C", "#FF5555", "#50FA7B", "#F1FA8C",
                    "#BD93F9", "#FF79C6", "#8BE9FD", "#F8F8F2",
                    "#6272A4", "#FF6E6E", "#69FF94", "#FFFFA5",
                    "#D6ACFF", "#FF92DF", "#A4FFFF", "#FFFFFF"
                ]
            )
        case .solarizedDark:
            return TerminalTheme(
                id: self,
                name: "Solarized Dark",
                backgroundHex: "#002B36",
                foregroundHex: "#93A1A1",
                cursorHex: "#2AA198",
                selectionHex: "#073642",
                ansiPaletteHex: [
                    "#073642", "#DC322F", "#859900", "#B58900",
                    "#268BD2", "#D33682", "#2AA198", "#EEE8D5",
                    "#586E75", "#CB4B16", "#657B83", "#839496",
                    "#93A1A1", "#6C71C4", "#2AA198", "#FDF6E3"
                ]
            )
        case .nord:
            return TerminalTheme(
                id: self,
                name: "Nord",
                backgroundHex: "#2E3440",
                foregroundHex: "#D8DEE9",
                cursorHex: "#88C0D0",
                selectionHex: "#434C5E",
                ansiPaletteHex: [
                    "#3B4252", "#BF616A", "#A3BE8C", "#EBCB8B",
                    "#81A1C1", "#B48EAD", "#88C0D0", "#E5E9F0",
                    "#4C566A", "#D06F79", "#B1D196", "#F0D399",
                    "#88C0D0", "#C895BF", "#8FBCBB", "#ECEFF4"
                ]
            )
        case .githubLight:
            return TerminalTheme(
                id: self,
                name: "GitHub Light",
                backgroundHex: "#FFFFFF",
                foregroundHex: "#24292F",
                cursorHex: "#0969DA",
                selectionHex: "#DDF4FF",
                ansiPaletteHex: [
                    "#24292F", "#CF222E", "#1A7F37", "#9A6700",
                    "#0969DA", "#8250DF", "#1B7C83", "#6E7781",
                    "#57606A", "#A40E26", "#2DA44E", "#BF8700",
                    "#218BFF", "#A475F9", "#3192AA", "#8C959F"
                ]
            )
        }
    }
}

/// 终端完整配色方案。
struct TerminalTheme: Equatable, Sendable {
    let id: TerminalThemeID
    let name: String
    let backgroundHex: String
    let foregroundHex: String
    let cursorHex: String
    let selectionHex: String
    let ansiPaletteHex: [String]

    var backgroundColor: NSColor { Self.nsColor(from: backgroundHex) }
    var foregroundColor: NSColor { Self.nsColor(from: foregroundHex) }
    var cursorColor: NSColor { Self.nsColor(from: cursorHex) }
    var selectionColor: NSColor { Self.nsColor(from: selectionHex) }

    /// 供 SwiftTerm `installColors` 使用的 16-bit RGB 元组（0...65535）。
    var ansiRGB16: [(r: UInt16, g: UInt16, b: UInt16)] {
        ansiPaletteHex.map { Self.rgb16(from: $0) }
    }

    static func rgb8(from hex: String) -> (r: UInt8, g: UInt8, b: UInt8) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else {
            return (0, 0, 0)
        }
        return (
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF)
        )
    }

    static func rgb16(from hex: String) -> (r: UInt16, g: UInt16, b: UInt16) {
        let c = rgb8(from: hex)
        return (UInt16(c.r) * 257, UInt16(c.g) * 257, UInt16(c.b) * 257)
    }

    static func nsColor(from hex: String) -> NSColor {
        let c = rgb8(from: hex)
        return NSColor(
            srgbRed: CGFloat(c.r) / 255.0,
            green: CGFloat(c.g) / 255.0,
            blue: CGFloat(c.b) / 255.0,
            alpha: 1.0
        )
    }
}

/// 终端输出关键词高亮分类。
enum HighlightRuleKind: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case errors
    case warnings
    case success
    case network

    var id: String { rawValue }

    var title: String {
        switch self {
        case .errors:
            return "错误 / 失败（红色）"
        case .warnings:
            return "警告 / 超时（黄色）"
        case .success:
            return "成功 / 正常（绿色）"
        case .network:
            return "IP 地址与 HTTP 状态码（青/红）"
        }
    }
}

/// 常用命令提醒条目。
struct CommandSnippet: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var title: String
    var command: String
    var category: String
    var detail: String
    var isDangerous: Bool
    var isBuiltIn: Bool

    init(
        id: UUID = UUID(),
        title: String,
        command: String,
        category: String,
        detail: String = "",
        isDangerous: Bool = false,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.title = title
        self.command = command
        self.category = category
        self.detail = detail
        self.isDangerous = isDangerous
        self.isBuiltIn = isBuiltIn
    }

    static let builtInSnippets: [CommandSnippet] = [
        CommandSnippet(title: "查看磁盘占用", command: "df -h", category: "系统与磁盘", detail: "按人类可读格式展示各挂载点剩余空间", isBuiltIn: true),
        CommandSnippet(title: "统计当前目录大小", command: "du -sh * | sort -hr | head -n 20", category: "系统与磁盘", detail: "找出当前目录下占用空间最大的前 20 项", isBuiltIn: true),
        CommandSnippet(title: "查看内存占用", command: "free -h", category: "系统与磁盘", detail: "查看 Linux 总内存、可用内存与 Swap", isBuiltIn: true),
        CommandSnippet(title: "按 CPU 排序进程", command: "ps aux --sort=-%cpu | head -n 15", category: "进程与服务", detail: "排查 CPU 占用最高的进程", isBuiltIn: true),
        CommandSnippet(title: "按内存排序进程", command: "ps aux --sort=-%mem | head -n 15", category: "进程与服务", detail: "排查内存占用最高的进程", isBuiltIn: true),
        CommandSnippet(title: "查看 systemd 服务状态", command: "systemctl status ", category: "进程与服务", detail: "填入服务名查看运行状态与最近日志", isBuiltIn: true),
        CommandSnippet(title: "实时追踪 systemd 日志", command: "journalctl -f -n 100 -u ", category: "日志排查", detail: "填入服务名实时跟踪最近 100 行日志", isBuiltIn: true),
        CommandSnippet(title: "实时追踪日志文件", command: "tail -f -n 200 ", category: "日志排查", detail: "持续输出文件末尾新增日志", isBuiltIn: true),
        CommandSnippet(title: "检索错误日志", command: "grep -rnE \"ERROR|WARN|Exception|FATAL\" .", category: "日志排查", detail: "在当前目录递归搜索常见错误关键字", isBuiltIn: true),
        CommandSnippet(title: "查看监听端口", command: "ss -tulnp || lsof -iTCP -sTCP:LISTEN -n -P", category: "网络诊断", detail: "列出本机所有正在监听的 TCP/UDP 端口及进程", isBuiltIn: true),
        CommandSnippet(title: "测试接口响应与耗时", command: "curl -i -w \"\\n耗时: %{time_total}s\\n\" ", category: "网络诊断", detail: "打印响应头与总请求耗时", isBuiltIn: true),
        CommandSnippet(title: "查看网卡与 IP", command: "ip -br addr || ifconfig", category: "网络诊断", detail: "快速查看主机网卡状态与 IP 地址", isBuiltIn: true),
        CommandSnippet(title: "查看运行中容器", command: "docker ps --format \"table {{.Names}}\\t{{.Status}}\\t{{.Ports}}\"", category: "Docker", detail: "简洁展示容器名、状态与端口映射", isBuiltIn: true),
        CommandSnippet(title: "查看容器实时日志", command: "docker logs -f --tail 100 ", category: "Docker", detail: "填入容器名追踪最新日志", isBuiltIn: true),
        CommandSnippet(title: "查看容器资源占用", command: "docker stats --no-stream", category: "Docker", detail: "一次性输出所有容器 CPU 与内存占用", isBuiltIn: true),
        CommandSnippet(title: "按文件名查找", command: "find . -maxdepth 4 -iname \"*关键词*\"", category: "文件操作", detail: "在当前目录 4 层以内忽略大小写搜索文件", isBuiltIn: true),
        CommandSnippet(title: "打包压缩目录", command: "tar -czvf archive.tar.gz ", category: "文件操作", detail: "将目标目录打包为 gzip 压缩包", isBuiltIn: true),
        CommandSnippet(title: "重启服务（注意影响）", command: "sudo systemctl restart ", category: "进程与服务", detail: "会短暂中断目标服务连接", isDangerous: true, isBuiltIn: true)
    ]
}

/// 工作区面板布局方向（终端与目录/工具面板的排列方式）。
enum WorkspaceLayoutMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case horizontal // 终端在左，目录在右
    case vertical   // 终端在上，目录在下

    var id: String { rawValue }

    var title: String {
        switch self {
        case .horizontal:
            return "左右分栏"
        case .vertical:
            return "上下分栏"
        }
    }
}

/// 大模型接口协议格式。
enum LLMAPIProtocol: String, Codable, CaseIterable, Identifiable, Sendable {
    case openAIChatCompletions
    case openAIResponses
    case anthropicMessages

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openAIChatCompletions:
            return "OpenAI Chat Completions 格式"
        case .openAIResponses:
            return "OpenAI Responses API 格式"
        case .anthropicMessages:
            return "Anthropic Messages 格式"
        }
    }
}

/// 大模型命令查询配置（API Key 仅保存在本机 Keychain，不写入此模型）。
struct LLMCommandConfig: Codable, Equatable, Sendable {
    var providerID: String = "openai"
    var apiProtocol: LLMAPIProtocol = .openAIChatCompletions
    var baseURL: String = "https://api.openai.com/v1"
    var model: String = "gpt-4o-mini"
    /// 是否已授权将 AI 查询到的非高危命令自动写入控制台。
    var allowAutoWriteToTerminal: Bool = false
    /// 是否在自动写入后直接发送回车执行（仅对非高危命令生效）。
    var autoExecuteAfterWrite: Bool = false

    init(
        providerID: String = "openai",
        apiProtocol: LLMAPIProtocol = .openAIChatCompletions,
        baseURL: String = "https://api.openai.com/v1",
        model: String = "gpt-4o-mini",
        allowAutoWriteToTerminal: Bool = false,
        autoExecuteAfterWrite: Bool = false
    ) {
        self.providerID = providerID
        self.apiProtocol = apiProtocol
        self.baseURL = baseURL
        self.model = model
        self.allowAutoWriteToTerminal = allowAutoWriteToTerminal
        self.autoExecuteAfterWrite = autoExecuteAfterWrite
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.providerID = try container.decodeIfPresent(String.self, forKey: .providerID) ?? "custom"
        self.apiProtocol = try container.decodeIfPresent(LLMAPIProtocol.self, forKey: .apiProtocol) ?? .openAIChatCompletions
        self.baseURL = try container.decodeIfPresent(String.self, forKey: .baseURL) ?? "https://api.openai.com/v1"
        self.model = try container.decodeIfPresent(String.self, forKey: .model) ?? "gpt-4o-mini"
        self.allowAutoWriteToTerminal = try container.decodeIfPresent(Bool.self, forKey: .allowAutoWriteToTerminal) ?? false
        self.autoExecuteAfterWrite = try container.decodeIfPresent(Bool.self, forKey: .autoExecuteAfterWrite) ?? false
    }
}

/// 终端外观、高亮规则与自定义命令持久化模型。
struct TerminalPreferencesSnapshot: Codable, Sendable {
    var selectedThemeID: TerminalThemeID = .oneDark
    var fontSize: Double = 13
    var highlightingEnabled: Bool = true
    var enabledHighlightKinds: [HighlightRuleKind] = HighlightRuleKind.allCases
    var dangerousCommandWarningEnabled: Bool = true
    var customSnippets: [CommandSnippet] = []
    var workspaceLayout: WorkspaceLayoutMode = .horizontal
    var sidePanelWidth: Double = 360
    var bottomPanelHeight: Double = 260
    var llmConfig: LLMCommandConfig?
}

/// 全局共享的终端偏好设置。
@MainActor
final class TerminalPreferences: ObservableObject {
    static let shared = TerminalPreferences()

    @Published var selectedThemeID: TerminalThemeID {
        didSet { persist() }
    }
    @Published var fontSize: Double {
        didSet { persist() }
    }
    @Published var highlightingEnabled: Bool {
        didSet { persist() }
    }
    @Published var enabledHighlightKinds: Set<HighlightRuleKind> {
        didSet { persist() }
    }
    @Published var dangerousCommandWarningEnabled: Bool {
        didSet { persist() }
    }
    @Published var customSnippets: [CommandSnippet] {
        didSet { persist() }
    }
    @Published var workspaceLayout: WorkspaceLayoutMode {
        didSet { persist() }
    }
    @Published var sidePanelWidth: Double {
        didSet { persist() }
    }
    @Published var bottomPanelHeight: Double {
        didSet { persist() }
    }
    @Published var llmConfig: LLMCommandConfig {
        didSet { persist() }
    }
    @Published private(set) var lastModifiedAt: Date?

    private let fileURL: URL
    private var isLoading = false

    init(fileURL: URL = AppDirectories.terminalPreferencesURL) {
        self.fileURL = fileURL
        let snapshot = Self.loadSnapshot(from: fileURL)
        self.isLoading = true
        self.selectedThemeID = snapshot.selectedThemeID
        self.fontSize = min(max(snapshot.fontSize, 10), 24)
        self.highlightingEnabled = snapshot.highlightingEnabled
        self.enabledHighlightKinds = Set(snapshot.enabledHighlightKinds)
        self.dangerousCommandWarningEnabled = snapshot.dangerousCommandWarningEnabled
        self.customSnippets = snapshot.customSnippets
        self.workspaceLayout = snapshot.workspaceLayout
        self.sidePanelWidth = min(max(snapshot.sidePanelWidth, 240), 900)
        self.bottomPanelHeight = min(max(snapshot.bottomPanelHeight, 160), 650)
        self.llmConfig = snapshot.llmConfig ?? LLMCommandConfig()
        self.isLoading = false
    }

    var currentTheme: TerminalTheme {
        selectedThemeID.theme
    }

    var allSnippets: [CommandSnippet] {
        customSnippets + CommandSnippet.builtInSnippets
    }

    var highlightConfig: OutputHighlightConfig {
        OutputHighlightConfig(
            enabled: highlightingEnabled,
            kinds: enabledHighlightKinds
        )
    }

    func toggleHighlightKind(_ kind: HighlightRuleKind) {
        if enabledHighlightKinds.contains(kind) {
            enabledHighlightKinds.remove(kind)
        } else {
            enabledHighlightKinds.insert(kind)
        }
    }

    func addCustomSnippet(title: String, command: String, category: String, detail: String, isDangerous: Bool) {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty, !trimmedCmd.isEmpty else { return }
        let cat = category.trimmingCharacters(in: .whitespacesAndNewlines)
        let snippet = CommandSnippet(
            title: trimmedTitle,
            command: trimmedCmd,
            category: cat.isEmpty ? "自定义" : cat,
            detail: detail.trimmingCharacters(in: .whitespacesAndNewlines),
            isDangerous: isDangerous,
            isBuiltIn: false
        )
        customSnippets.insert(snippet, at: 0)
    }

    func deleteCustomSnippet(id: UUID) {
        customSnippets.removeAll { $0.id == id }
    }

    func makeSnapshot() -> TerminalPreferencesSnapshot {
        TerminalPreferencesSnapshot(
            selectedThemeID: selectedThemeID,
            fontSize: fontSize,
            highlightingEnabled: highlightingEnabled,
            enabledHighlightKinds: Array(enabledHighlightKinds),
            dangerousCommandWarningEnabled: dangerousCommandWarningEnabled,
            customSnippets: customSnippets,
            workspaceLayout: workspaceLayout,
            sidePanelWidth: sidePanelWidth,
            bottomPanelHeight: bottomPanelHeight,
            llmConfig: llmConfig
        )
    }

    func applySnapshot(_ snapshot: TerminalPreferencesSnapshot) {
        isLoading = true
        selectedThemeID = snapshot.selectedThemeID
        fontSize = min(max(snapshot.fontSize, 10), 24)
        highlightingEnabled = snapshot.highlightingEnabled
        enabledHighlightKinds = Set(snapshot.enabledHighlightKinds)
        dangerousCommandWarningEnabled = snapshot.dangerousCommandWarningEnabled
        // 合并自定义命令，避免覆盖本机已添加的条目
        var existingIDs = Set(customSnippets.map(\.id))
        for snippet in snapshot.customSnippets where existingIDs.insert(snippet.id).inserted {
            customSnippets.append(snippet)
        }
        workspaceLayout = snapshot.workspaceLayout
        sidePanelWidth = min(max(snapshot.sidePanelWidth, 240), 900)
        bottomPanelHeight = min(max(snapshot.bottomPanelHeight, 160), 650)
        if let incomingLLM = snapshot.llmConfig {
            llmConfig = incomingLLM
        }
        isLoading = false
        persist()
    }

    private func persist() {
        guard !isLoading else { return }
        let snapshot = TerminalPreferencesSnapshot(
            selectedThemeID: selectedThemeID,
            fontSize: fontSize,
            highlightingEnabled: highlightingEnabled,
            enabledHighlightKinds: Array(enabledHighlightKinds),
            dangerousCommandWarningEnabled: dangerousCommandWarningEnabled,
            customSnippets: customSnippets,
            workspaceLayout: workspaceLayout,
            sidePanelWidth: sidePanelWidth,
            bottomPanelHeight: bottomPanelHeight,
            llmConfig: llmConfig
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
        lastModifiedAt = Date()
    }

    private static func loadSnapshot(from url: URL) -> TerminalPreferencesSnapshot {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(TerminalPreferencesSnapshot.self, from: data) else {
            return TerminalPreferencesSnapshot()
        }
        return decoded
    }
}
