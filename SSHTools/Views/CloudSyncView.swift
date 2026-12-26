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
        .frame(width: 580, height: 640)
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
                    .fill(sync.isBaiduBound ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)
                if sync.isBaiduBound {
                    Text("已绑定：\(sync.config.baiduAccountName ?? "百度网盘账号")")
                        .font(.callout)
                    Spacer()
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
            Text("2. 同步内容与证书文件")
                .font(.headline)

            Toggle("包含已信任的主机指纹（known_hosts）", isOn: $sync.config.includeKnownHosts)
                .onChange(of: sync.config.includeKnownHosts) { _, _ in sync.saveConfig() }

            Toggle("包含会话关联的私钥 / 证书文件", isOn: $sync.config.includeCertificateFiles)
                .onChange(of: sync.config.includeCertificateFiles) { _, _ in sync.saveConfig() }

            if sync.config.includeCertificateFiles {
                let referenced = referencedCertificatePaths
                VStack(alignment: .leading, spacing: 6) {
                    Text("会话引用的私钥 / 证书（\(referenced.count) 个）")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if referenced.isEmpty {
                        Text("当前会话库中没有配置私钥路径。")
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

    private var cryptoAndActionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("3. 本地加密主密码与操作")
                .font(.headline)

            SecureField("输入加密 / 解密主密码（不保存、不上传）", text: $masterPassword)
                .textFieldStyle(.roundedBorder)

            Text("上传前会在本机使用 AES-256-GCM 加密整个备份包（连接配置 + 证书文件），网盘仅存放密文。下载恢复后证书会自动保存到应用专属目录并收紧为 0600 权限。")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Button("加密并上传备份") {
                    Task {
                        await sync.uploadBackup(
                            library: model.library,
                            masterPassword: masterPassword
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(sync.isBusy || masterPassword.isEmpty || !sync.isCurrentProviderReady)

                Button("从网盘下载并恢复") {
                    Task {
                        await sync.restoreBackup(
                            into: model.library,
                            masterPassword: masterPassword
                        )
                    }
                }
                .disabled(sync.isBusy || masterPassword.isEmpty || !sync.isCurrentProviderReady)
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
}
