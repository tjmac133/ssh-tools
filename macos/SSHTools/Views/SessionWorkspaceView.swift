import AppKit
import SwiftUI

/// 单个标签：状态条、终端、文件浏览器、远端编辑器、命令提醒。
struct SessionWorkspaceView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var controller: SSHSessionController
    @ObservedObject private var preferences = TerminalPreferences.shared

    @State private var dragStartPanelSize: CGFloat?
    @State private var editorHeight: CGFloat = 220
    @State private var dragStartEditorHeight: CGFloat?

    private var hasAuxiliaryPanel: Bool {
        controller.activePanel != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            statusBar
            Divider()
            GeometryReader { geometry in
                let totalWidth = geometry.size.width
                let totalHeight = geometry.size.height

                if preferences.workspaceLayout == .horizontal {
                    HStack(spacing: 0) {
                        terminalPane
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        if hasAuxiliaryPanel {
                            let maxSide = max(240, totalWidth - 280)
                            let panelWidth = min(max(CGFloat(preferences.sidePanelWidth), 240), maxSide)

                            WorkspaceResizeHandle(
                                axis: .horizontal,
                                onDragChanged: { delta in
                                    let base = dragStartPanelSize ?? panelWidth
                                    if dragStartPanelSize == nil {
                                        dragStartPanelSize = base
                                    }
                                    let next = min(max(base - delta, 240), maxSide)
                                    preferences.sidePanelWidth = Double(next)
                                },
                                onDragEnded: {
                                    dragStartPanelSize = nil
                                },
                                onDoubleClick: {
                                    preferences.sidePanelWidth = 360
                                }
                            )

                            auxiliaryPanels(isHorizontalLayout: true)
                                .frame(width: panelWidth, height: totalHeight)
                        }
                    }
                } else {
                    VStack(spacing: 0) {
                        terminalPane
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        if hasAuxiliaryPanel {
                            let maxBottom = max(160, totalHeight - 180)
                            let panelHeight = min(max(CGFloat(preferences.bottomPanelHeight), 160), maxBottom)

                            WorkspaceResizeHandle(
                                axis: .vertical,
                                onDragChanged: { delta in
                                    let base = dragStartPanelSize ?? panelHeight
                                    if dragStartPanelSize == nil {
                                        dragStartPanelSize = base
                                    }
                                    let next = min(max(base - delta, 160), maxBottom)
                                    preferences.bottomPanelHeight = Double(next)
                                },
                                onDragEnded: {
                                    dragStartPanelSize = nil
                                },
                                onDoubleClick: {
                                    preferences.bottomPanelHeight = 260
                                }
                            )

                            auxiliaryPanels(isHorizontalLayout: false)
                                .frame(width: totalWidth, height: panelHeight)
                        }
                    }
                }
            }
            .coordinateSpace(name: "workspaceSplit")
        }
        .sheet(item: $controller.hostKeyPrompt) { prompt in
            HostKeyPromptView(prompt: prompt) { accepted in
                controller.resolveHostKey(accepted: accepted)
            }
            .interactiveDismissDisabled()
        }
        .sheet(item: $controller.credentialPrompt) { prompt in
            CredentialPromptView(prompt: prompt) { value, remember in
                controller.resolveCredential(value, remember: remember)
            }
            .interactiveDismissDisabled()
        }
        .alert("放弃未保存的修改？", isPresented: Binding(
            get: { controller.pendingOpenPath != nil },
            set: { if !$0 { controller.cancelPendingOpenFile() } }
        )) {
            Button("取消", role: .cancel) {
                controller.cancelPendingOpenFile()
            }
            Button("放弃并打开", role: .destructive) {
                controller.confirmDiscardAndOpenPendingFile()
            }
        } message: {
            Text("当前打开的远端文件有未保存的更改，打开新文件将丢失这些修改。")
        }
    }

    private var statusBar: some View {
        HStack {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            Text(statusText)
                .font(.callout)
            if let branch = controller.currentGitBranch {
                Button {
                    controller.refreshGitBranch()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.caption2)
                        Text(branch)
                            .font(.system(.caption, design: .monospaced))
                            .fontWeight(.medium)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .foregroundStyle(.purple)
                    .background(Color.purple.opacity(0.14))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("当前 Git 分支：\(branch)（点击刷新）")
            }
            Spacer()
            Button {
                model.duplicateTab(controller)
            } label: {
                Label("新会话", systemImage: "plus.rectangle.on.rectangle")
            }
            .help(controller.isLocal ? "再开一个本地终端会话" : "对当前主机再开一个独立会话")
            themeMenu
            Toggle("命令", isOn: Binding(
                get: { controller.activePanel == .commands },
                set: { controller.selectPanel($0 ? .commands : nil) }
            ))
                .toggleStyle(.button)
                .help(controller.activePanel == .commands ? "收起命令助手" : "查看命令助手与 AI 查命令")
            Toggle("系统信息", isOn: Binding(
                get: { controller.activePanel == .hostMonitor },
                set: { controller.selectPanel($0 ? .hostMonitor : nil) }
            ))
                .toggleStyle(.button)
                .help(controller.activePanel == .hostMonitor ? "收起系统信息" : "查看 CPU、内存、磁盘、网络")
            Toggle("文件", isOn: Binding(
                get: { controller.activePanel == .files },
                set: { controller.selectPanel($0 ? .files : nil) }
            ))
                .toggleStyle(.button)
                .help(controller.activePanel == .files ? "收起文件目录" : "展开文件目录")
            Button {
                preferences.workspaceLayout = preferences.workspaceLayout == .horizontal ? .vertical : .horizontal
            } label: {
                Image(systemName: preferences.workspaceLayout == .horizontal ? "rectangle.split.1x2" : "rectangle.split.2x1")
            }
            .help(preferences.workspaceLayout == .horizontal ? "切换为上下分栏（终端在上，目录在下）" : "切换为左右分栏（终端在左，目录在右）")
            if case .disconnected = controller.state {
                Button(controller.isLocal ? "重新启动" : "重新连接") { controller.reconnect() }
            }
            if case .failed = controller.state {
                Button("重试") { controller.reconnect() }
            }
            Button(controller.isLocal ? "结束" : "断开") { controller.disconnect() }
                .disabled(!controller.isConnected)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(bannerBackground)
    }

    private var themeMenu: some View {
        Menu {
            Section("控制台主题") {
                ForEach(TerminalThemeID.allCases) { themeID in
                    Button {
                        preferences.selectedThemeID = themeID
                    } label: {
                        if preferences.selectedThemeID == themeID {
                            Label(themeID.theme.name, systemImage: "checkmark")
                        } else {
                            Text(themeID.theme.name)
                        }
                    }
                }
            }

            Divider()

            Section("字号（当前 \(Int(preferences.fontSize)) pt）") {
                Button("增大字号") {
                    preferences.fontSize = min(preferences.fontSize + 1, 24)
                }
                Button("减小字号") {
                    preferences.fontSize = max(preferences.fontSize - 1, 10)
                }
                Button("恢复默认字号") {
                    preferences.fontSize = 13
                }
            }

            Divider()

            Section("信息突出显示") {
                Toggle("启用关键词高亮", isOn: $preferences.highlightingEnabled)
                ForEach(HighlightRuleKind.allCases) { kind in
                    Toggle(kind.title, isOn: Binding(
                        get: { preferences.enabledHighlightKinds.contains(kind) },
                        set: { _ in preferences.toggleHighlightKind(kind) }
                    ))
                    .disabled(!preferences.highlightingEnabled)
                }
            }

            Divider()

            Toggle("高危命令输入提醒", isOn: $preferences.dangerousCommandWarningEnabled)
        } label: {
            Label("主题", systemImage: "paintpalette")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("切换控制台主题、字号、高亮与提醒")
    }

    private func commandWarningBanner(_ warning: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.white)
            Text(warning)
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(.white)
            Spacer()
            Button {
                controller.dismissCommandWarning()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.red.opacity(0.88))
    }

    private func inlineUsageHintBar(_ hint: CommandUsageHint) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "lightbulb.fill")
                .font(.caption)
                .foregroundStyle(.yellow)
            Text(hint.command)
                .font(.system(.caption, design: .monospaced))
                .fontWeight(.semibold)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.16))
                .clipShape(RoundedRectangle(cornerRadius: 4))
            Text(hint.syntax)
                .font(.system(.caption, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.tail)
                .help(hint.syntax)
            Divider()
                .frame(height: 12)
            Text(hint.flagsSummary)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(hint.flagsSummary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Color.yellow.opacity(0.08))
    }

    private var inlineArgumentSuggestionsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("参数补全：")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(controller.inlineArgumentSuggestions) { arg in
                    Button {
                        controller.applyArgumentSuggestion(arg)
                    } label: {
                        HStack(spacing: 4) {
                            Text(arg.token)
                                .font(.system(.caption, design: .monospaced))
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.accentColor)
                            Text(arg.description)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.12))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("点击原地补全参数：\(arg.token)（\(arg.description)）")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
        }
        .background(Color.green.opacity(0.05))
    }

    private var inlineSuggestionsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("写法推荐：")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(controller.inlineCommandSuggestions) { snippet in
                    Button {
                        controller.applyInlineSuggestion(snippet)
                    } label: {
                        HStack(spacing: 4) {
                            Text(snippet.title)
                                .font(.caption)
                            Text(snippet.command)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.12))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("点击写入控制台（不自动回车）：\(snippet.command)")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
        }
        .background(Color.secondary.opacity(0.08))
    }

    private var terminalPane: some View {
        VStack(spacing: 0) {
            if let warning = controller.commandWarning {
                commandWarningBanner(warning)
            }
            if let hint = controller.inlineCommandHint {
                inlineUsageHintBar(hint)
                Divider()
            }
            if !controller.inlineArgumentSuggestions.isEmpty {
                inlineArgumentSuggestionsBar
                Divider()
            }
            if !controller.inlineCommandSuggestions.isEmpty {
                inlineSuggestionsBar
            }
            TerminalHostView(
                controller: controller,
                theme: preferences.currentTheme,
                fontSize: preferences.fontSize
            )
        }
    }

    @ViewBuilder
    private func auxiliaryPanels(isHorizontalLayout: Bool) -> some View {
        switch controller.activePanel {
        case .commands:
            CommandAssistantView(controller: controller, preferences: preferences)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .hostMonitor:
            HostMonitorView(controller: controller)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .files:
            if isHorizontalLayout {
                VStack(spacing: 0) {
                    FileBrowserView(controller: controller)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if controller.editorPath != nil {
                        WorkspaceResizeHandle(
                            axis: .vertical,
                            onDragChanged: { delta in
                                let base = dragStartEditorHeight ?? editorHeight
                                if dragStartEditorHeight == nil {
                                    dragStartEditorHeight = base
                                }
                                editorHeight = min(max(base - delta, 120), 460)
                            },
                            onDragEnded: {
                                dragStartEditorHeight = nil
                            },
                            onDoubleClick: {
                                editorHeight = 220
                            }
                        )
                        RemoteEditorView(controller: controller)
                            .frame(height: editorHeight)
                    }
                }
            } else {
                HStack(spacing: 0) {
                    FileBrowserView(controller: controller)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if controller.editorPath != nil {
                        Divider()
                        RemoteEditorView(controller: controller)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        case nil:
            EmptyView()
        }
    }

    private var statusText: String {
        switch controller.state {
        case .idle:
            return "未连接"
        case .connecting:
            return controller.bannerMessage ?? "正在连接…"
        case .connected:
            return controller.isLocal ? controller.connectionSummary : "已连接 \(controller.connectionSummary)"
        case .disconnected(let reason), .failed(let reason):
            return reason
        }
    }

    private var statusColor: Color {
        switch controller.state {
        case .connected:
            return .green
        case .connecting:
            return .orange
        case .disconnected, .failed:
            return .red
        case .idle:
            return .secondary
        }
    }

    private var bannerBackground: Color {
        switch controller.state {
        case .disconnected, .failed:
            return Color.red.opacity(0.12)
        default:
            return Color.clear
        }
    }
}

struct HostKeyPromptView: View {
    let prompt: HostKeyPrompt
    let onDecision: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(prompt.kind == .changed ? "主机指纹已变化" : "首次连接该主机")
                .font(.title3)
            Text("\(prompt.host):\(prompt.port)")
            Text("算法：\(prompt.algorithm)")
            Text("指纹：\(prompt.fingerprint)")
                .textSelection(.enabled)
            if let previous = prompt.previousFingerprint {
                Text("原先记录：\(previous)")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                Text("指纹变化可能是主机重装，也可能是中间人攻击。确认前请先核对。")
                    .foregroundStyle(.secondary)
            } else {
                Text("请核对该指纹后再决定是否信任。接受后会写入本地 known_hosts 记录。")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                if prompt.kind == .changed {
                    Button("仍然信任新指纹", role: .destructive) {
                        onDecision(true)
                    }
                    Button("拒绝") { onDecision(false) }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("拒绝") { onDecision(false) }
                    Button("信任并继续") {
                        onDecision(true)
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}

private struct CredentialPromptView: View {
    let prompt: CredentialPrompt
    let onSubmit: (String?, Bool) -> Void
    @State private var secret = ""
    @State private var remember = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(prompt.kind == .password ? "输入密码" : "输入私钥口令")
                .font(.title3)
            Text(prompt.sessionName)
                .foregroundStyle(.secondary)
            SecureField(prompt.kind == .password ? "密码" : "口令", text: $secret)
            if prompt.allowsRemember {
                Toggle("保存到 Keychain", isOn: $remember)
            }
            HStack {
                Spacer()
                Button("取消") { onSubmit(nil, false) }
                Button("继续") { onSubmit(secret, remember) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(secret.isEmpty && prompt.kind == .password)
            }
        }
        .padding(24)
        .frame(width: 380)
    }
}

/// 宽热区可拖拽分割条：悬停变色并切换调整光标，拖动流畅，双击恢复默认尺寸。
private struct WorkspaceResizeHandle: View {
    enum Axis {
        case horizontal // 左右拖拽改变宽度
        case vertical   // 上下拖拽改变高度
    }

    let axis: Axis
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void
    let onDoubleClick: () -> Void

    @State private var isHovering = false
    @State private var isDragging = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(isDragging ? Color.accentColor.opacity(0.22) : (isHovering ? Color.accentColor.opacity(0.1) : Color.clear))

            if axis == .horizontal {
                Rectangle()
                    .fill(isDragging || isHovering ? Color.accentColor : Color(nsColor: .separatorColor))
                    .frame(width: isDragging || isHovering ? 2 : 1)
                Capsule()
                    .fill(isDragging || isHovering ? Color.accentColor : Color.secondary.opacity(0.45))
                    .frame(width: 3, height: 28)
            } else {
                Rectangle()
                    .fill(isDragging || isHovering ? Color.accentColor : Color(nsColor: .separatorColor))
                    .frame(height: isDragging || isHovering ? 2 : 1)
                Capsule()
                    .fill(isDragging || isHovering ? Color.accentColor : Color.secondary.opacity(0.45))
                    .frame(width: 28, height: 3)
            }
        }
        .frame(
            width: axis == .horizontal ? 8 : nil,
            height: axis == .vertical ? 8 : nil
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering && !isHovering {
                isHovering = true
                if axis == .horizontal {
                    NSCursor.resizeLeftRight.push()
                } else {
                    NSCursor.resizeUpDown.push()
                }
            } else if !hovering && isHovering {
                isHovering = false
                NSCursor.pop()
            }
        }
        .onDisappear {
            if isHovering {
                isHovering = false
                NSCursor.pop()
            }
        }
        .onTapGesture(count: 2) {
            onDoubleClick()
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named("workspaceSplit"))
                .onChanged { value in
                    isDragging = true
                    let delta = axis == .horizontal ? value.translation.width : value.translation.height
                    onDragChanged(delta)
                }
                .onEnded { _ in
                    isDragging = false
                    onDragEnded()
                }
        )
        .help("拖动调整大小，双击恢复默认比例")
    }
}
