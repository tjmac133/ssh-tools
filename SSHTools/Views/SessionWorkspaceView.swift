import SwiftUI

/// 单个标签：状态条、终端、文件浏览器、远端编辑器、命令提醒。
struct SessionWorkspaceView: View {
    @ObservedObject var controller: SSHSessionController
    @ObservedObject private var preferences = TerminalPreferences.shared

    var body: some View {
        VStack(spacing: 0) {
            statusBar
            Divider()
            HSplitView {
                VStack(spacing: 0) {
                    if let warning = controller.commandWarning {
                        commandWarningBanner(warning)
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
                .frame(minWidth: 360)

                if controller.showFileBrowser || controller.showHostMonitor || controller.showCommandAssistant {
                    VSplitView {
                        if controller.showCommandAssistant {
                            CommandAssistantView(controller: controller, preferences: preferences)
                                .frame(minWidth: 280, minHeight: 180)
                        }
                        if controller.showHostMonitor {
                            HostMonitorView(controller: controller)
                                .frame(minWidth: 280, minHeight: 180)
                        }
                        if controller.showFileBrowser {
                            FileBrowserView(controller: controller)
                                .frame(minWidth: 280, minHeight: 180)
                        }
                        if controller.editorPath != nil {
                            RemoteEditorView(controller: controller)
                                .frame(minHeight: 180)
                        }
                    }
                    .frame(minWidth: 300)
                }
            }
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
            Spacer()
            themeMenu
            Toggle("命令", isOn: $controller.showCommandAssistant)
                .toggleStyle(.button)
                .help(controller.showCommandAssistant ? "收起命令提醒" : "展开常用命令与提醒")
            Toggle("主机", isOn: Binding(
                get: { controller.showHostMonitor },
                set: { controller.setShowHostMonitor($0) }
            ))
                .toggleStyle(.button)
                .help(controller.showHostMonitor ? "收起主机状态" : "查看 CPU、内存、网络")
            Toggle("文件", isOn: $controller.showFileBrowser)
                .toggleStyle(.button)
                .help(controller.showFileBrowser ? "收起目录" : "展开目录")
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

    private var inlineSuggestionsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("命令提醒：")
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
                    .help("点击补全：\(snippet.command)")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
        }
        .background(Color.secondary.opacity(0.08))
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
