import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 新建或编辑会话。密码和口令只在保存时按用户选择写入 Keychain。
struct SessionEditorView: View {
    @EnvironmentObject private var model: AppModel
    @State private var draft: SSHSession
    @State private var password = ""
    @State private var passphrase = ""
    let isCreating: Bool
    let onCancel: () -> Void
    let onSave: (SSHSession, String?, String?) -> Void

    init(session: SSHSession, isCreating: Bool, onCancel: @escaping () -> Void, onSave: @escaping (SSHSession, String?, String?) -> Void) {
        _draft = State(initialValue: session)
        self.isCreating = isCreating
        self.onCancel = onCancel
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isCreating ? "新建会话" : "编辑会话")
                .font(.title2)

            Form {
                TextField("名称", text: $draft.name)
                TextField("主机", text: $draft.host)
                TextField("端口", value: $draft.port, format: .number)
                TextField("用户名", text: $draft.username)
                Picker("分组", selection: $draft.groupID) {
                    Text("未分组").tag(Optional<UUID>.none)
                    ForEach(model.library.groups) { group in
                        Text(group.name).tag(Optional(group.id))
                    }
                }
                Picker("认证", selection: $draft.authMethod) {
                    ForEach(AuthMethod.allCases) { method in
                        Text(method.title).tag(method)
                    }
                }

                if draft.authMethod == .password {
                    SecureField("密码（可选，连接时也可再输入）", text: $password)
                    Toggle("把密码存入 Keychain", isOn: $draft.rememberPassword)
                } else {
                    HStack {
                        TextField("私钥路径", text: Binding(
                            get: { draft.privateKeyPath ?? "" },
                            set: { draft.privateKeyPath = $0 }
                        ))
                        Button("选择…") { pickPrivateKey() }
                    }
                    SecureField("私钥口令（如有）", text: $passphrase)
                    Toggle("把私钥口令存入 Keychain", isOn: $draft.rememberPassphrase)
                    Text("私钥文件不会被复制，也不会写进会话库。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Spacer()
                Button("取消", action: onCancel)
                Button("保存并连接") {
                    onSave(draft, password.isEmpty ? nil : password, passphrase.isEmpty ? nil : passphrase)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || draft.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 480)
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
