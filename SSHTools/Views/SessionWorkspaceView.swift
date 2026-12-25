import SwiftUI

/// 单个标签：状态条、终端、文件浏览器、远端编辑器。
struct SessionWorkspaceView: View {
    @ObservedObject var controller: SSHSessionController

    var body: some View {
        VStack(spacing: 0) {
            statusBar
            Divider()
            HSplitView {
                TerminalHostView(controller: controller)
                    .frame(minWidth: 360)

                if controller.showFileBrowser || controller.showHostMonitor {
                    VSplitView {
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
    }

    private var statusBar: some View {
        HStack {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            Text(statusText)
                .font(.callout)
            Spacer()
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
                Button("重新连接") { controller.reconnect() }
            }
            if case .failed = controller.state {
                Button("重试") { controller.reconnect() }
            }
            Button("断开") { controller.disconnect() }
                .disabled(!controller.isConnected)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(bannerBackground)
    }

    private var statusText: String {
        switch controller.state {
        case .idle:
            return "未连接"
        case .connecting:
            return controller.bannerMessage ?? "正在连接…"
        case .connected:
            return "已连接 \(controller.session.displayTarget)"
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
                Button("拒绝") { onDecision(false) }
                Button(prompt.kind == .changed ? "仍然信任新指纹" : "信任并继续") {
                    onDecision(true)
                }
                .keyboardShortcut(.defaultAction)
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
