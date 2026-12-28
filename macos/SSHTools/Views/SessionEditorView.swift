import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 新建或编辑会话。密码和口令只在保存时按用户选择写入 Keychain。
struct SessionEditorView: View {
    @EnvironmentObject private var model: AppModel
    @State private var draft: SSHSession
    @State private var password = ""
    @State private var passphrase = ""
    @StateObject private var probe = SSHConnectionProbe()
    let isCreating: Bool
    let onCancel: () -> Void
    let onSave: (SSHSession, String?, String?, Bool) -> Void

    init(
        session: SSHSession,
        isCreating: Bool,
        onCancel: @escaping () -> Void,
        onSave: @escaping (SSHSession, String?, String?, Bool) -> Void
    ) {
        _draft = State(initialValue: session)
        self.isCreating = isCreating
        self.onCancel = onCancel
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isCreating ? "添加主机" : "编辑主机")
                .font(.title2)

            Form {
                TextField("名称", text: $draft.name)
                TextField("主机", text: $draft.host)
                TextField("端口", value: $draft.port, format: .number)
                TextField("用户名", text: $draft.username)
                Picker("分组", selection: $draft.groupID) {
                    Text("未分组").tag(Optional<UUID>.none)
                    ForEach(model.library.flattenedGroups(), id: \.group.id) { item in
                        Text(item.path).tag(Optional(item.group.id))
                    }
                }
                Picker("认证", selection: $draft.authMethod) {
                    ForEach(AuthMethod.allCases) { method in
                        Text(method.title).tag(method)
                    }
                }

                if draft.authMethod.usesPrivateKey {
                    HStack {
                        TextField("私钥路径", text: Binding(
                            get: { draft.privateKeyPath ?? "" },
                            set: { draft.privateKeyPath = $0 }
                        ))
                        Button("选择…") { pickPrivateKey() }
                    }
                    SecureField("通行短语（可选）", text: $passphrase)
                    Toggle("把通行短语存入 Keychain", isOn: $draft.rememberPassphrase)
                    Text("私钥没有加密时可以不填通行短语。私钥文件不会被复制，也不会写进会话库。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if draft.authMethod.usesPassword {
                    SecureField("密码（可选，连接时也可再输入）", text: $password)
                    Toggle("把密码存入 Keychain", isOn: $draft.rememberPassword)
                }

                Toggle("启用 X11 图形转发（远端图形在本地显示，需安装 XQuartz）", isOn: $draft.enableX11Forwarding)
            }

            if let result = probe.resultMessage {
                Text(result)
                    .font(.callout)
                    .foregroundStyle(probe.succeeded ? Color.green : Color.red)
                    .textSelection(.enabled)
            }

            HStack {
                Button("测试") {
                    probe.startTest(
                        session: draft,
                        password: password.isEmpty ? nil : password,
                        passphrase: passphrase.isEmpty ? nil : passphrase
                    )
                }
                .disabled(probe.isTesting
                          || draft.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || draft.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if probe.isTesting {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer()
                Button("取消") {
                    probe.cancel()
                    onCancel()
                }
                Button("仅保存") {
                    probe.cancel()
                    onSave(draft, password.isEmpty ? nil : password, passphrase.isEmpty ? nil : passphrase, false)
                }
                .disabled(draft.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || draft.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("保存并新建会话") {
                    probe.cancel()
                    onSave(draft, password.isEmpty ? nil : password, passphrase.isEmpty ? nil : passphrase, true)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || draft.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 520)
        .sheet(item: $probe.hostKeyPrompt) { prompt in
            HostKeyPromptView(prompt: prompt) { accepted in
                probe.resolveHostKey(accepted: accepted)
            }
            .interactiveDismissDisabled()
        }
        .onDisappear {
            probe.cancel()
        }
    }

    private func pickPrivateKey() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "选择 SSH 私钥文件"
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".ssh")
        if panel.runModal() == .OK, let url = panel.url {
            draft.privateKeyPath = url.path
        }
    }
}
