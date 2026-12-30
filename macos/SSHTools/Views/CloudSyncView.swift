import AppKit
import SwiftUI

/// 网盘账号绑定、证书与连接配置加密备份与下载恢复界面。
struct CloudSyncView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var sync: CloudSyncService
    let onClose: () -> Void

    @State private var baiduSecretKey = ""
    @State private var baiduAuthCode = ""
    @State private var baiduAccessToken = ""
    @State private var webDAVPassword = ""
    @State private var masterPassword = ""
    @State private var showRevealedSecretsSheet = false
    @State private var revealedMasterPassword: String?
    @State private var revealedRecoveryKey: String?
    @State private var copiedHint: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("网盘备份与同步")
                    .font(.title2)
                Spacer()
                if sync.isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if let reminder = model.backupReminderReason {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.white, .red)
                    Text(reminder)
                        .font(.callout)
                        .foregroundStyle(.primary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    accountSection
                    Divider()
                    contentSection
                    Divider()
                    cryptoAndActionSection
                }
                .padding(.trailing, 4)
            }

            if let status = sync.statusMessage {
                Text(status)
                    .font(.callout)
                    .foregroundStyle(sync.isStatusError ? Color.red : Color.green)
                    .textSelection(.enabled)
            }

            HStack {
                if let lastBackup = sync.config.lastBackupAt {
                    Text("上次上传：\(lastBackup.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let lastRestore = sync.config.lastRestoreAt {
                    Text("上次恢复：\(lastRestore.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成", action: onClose)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 600, height: 680)
        .sheet(isPresented: $showRevealedSecretsSheet, onDismiss: {
            revealedMasterPassword = nil
            revealedRecoveryKey = nil
            copiedHint = nil
        }) {
            revealedSecretsSheet
        }
    }

    private var accountSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("1. 绑定网盘账号")
                .font(.headline)

            Picker("网盘类型", selection: $sync.config.provider) {
                ForEach(CloudSyncProvider.allCases) { provider in
                    Text(provider.title).tag(provider)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: sync.config.provider) { _, _ in
                sync.saveConfig()
            }

            if sync.config.provider == .baiduNetdisk {
                baiduBindingForm
            } else {
                webDAVBindingForm
            }
        }
    }

    private var baiduBindingForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle()
                    .fill(
                        sync.baiduAuthExpiredReason != nil
                            ? Color.red
                            : (sync.isBaiduBound ? Color.green : Color.secondary)
                    )
                    .frame(width: 8, height: 8)
                if sync.isBaiduBound {
                    Text("已绑定：\(sync.config.baiduAccountName ?? "百度网盘账号")")
                        .font(.callout)
                    Spacer()
                    Button(sync.hasBaiduRefreshToken ? "立即续期" : "验证 Token") {
                        Task { await sync.refreshBaiduTokenIfNeeded(force: true) }
                    }
                    .disabled(sync.isBusy)
                    Button("解除绑定", role: .destructive) {
                        sync.unbindBaidu()
                    }
                    .disabled(sync.isBusy)
                } else {
                    Text("未绑定百度网盘账号")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            if let summary = sync.baiduTokenExpirySummary {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(sync.baiduAuthExpiredReason != nil ? .red : .secondary)
            }

            Picker("授权方式", selection: $sync.config.baiduAuthMode) {
                ForEach(BaiduAuthMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .onChange(of: sync.config.baiduAuthMode) { _, _ in
                sync.saveConfig()
            }

            if sync.config.baiduAuthMode == .oauth {
                Form {
                    TextField("应用 AppKey", text: $sync.config.baiduAppKey)
                    SecureField("应用 SecretKey（存入 Keychain）", text: $baiduSecretKey)
                    TextField("授权码（浏览器授权后复制粘贴）", text: $baiduAuthCode)
                    TextField("网盘目录", text: $sync.config.baiduRemoteDirectory)
                }
                HStack {
                    Button("打开浏览器授权") {
                        sync.openBaiduAuthorizationPage()
                    }
                    .disabled(sync.isBusy)

                    Button("完成绑定") {
                        Task {
                            await sync.completeBaiduOAuth(code: baiduAuthCode, secretKey: baiduSecretKey)
                            baiduAuthCode = ""
                        }
                    }
                    .disabled(sync.isBusy || baiduAuthCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } else {
                Form {
                    SecureField("访问令牌 Access Token（存入 Keychain）", text: $baiduAccessToken)
                    TextField("网盘目录", text: $sync.config.baiduRemoteDirectory)
                }
                Button("验证并绑定") {
                    Task {
                        await sync.bindBaiduWithAccessToken(baiduAccessToken)
                        baiduAccessToken = ""
                    }
                }
                .disabled(sync.isBusy || baiduAccessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            Text("授权令牌仅保存在本机系统 Keychain，不会写入配置文件。默认目录需位于应用授权路径下（如 /apps/SSHTools）。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var webDAVBindingForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Form {
                TextField("服务器地址（如 https://dav.example.com/dav）", text: $sync.config.webDAVBaseURL)
                TextField("账号", text: $sync.config.webDAVUsername)
                SecureField("应用密码（留空则沿用 Keychain 中已保存密码）", text: $webDAVPassword)
                TextField("远端目录", text: $sync.config.webDAVRemoteDirectory)
            }

            HStack {
                Button("测试并保存账号") {
                    Task {
                        await sync.saveAndTestWebDAV(password: webDAVPassword)
                        webDAVPassword = ""
                    }
                }
                .disabled(sync.isBusy || sync.config.webDAVBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if sync.isWebDAVBound {
                    Button("清除账号", role: .destructive) {
                        sync.unbindWebDAV()
                    }
                    .disabled(sync.isBusy)
                }
            }

            Text("兼容 Alist 挂载的百度网盘、坚果云、Nextcloud 等标准 WebDAV 服务。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var contentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("2. 同步内容（主机配置、证书与偏好）")
                .font(.headline)

            Text("将自动备份全部主机列表与分组（当前共 \(model.library.sessions.count) 台主机、\(model.library.groups.count) 个分组）。")
                .font(.caption)
                .foregroundStyle(.secondary)

            Toggle("包含已信任的主机指纹（known_hosts）", isOn: $sync.config.includeKnownHosts)
                .onChange(of: sync.config.includeKnownHosts) { _, _ in sync.saveConfig() }

            Toggle("包含主机关联的私钥 / 证书文件", isOn: $sync.config.includeCertificateFiles)
                .onChange(of: sync.config.includeCertificateFiles) { _, _ in sync.saveConfig() }

            Toggle("包含本机 Keychain 中已保存的主机密码、私钥口令与大模型 API Key（加密同步）", isOn: $sync.config.includeCredentials)
                .onChange(of: sync.config.includeCredentials) { _, _ in sync.saveConfig() }

            Toggle("包含控制台主题、分栏布局、自定义命令与大模型配置", isOn: $sync.config.includeTerminalPreferences)
                .onChange(of: sync.config.includeTerminalPreferences) { _, _ in sync.saveConfig() }

            if sync.config.includeCertificateFiles {
                let referenced = referencedCertificatePaths
                VStack(alignment: .leading, spacing: 6) {
                    Text("主机引用的私钥 / 证书（\(referenced.count) 个）")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if referenced.isEmpty {
                        Text("当前主机库中没有配置私钥路径。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(referenced, id: \.self) { path in
                            HStack(spacing: 6) {
                                let exists = FileManager.default.fileExists(
                                    atPath: (path as NSString).expandingTildeInPath
                                )
                                Image(systemName: exists ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(exists ? Color.green : Color.orange)
                                Text(path)
                                    .font(.caption)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }

                    HStack {
                        Text("额外备份的证书文件（\(sync.config.extraCertificatePaths.count) 个）")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("添加证书文件…") {
                            pickCertificateFile()
                        }
                    }
                    .padding(.top, 4)

                    ForEach(sync.config.extraCertificatePaths, id: \.self) { path in
                        HStack {
                            Text(path)
                                .font(.caption)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button {
                                sync.removeExtraCertificate(path: path)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(10)
                .background(Color.secondary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var hasEffectiveMasterPassword: Bool {
        !masterPassword.isEmpty || sync.hasSavedMasterPassword
    }

    private var cryptoAndActionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("3. 本地加密主密码与自动备份")
                .font(.headline)

            HStack {
                Circle()
                    .fill(sync.hasSavedMasterPassword ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                if sync.hasSavedMasterPassword {
                    Text("已在本机 Keychain 保存主密码\(sync.hasRecoveryKey ? "与恢复密钥" : "")")
                        .font(.callout)
                    Spacer()
                    Button("查看主密码 / 恢复密钥") {
                        Task {
                            if let secrets = await sync.authenticateAndRevealSecrets() {
                                revealedMasterPassword = secrets.masterPassword
                                revealedRecoveryKey = secrets.recoveryKey
                                showRevealedSecretsSheet = true
                            }
                        }
                    }
                    .controlSize(.small)
                    .disabled(sync.isBusy)

                    Button("清除主密码", role: .destructive) {
                        sync.clearSavedMasterPassword()
                    }
                    .controlSize(.small)
                    .disabled(sync.isBusy)
                } else {
                    Text("尚未保存本地加密主密码")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                SecureField(
                    sync.hasSavedMasterPassword
                        ? "留空沿用已保存主密码，或输入新主密码 / 恢复密钥用于解密"
                        : "设置主密码（或直接粘贴恢复密钥用于新机解密恢复）",
                    text: $masterPassword
                )
                .textFieldStyle(.roundedBorder)

                Button("保存主密码") {
                    let entered = masterPassword
                    let newRecovery = sync.saveMasterPassword(entered)
                    masterPassword = ""
                    if let newRecovery {
                        revealedMasterPassword = entered
                        revealedRecoveryKey = newRecovery
                        showRevealedSecretsSheet = true
                    }
                    sync.scheduleAutoBackup(library: model.library, preferences: model.terminalPreferences)
                }
                .disabled(sync.isBusy || masterPassword.isEmpty)
            }

            HStack(spacing: 10) {
                Toggle("主机配置或偏好变更时自动加密备份到云端（3 秒防抖）", isOn: $sync.config.autoBackupEnabled)
                    .onChange(of: sync.config.autoBackupEnabled) { _, enabled in
                        sync.saveConfig()
                        if enabled {
                            sync.scheduleAutoBackup(library: model.library, preferences: model.terminalPreferences)
                        }
                    }

                Spacer()

                if sync.hasSavedMasterPassword {
                    Button("重新生成恢复密钥") {
                        if let newKey = sync.regenerateRecoveryKey() {
                            revealedMasterPassword = nil
                            revealedRecoveryKey = newKey
                            showRevealedSecretsSheet = true
                            sync.scheduleAutoBackup(library: model.library, preferences: model.terminalPreferences)
                        }
                    }
                    .controlSize(.small)
                    .disabled(sync.isBusy)
                }
            }

            Text("备份使用双密钥信封（AES-256-GCM）加密：忘记主密码时，在上方输入框粘贴恢复密钥同样可以解密恢复。点击「查看主密码 / 恢复密钥」需通过本机触控 ID 或开机密码验证。")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button("立即加密上传") {
                    Task {
                        let input = masterPassword.isEmpty ? nil : masterPassword
                        await sync.uploadBackup(
                            library: model.library,
                            preferences: model.terminalPreferences,
                            masterPassword: input
                        )
                        if !sync.isStatusError {
                            masterPassword = ""
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(sync.isBusy || !hasEffectiveMasterPassword || !sync.isCurrentProviderReady)

                Button("从网盘下载恢复") {
                    Task {
                        let input = masterPassword.isEmpty ? nil : masterPassword
                        await sync.restoreBackup(
                            into: model.library,
                            preferences: model.terminalPreferences,
                            masterPassword: input
                        )
                        if !sync.isStatusError {
                            masterPassword = ""
                        }
                    }
                }
                .disabled(sync.isBusy || !hasEffectiveMasterPassword || !sync.isCurrentProviderReady)

                Spacer()

                Button("导出本地加密文件…") {
                    exportLocalBackup()
                }
                .disabled(sync.isBusy || !hasEffectiveMasterPassword)

                Button("从本地文件恢复…") {
                    importLocalBackup()
                }
                .disabled(sync.isBusy || !hasEffectiveMasterPassword)
            }
        }
    }

    private var referencedCertificatePaths: [String] {
        var seen = Set<String>()
        var list: [String] = []
        for session in model.library.sessions {
            guard session.authMethod.usesPrivateKey,
                  let path = session.privateKeyPath?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !path.isEmpty else {
                continue
            }
            if seen.insert(path).inserted {
                list.append(path)
            }
        }
        return list
    }

    private func pickCertificateFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = "选择要一并加密上传的私钥或证书文件"
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".ssh")
        if panel.runModal() == .OK {
            for url in panel.urls {
                sync.addExtraCertificate(path: url.path)
            }
        }
    }

    private func exportLocalBackup() {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = sync.config.backupFileName
        panel.message = "选择保存加密备份文件的位置"
        if panel.runModal() == .OK, let url = panel.url {
            sync.exportEncryptedBackup(
                to: url,
                library: model.library,
                preferences: model.terminalPreferences,
                masterPassword: masterPassword.isEmpty ? nil : masterPassword
            )
        }
    }

    private func importLocalBackup() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "选择加密备份文件（sshtools-backup.enc）"
        if panel.runModal() == .OK, let url = panel.url {
            sync.importEncryptedBackup(
                from: url,
                into: model.library,
                preferences: model.terminalPreferences,
                masterPassword: masterPassword.isEmpty ? nil : masterPassword
            )
        }
    }

    private var revealedSecretsSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("本机备份主密码与恢复密钥")
                .font(.title3)

            Text("请将恢复密钥妥善保存到密码管理器、备忘录或纸质留底。若日后忘记主密码，在新机器的密码框中直接粘贴恢复密钥即可解密云端备份。")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let mp = revealedMasterPassword, !mp.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("加密主密码")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Text(mp)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                        Spacer()
                        Button("复制") {
                            copyToPasteboard(mp, label: "已复制加密主密码")
                        }
                        .controlSize(.small)
                    }
                    .padding(8)
                    .background(Color.secondary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
            }

            if let rk = revealedRecoveryKey, !rk.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("一次性恢复密钥（忘记主密码时用于解锁备份）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Text(rk)
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                        Spacer()
                        Button("复制") {
                            copyToPasteboard(rk, label: "已复制恢复密钥")
                        }
                        .controlSize(.small)
                    }
                    .padding(8)
                    .background(Color.orange.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
            }

            if let hint = copiedHint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.green)
            }

            HStack {
                Spacer()
                Button("我已妥善保存") {
                    showRevealedSecretsSheet = false
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    private func copyToPasteboard(_ value: String, label: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        copiedHint = label
    }
}
