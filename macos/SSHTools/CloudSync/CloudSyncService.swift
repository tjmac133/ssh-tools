import AppKit
import Foundation
import LocalAuthentication

/// 网盘账号绑定、加密备份上传与下载恢复协调器。
@MainActor
final class CloudSyncService: ObservableObject {
    @Published var config: CloudSyncConfig
    @Published var isBusy = false
    @Published var statusMessage: String?
    @Published var isStatusError = false
    @Published var lastAutoBackupError: String?
    @Published var baiduAuthExpiredReason: String?

    private let configURL: URL
    private var autoBackupTask: Task<Void, Never>?
    private var tokenKeepAliveTask: Task<Void, Never>?
    private var isApplyingRestore = false

    init(configURL: URL = AppDirectories.cloudSyncConfigURL) {
        self.configURL = configURL
        self.config = Self.loadConfig(from: configURL)
        startBaiduTokenKeepAliveLoop()
    }

    deinit {
        tokenKeepAliveTask?.cancel()
        autoBackupTask?.cancel()
    }

    var hasBaiduRefreshToken: Bool {
        guard let saved = KeychainStore.loadCloudSecret(kind: .baiduRefreshToken), !saved.isEmpty else {
            return false
        }
        return true
    }

    var baiduTokenExpirySummary: String? {
        guard isBaiduBound else { return nil }
        if let err = baiduAuthExpiredReason, !err.isEmpty {
            return err
        }
        if !hasBaiduRefreshToken {
            return "当前为手动 Access Token（无自动续期，建议改用 OAuth 授权以支持长期自动续期）"
        }
        if let expiresAt = config.baiduTokenExpiresAt {
            let days = Int(ceil(expiresAt.timeIntervalSinceNow / 86_400))
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            let dateStr = formatter.string(from: expiresAt)
            if days <= 0 {
                return "Token 已到期，正在等待自动续期"
            }
            return "Token 有效期至 \(dateStr)（剩余约 \(days) 天，临近 7 天自动静默续期）"
        }
        return "已启用 OAuth 自动续期（启动及每 12 小时自动检查）"
    }

    private func startBaiduTokenKeepAliveLoop() {
        tokenKeepAliveTask?.cancel()
        tokenKeepAliveTask = Task { [weak self] in
            // 启动后延迟 2 秒首次检查，之后每 12 小时静默检查并提前 7 天续期
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshBaiduTokenIfNeeded(force: false)
                try? await Task.sleep(nanoseconds: 12 * 3_600 * 1_000_000_000)
            }
        }
    }

    /// 检查百度网盘 Token 是否临近过期（默认提前 7 天）或强制刷新；失败时触发侧边栏红点告警。
    func refreshBaiduTokenIfNeeded(force: Bool = false) async {
        guard config.provider == .baiduNetdisk, isBaiduBound else { return }

        let now = Date()
        let needsRefresh: Bool = {
            if force { return true }
            guard let expiresAt = config.baiduTokenExpiresAt else { return true }
            return now.addingTimeInterval(7 * 86_400) >= expiresAt
        }()
        guard needsRefresh else { return }

        if hasBaiduRefreshToken,
           let refresh = KeychainStore.loadCloudSecret(kind: .baiduRefreshToken),
           let secretKey = KeychainStore.loadCloudSecret(kind: .baiduSecretKey),
           !refresh.isEmpty,
           !secretKey.isEmpty,
           !config.baiduAppKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if force { isBusy = true }
            defer { if force { isBusy = false } }
            do {
                let refreshed = try await BaiduNetdiskClient.refreshToken(
                    refreshToken: refresh,
                    appKey: config.baiduAppKey,
                    secretKey: secretKey
                )
                try KeychainStore.saveCloudSecret(refreshed.accessToken, kind: .baiduAccessToken)
                if let newRefresh = refreshed.refreshToken, !newRefresh.isEmpty {
                    try KeychainStore.saveCloudSecret(newRefresh, kind: .baiduRefreshToken)
                }
                let ttl = TimeInterval(refreshed.expiresIn ?? 2_592_000)
                config.baiduTokenExpiresAt = Date().addingTimeInterval(ttl)
                saveConfig()
                baiduAuthExpiredReason = nil
                if force {
                    setInfo("百度网盘 Token 续期成功，已延长有效期。")
                }
            } catch {
                baiduAuthExpiredReason = "百度网盘自动续期失败，请重新授权：\(error.localizedDescription)"
                if force {
                    setError(baiduAuthExpiredReason ?? "续期失败")
                }
            }
            return
        }

        // 手动 Access Token 无 refresh_token，仅做有效性探活
        if let token = KeychainStore.loadCloudSecret(kind: .baiduAccessToken), !token.isEmpty {
            if force { isBusy = true }
            defer { if force { isBusy = false } }
            do {
                let user = try await BaiduNetdiskClient.fetchUserInfo(accessToken: token)
                config.baiduAccountName = user.accountName
                saveConfig()
                baiduAuthExpiredReason = nil
                if force {
                    setInfo("Access Token 验证有效（账号：\(user.accountName)）。")
                }
            } catch {
                baiduAuthExpiredReason = "百度网盘 Access Token 已失效，请重新获取或改用 OAuth 授权"
                if force {
                    setError(baiduAuthExpiredReason ?? "Token 已失效")
                }
            }
        }
    }

    var hasSavedMasterPassword: Bool {
        guard let saved = KeychainStore.loadCloudSecret(kind: .backupMasterPassword), !saved.isEmpty else {
            return false
        }
        return true
    }

    var hasRecoveryKey: Bool {
        guard let saved = KeychainStore.loadCloudSecret(kind: .backupRecoveryKey), !saved.isEmpty else {
            return false
        }
        return true
    }

    func savedMasterPassword() -> String? {
        guard let saved = KeychainStore.loadCloudSecret(kind: .backupMasterPassword), !saved.isEmpty else {
            return nil
        }
        return saved
    }

    func savedRecoveryKey() -> String? {
        guard let saved = KeychainStore.loadCloudSecret(kind: .backupRecoveryKey), !saved.isEmpty else {
            return nil
        }
        return saved
    }

    /// 保存主密码到 Keychain；若尚未生成恢复密钥，自动生成并返回以便用户复制留底。
    @discardableResult
    func saveMasterPassword(_ password: String) -> String? {
        guard !password.isEmpty else {
            setError(CloudSyncError.emptyMasterPassword.localizedDescription)
            return nil
        }
        do {
            try KeychainStore.saveCloudSecret(password, kind: .backupMasterPassword)
            var newlyGeneratedRecoveryKey: String?
            if !hasRecoveryKey {
                let key = try CloudBackupCrypto.generateRecoveryKey()
                try KeychainStore.saveCloudSecret(key, kind: .backupRecoveryKey)
                newlyGeneratedRecoveryKey = key
            }
            objectWillChange.send()
            if newlyGeneratedRecoveryKey != nil {
                setInfo("加密主密码已保存到本机 Keychain，并已自动生成恢复密钥，请妥善保存。")
            } else {
                setInfo("加密主密码已保存到本机 Keychain（仅存本机，不会上传到网盘）。")
            }
            return newlyGeneratedRecoveryKey
        } catch {
            setError("保存主密码失败：\(error.localizedDescription)")
            return nil
        }
    }

    /// 重新生成一把新的恢复密钥并存入本机 Keychain（后续备份将使用新恢复密钥包裹）。
    func regenerateRecoveryKey() -> String? {
        do {
            let key = try CloudBackupCrypto.generateRecoveryKey()
            try KeychainStore.saveCloudSecret(key, kind: .backupRecoveryKey)
            objectWillChange.send()
            setInfo("已生成新的恢复密钥，请妥善复制保存；建议立即上传一次备份以使新恢复密钥生效。")
            return key
        } catch {
            setError("生成恢复密钥失败：\(error.localizedDescription)")
            return nil
        }
    }

    /// 通过 macOS 触控 ID 或开机密码验证本机身份，验证通过后返回已保存的主密码与恢复密钥。
    func authenticateAndRevealSecrets() async -> (masterPassword: String?, recoveryKey: String?)? {
        let context = LAContext()
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            setError("无法调用系统身份验证：\(authError?.localizedDescription ?? "未知原因")")
            return nil
        }
        do {
            let ok = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "验证本机身份以查看已保存的加密主密码与恢复密钥"
            )
            guard ok else { return nil }
            return (savedMasterPassword(), savedRecoveryKey())
        } catch {
            setError("身份验证已取消或失败。")
            return nil
        }
    }

    func clearSavedMasterPassword() {
        autoBackupTask?.cancel()
        autoBackupTask = nil
        KeychainStore.deleteCloudSecret(kind: .backupMasterPassword)
        objectWillChange.send()
        setInfo("已清除本机 Keychain 中保存的加密主密码。")
    }

    var isBaiduBound: Bool {
        guard let token = KeychainStore.loadCloudSecret(kind: .baiduAccessToken), !token.isEmpty else {
            return false
        }
        return true
    }

    var isWebDAVBound: Bool {
        !config.webDAVBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !(KeychainStore.loadCloudSecret(kind: .webDAVPassword) ?? "").isEmpty
    }

    var isCurrentProviderReady: Bool {
        switch config.provider {
        case .baiduNetdisk:
            return isBaiduBound
        case .webDAV:
            return !config.webDAVBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// 若网盘未完成配置、未保存主密码、存在未备份改动或证书缺失，返回中文提醒文案；一切就绪返回 nil。
    func backupReminderReason(library: SessionLibrary, preferences: TerminalPreferences) -> String? {
        if !isCurrentProviderReady {
            return "尚未绑定网盘账号，点击完成云端备份配置"
        }
        if config.provider == .baiduNetdisk, let authErr = baiduAuthExpiredReason, !authErr.isEmpty {
            return authErr
        }
        if config.autoBackupEnabled && !hasSavedMasterPassword {
            return "尚未保存本地加密主密码，配置完成后可自动备份到云端"
        }
        if let autoError = lastAutoBackupError, !autoError.isEmpty {
            return "上次自动备份失败：\(autoError)"
        }
        if config.includeCertificateFiles {
            let missingCount = library.sessions.filter { session in
                guard session.authMethod.usesPrivateKey,
                      let raw = session.privateKeyPath?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !raw.isEmpty else {
                    return false
                }
                let expanded = (raw as NSString).expandingTildeInPath
                return !FileManager.default.fileExists(atPath: expanded)
            }.count
            if missingCount > 0 {
                return "有 \(missingCount) 台主机的本地私钥/证书文件缺失，点击检查备份配置"
            }
        }
        guard let lastBackup = config.lastBackupAt else {
            if !library.sessions.isEmpty {
                return "当前有 \(library.sessions.count) 台主机尚未备份，点击上传到云端"
            }
            return "已绑定网盘但尚未执行过备份，点击上传备份"
        }
        if let libModified = library.lastModifiedAt, libModified > lastBackup {
            return "主机配置有未备份的新改动，点击同步到云端"
        }
        if config.includeTerminalPreferences,
           let prefModified = preferences.lastModifiedAt,
           prefModified > lastBackup {
            return "控制台偏好或自定义命令有未备份的新改动，点击同步到云端"
        }
        return nil
    }

    /// 配置发生变更时触发 3 秒防抖后台自动加密备份。
    func scheduleAutoBackup(
        library: SessionLibrary,
        knownHosts: KnownHostStore = .shared,
        preferences: TerminalPreferences = .shared
    ) {
        guard !isApplyingRestore,
              config.autoBackupEnabled,
              isCurrentProviderReady,
              hasSavedMasterPassword else {
            return
        }
        autoBackupTask?.cancel()
        autoBackupTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            await self.uploadBackup(
                library: library,
                knownHosts: knownHosts,
                preferences: preferences,
                masterPassword: nil,
                isAutomatic: true
            )
        }
    }

    func saveConfig() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(config) else { return }
        try? data.write(to: configURL, options: .atomic)
    }

    func openBaiduAuthorizationPage() {
        let appKey = config.baiduAppKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !appKey.isEmpty else {
            setError("请先填写百度网盘开放平台的 AppKey。")
            return
        }
        saveConfig()
        guard let url = BaiduNetdiskClient.authorizationURL(appKey: appKey) else {
            setError(CloudSyncError.invalidURL.localizedDescription)
            return
        }
        NSWorkspace.shared.open(url)
        setInfo("已在浏览器打开授权页面，完成授权后请复制授权码粘贴到下方。")
    }

    func completeBaiduOAuth(code: String, secretKey: String) async {
        let appKey = config.baiduAppKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveSecret = secretKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (KeychainStore.loadCloudSecret(kind: .baiduSecretKey) ?? "")
            : secretKey.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !appKey.isEmpty, !effectiveSecret.isEmpty else {
            setError("请填写完整的 AppKey 和 SecretKey。")
            return
        }
        guard !trimmedCode.isEmpty else {
            setError("请粘贴浏览器授权后返回的授权码。")
            return
        }

        isBusy = true
        defer { isBusy = false }
        do {
            let tokens = try await BaiduNetdiskClient.exchangeCode(
                code: trimmedCode,
                appKey: appKey,
                secretKey: effectiveSecret
            )
            let user = try await BaiduNetdiskClient.fetchUserInfo(accessToken: tokens.accessToken)
            try KeychainStore.saveCloudSecret(effectiveSecret, kind: .baiduSecretKey)
            try KeychainStore.saveCloudSecret(tokens.accessToken, kind: .baiduAccessToken)
            if let refresh = tokens.refreshToken, !refresh.isEmpty {
                try KeychainStore.saveCloudSecret(refresh, kind: .baiduRefreshToken)
            }
            config.baiduAccountName = user.accountName
            config.baiduTokenExpiresAt = Date().addingTimeInterval(TimeInterval(tokens.expiresIn ?? 2_592_000))
            baiduAuthExpiredReason = nil
            saveConfig()
            setInfo("已绑定百度网盘账号：\(user.accountName)")
        } catch {
            setError("绑定失败：\(error.localizedDescription)")
        }
    }

    func bindBaiduWithAccessToken(_ token: String) async {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            setError("请输入有效的 Access Token。")
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let user = try await BaiduNetdiskClient.fetchUserInfo(accessToken: trimmed)
            try KeychainStore.saveCloudSecret(trimmed, kind: .baiduAccessToken)
            KeychainStore.deleteCloudSecret(kind: .baiduRefreshToken)
            config.baiduAccountName = user.accountName
            config.baiduTokenExpiresAt = Date().addingTimeInterval(2_592_000)
            baiduAuthExpiredReason = nil
            saveConfig()
            setInfo("已验证并绑定百度网盘账号：\(user.accountName)")
        } catch {
            setError("验证失败：\(error.localizedDescription)")
        }
    }

    func unbindBaidu() {
        KeychainStore.deleteCloudSecret(kind: .baiduAccessToken)
        KeychainStore.deleteCloudSecret(kind: .baiduRefreshToken)
        KeychainStore.deleteCloudSecret(kind: .baiduSecretKey)
        config.baiduAccountName = nil
        config.baiduTokenExpiresAt = nil
        baiduAuthExpiredReason = nil
        saveConfig()
        setInfo("已解除百度网盘账号绑定，并清理本地 Keychain 中的授权凭据。")
    }

    func saveAndTestWebDAV(password: String) async {
        let baseURL = config.webDAVBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseURL.isEmpty else {
            setError("请填写 WebDAV 服务器地址。")
            return
        }
        let effectivePassword = password.isEmpty
            ? (KeychainStore.loadCloudSecret(kind: .webDAVPassword) ?? "")
            : password

        isBusy = true
        defer { isBusy = false }
        do {
            try await WebDAVClient.testConnection(
                baseURL: baseURL,
                username: config.webDAVUsername,
                password: effectivePassword
            )
            if !effectivePassword.isEmpty {
                try KeychainStore.saveCloudSecret(effectivePassword, kind: .webDAVPassword)
            }
            saveConfig()
            setInfo("WebDAV 连接测试通过，账号配置已保存。")
        } catch {
            setError("WebDAV 测试失败：\(error.localizedDescription)")
        }
    }

    func unbindWebDAV() {
        KeychainStore.deleteCloudSecret(kind: .webDAVPassword)
        config.webDAVBaseURL = ""
        config.webDAVUsername = ""
        saveConfig()
        setInfo("已清除 WebDAV 账号配置。")
    }

    func addExtraCertificate(path: String) {
        let normalized = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, !config.extraCertificatePaths.contains(normalized) else { return }
        config.extraCertificatePaths.append(normalized)
        saveConfig()
    }

    func removeExtraCertificate(path: String) {
        config.extraCertificatePaths.removeAll { $0 == path }
        saveConfig()
    }

    /// 打包主机配置、证书/私钥文件及可选凭据/偏好，使用主密码 AES-256-GCM 加密后上传至网盘。
    func uploadBackup(
        library: SessionLibrary,
        knownHosts: KnownHostStore = .shared,
        preferences: TerminalPreferences = .shared,
        masterPassword: String?,
        isAutomatic: Bool = false
    ) async {
        let effectivePassword = resolveMasterPassword(input: masterPassword)
        guard let effectivePassword, !effectivePassword.isEmpty else {
            if !isAutomatic {
                setError(CloudSyncError.emptyMasterPassword.localizedDescription)
            }
            return
        }
        if let input = masterPassword, !input.isEmpty {
            try? KeychainStore.saveCloudSecret(input, kind: .backupMasterPassword)
        }
        saveConfig()
        isBusy = true
        defer { isBusy = false }

        do {
            let (bundle, skippedPaths) = buildBackupBundle(
                library: library,
                knownHosts: knownHosts,
                preferences: preferences
            )
            let recoveryKey = ensureRecoveryKeyIfPossible()
            let encryptedData = try CloudBackupCrypto.encrypt(
                bundle,
                masterPassword: effectivePassword,
                recoveryKey: recoveryKey
            )

            switch config.provider {
            case .baiduNetdisk:
                try await uploadToBaidu(data: encryptedData)
            case .webDAV:
                try await uploadToWebDAV(data: encryptedData)
            }

            config.lastBackupAt = Date()
            lastAutoBackupError = nil
            saveConfig()
            let prefix = isAutomatic ? "已自动加密同步" : "已加密上传备份"
            setInfo(formatBackupSummary(prefix: prefix, bundle: bundle, skippedPaths: skippedPaths))
        } catch {
            if isAutomatic {
                lastAutoBackupError = error.localizedDescription
            }
            setError("上传备份失败：\(error.localizedDescription)")
        }
    }

    /// 导出本地加密备份文件（.enc），便于通过 AirDrop / U 盘迁移到新机器。
    func exportEncryptedBackup(
        to localURL: URL,
        library: SessionLibrary,
        knownHosts: KnownHostStore = .shared,
        preferences: TerminalPreferences = .shared,
        masterPassword: String?
    ) {
        guard let effectivePassword = resolveMasterPassword(input: masterPassword), !effectivePassword.isEmpty else {
            setError(CloudSyncError.emptyMasterPassword.localizedDescription)
            return
        }
        if let input = masterPassword, !input.isEmpty {
            try? KeychainStore.saveCloudSecret(input, kind: .backupMasterPassword)
        }
        saveConfig()
        do {
            let (bundle, skippedPaths) = buildBackupBundle(
                library: library,
                knownHosts: knownHosts,
                preferences: preferences
            )
            let recoveryKey = ensureRecoveryKeyIfPossible()
            let encryptedData = try CloudBackupCrypto.encrypt(
                bundle,
                masterPassword: effectivePassword,
                recoveryKey: recoveryKey
            )
            try encryptedData.write(to: localURL, options: .atomic)
            config.lastBackupAt = Date()
            lastAutoBackupError = nil
            saveConfig()
            setInfo(formatBackupSummary(prefix: "已导出本地加密备份", bundle: bundle, skippedPaths: skippedPaths))
        } catch {
            setError("导出失败：\(error.localizedDescription)")
        }
    }

    /// 从网盘下载加密备份，使用主密码解密并恢复主机配置、证书/私钥与可选凭据。
    func restoreBackup(
        into library: SessionLibrary,
        knownHosts: KnownHostStore = .shared,
        preferences: TerminalPreferences = .shared,
        masterPassword: String?
    ) async {
        guard let effectivePassword = resolveMasterPassword(input: masterPassword), !effectivePassword.isEmpty else {
            setError(CloudSyncError.emptyMasterPassword.localizedDescription)
            return
        }
        saveConfig()
        isBusy = true
        defer { isBusy = false }

        do {
            let encryptedData: Data
            switch config.provider {
            case .baiduNetdisk:
                encryptedData = try await downloadFromBaidu()
            case .webDAV:
                encryptedData = try await downloadFromWebDAV()
            }

            let summary = try applyEncryptedBackup(
                encryptedData,
                into: library,
                knownHosts: knownHosts,
                preferences: preferences,
                masterPassword: effectivePassword
            )
            if let input = masterPassword, !input.isEmpty {
                try? KeychainStore.saveCloudSecret(input, kind: .backupMasterPassword)
            }
            let now = Date()
            config.lastRestoreAt = now
            config.lastBackupAt = now
            lastAutoBackupError = nil
            saveConfig()
            setInfo("已从网盘恢复：\(summary)")
        } catch {
            setError("下载恢复失败：\(error.localizedDescription)")
        }
    }

    /// 从本地加密备份文件（.enc）解密并恢复配置与证书。
    func importEncryptedBackup(
        from localURL: URL,
        into library: SessionLibrary,
        knownHosts: KnownHostStore = .shared,
        preferences: TerminalPreferences = .shared,
        masterPassword: String?
    ) {
        guard let effectivePassword = resolveMasterPassword(input: masterPassword), !effectivePassword.isEmpty else {
            setError(CloudSyncError.emptyMasterPassword.localizedDescription)
            return
        }
        let accessed = localURL.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                localURL.stopAccessingSecurityScopedResource()
            }
        }
        do {
            let encryptedData = try Data(contentsOf: localURL)
            let summary = try applyEncryptedBackup(
                encryptedData,
                into: library,
                knownHosts: knownHosts,
                preferences: preferences,
                masterPassword: effectivePassword
            )
            if let input = masterPassword, !input.isEmpty {
                try? KeychainStore.saveCloudSecret(input, kind: .backupMasterPassword)
            }
            let now = Date()
            config.lastRestoreAt = now
            config.lastBackupAt = now
            lastAutoBackupError = nil
            saveConfig()
            setInfo("已从本地备份恢复：\(summary)")
        } catch {
            setError("导入恢复失败：\(error.localizedDescription)")
        }
    }

    private func resolveMasterPassword(input: String?) -> String? {
        if let input, !input.isEmpty {
            return input
        }
        return savedMasterPassword()
    }

    private func ensureRecoveryKeyIfPossible() -> String? {
        if let existing = savedRecoveryKey() {
            return existing
        }
        if let generated = try? CloudBackupCrypto.generateRecoveryKey() {
            try? KeychainStore.saveCloudSecret(generated, kind: .backupRecoveryKey)
            return generated
        }
        return nil
    }

    private func applyEncryptedBackup(
        _ encryptedData: Data,
        into library: SessionLibrary,
        knownHosts: KnownHostStore,
        preferences: TerminalPreferences,
        masterPassword: String
    ) throws -> String {
        isApplyingRestore = true
        defer { isApplyingRestore = false }
        let bundle = try CloudBackupCrypto.decrypt(encryptedData, secret: masterPassword)
        let restoredPaths = try restoreCertificates(bundle.certificates)

        var restoredSnapshot = bundle.library
        for index in restoredSnapshot.sessions.indices {
            let idKey = restoredSnapshot.sessions[index].id.uuidString
            if let fileName = bundle.sessionCertificateMap[idKey],
               let localURL = restoredPaths[fileName] {
                restoredSnapshot.sessions[index].privateKeyPath = localURL.path
            }
        }

        library.mergeSnapshot(restoredSnapshot)
        if config.includeKnownHosts && !bundle.knownHosts.isEmpty {
            knownHosts.importRecords(bundle.knownHosts)
        }

        var restoredCredentialCount = 0
        if let credentials = bundle.credentials {
            for item in credentials {
                var savedAny = false
                if let password = item.password, !password.isEmpty {
                    try? KeychainStore.save(password, sessionID: item.sessionID, kind: .password)
                    savedAny = true
                }
                if let passphrase = item.passphrase, !passphrase.isEmpty {
                    try? KeychainStore.save(passphrase, sessionID: item.sessionID, kind: .passphrase)
                    savedAny = true
                }
                if savedAny {
                    restoredCredentialCount += 1
                }
            }
        }

        if config.includeTerminalPreferences, let prefs = bundle.terminalPreferences {
            preferences.applySnapshot(prefs)
        }
        if let llmKey = bundle.llmAPIKey, !llmKey.isEmpty {
            try? KeychainStore.saveCloudSecret(llmKey, kind: .llmAPIKey)
        }

        var parts = [
            "\(restoredSnapshot.groups.count) 个分组",
            "\(restoredSnapshot.sessions.count) 台主机",
            "\(bundle.certificates.count) 个证书/私钥文件"
        ]
        if restoredCredentialCount > 0 {
            parts.append("\(restoredCredentialCount) 组主机凭据")
        }
        return parts.joined(separator: "，")
    }

    private func buildBackupBundle(
        library: SessionLibrary,
        knownHosts: KnownHostStore,
        preferences: TerminalPreferences
    ) -> (bundle: CloudBackupBundle, skippedPaths: [String]) {
        let snapshot = library.makeSnapshot()
        let hostRecords = config.includeKnownHosts ? knownHosts.allRecords() : []

        var certificates: [CloudCertificateItem] = []
        var sessionCertMap: [String: String] = [:]
        var pathToStoredName: [String: String] = [:]
        var usedNames = Set<String>()
        var skippedPaths: [String] = []

        func includeFile(at rawPath: String) -> String? {
            let expanded = (rawPath as NSString).expandingTildeInPath
            if let existingName = pathToStoredName[expanded] {
                return existingName
            }
            let fileURL = URL(fileURLWithPath: expanded)
            guard let data = try? Data(contentsOf: fileURL) else {
                skippedPaths.append(rawPath)
                return nil
            }
            let safeName = uniqueSafeFileName(base: fileURL.lastPathComponent, used: &usedNames)
            let item = CloudCertificateItem(
                id: UUID(),
                storedFileName: safeName,
                originalPath: rawPath,
                content: data
            )
            certificates.append(item)
            pathToStoredName[expanded] = safeName
            return safeName
        }

        if config.includeCertificateFiles {
            for session in snapshot.sessions {
                guard session.authMethod.usesPrivateKey,
                      let path = session.privateKeyPath?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !path.isEmpty else {
                    continue
                }
                if let storedName = includeFile(at: path) {
                    sessionCertMap[session.id.uuidString] = storedName
                }
            }

            for extraPath in config.extraCertificatePaths {
                let trimmed = extraPath.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                _ = includeFile(at: trimmed)
            }
        }

        var credentials: [CloudSessionCredential]? = nil
        if config.includeCredentials {
            var collected: [CloudSessionCredential] = []
            for session in snapshot.sessions {
                let password = session.authMethod.usesPassword
                    ? KeychainStore.load(sessionID: session.id, kind: .password)
                    : nil
                let passphrase = session.authMethod.usesPrivateKey
                    ? KeychainStore.load(sessionID: session.id, kind: .passphrase)
                    : nil
                if (password != nil && !(password?.isEmpty ?? true))
                    || (passphrase != nil && !(passphrase?.isEmpty ?? true)) {
                    collected.append(
                        CloudSessionCredential(
                            sessionID: session.id,
                            password: password,
                            passphrase: passphrase
                        )
                    )
                }
            }
            credentials = collected
        }

        let prefsSnapshot = config.includeTerminalPreferences ? preferences.makeSnapshot() : nil
        let llmKey = (config.includeTerminalPreferences && config.includeCredentials)
            ? KeychainStore.loadCloudSecret(kind: .llmAPIKey)
            : nil

        let bundle = CloudBackupBundle(
            version: 2,
            createdAt: Date(),
            library: snapshot,
            knownHosts: hostRecords,
            certificates: certificates,
            sessionCertificateMap: sessionCertMap,
            credentials: credentials,
            terminalPreferences: prefsSnapshot,
            llmAPIKey: llmKey
        )
        return (bundle, skippedPaths)
    }

    private func formatBackupSummary(prefix: String, bundle: CloudBackupBundle, skippedPaths: [String]) -> String {
        var parts = [
            "\(bundle.library.groups.count) 个分组",
            "\(bundle.library.sessions.count) 台主机",
            "\(bundle.certificates.count) 个证书/私钥文件"
        ]
        if let credCount = bundle.credentials?.count, credCount > 0 {
            parts.append("\(credCount) 组主机凭据")
        }
        var text = "\(prefix)（\(parts.joined(separator: "，"))）。"
        if !skippedPaths.isEmpty {
            text += " 已跳过 \(skippedPaths.count) 个不存在的本地文件。"
        }
        return text
    }

    private func restoreCertificates(_ items: [CloudCertificateItem]) throws -> [String: URL] {
        let dir = AppDirectories.syncedCertificatesDirectory
        var map: [String: URL] = [:]
        for item in items {
            let safeName = URL(fileURLWithPath: item.storedFileName).lastPathComponent
            guard !safeName.isEmpty, safeName != ".", safeName != ".." else { continue }
            let target = dir.appendingPathComponent(safeName)
            try item.content.write(to: target, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            map[item.storedFileName] = target
        }
        return map
    }

    private func uploadToBaidu(data: Data) async throws {
        let remoteDir = config.baiduRemoteDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        let dir = remoteDir.isEmpty ? "/apps/SSHTools" : remoteDir
        let remotePath = RemotePath.join(dir, config.backupFileName)
        try await withBaiduToken { token in
            try await BaiduNetdiskClient.upload(data: data, remotePath: remotePath, accessToken: token)
        }
    }

    private func downloadFromBaidu() async throws -> Data {
        let remoteDir = config.baiduRemoteDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        let dir = remoteDir.isEmpty ? "/apps/SSHTools" : remoteDir
        return try await withBaiduToken { token in
            try await BaiduNetdiskClient.download(
                remoteDirectory: dir,
                fileName: config.backupFileName,
                accessToken: token
            )
        }
    }

    private func withBaiduToken<T>(_ operation: (String) async throws -> T) async throws -> T {
        guard let token = KeychainStore.loadCloudSecret(kind: .baiduAccessToken), !token.isEmpty else {
            throw CloudSyncError.notConfigured("尚未绑定百度网盘账号。")
        }
        do {
            return try await operation(token)
        } catch {
            // 若 OAuth 存在 refresh_token 且接口提示授权失效，自动刷新一次再重试。
            guard let refresh = KeychainStore.loadCloudSecret(kind: .baiduRefreshToken),
                  let secretKey = KeychainStore.loadCloudSecret(kind: .baiduSecretKey),
                  !refresh.isEmpty,
                  !secretKey.isEmpty,
                  !config.baiduAppKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw error
            }
            do {
                let refreshed = try await BaiduNetdiskClient.refreshToken(
                    refreshToken: refresh,
                    appKey: config.baiduAppKey,
                    secretKey: secretKey
                )
                try KeychainStore.saveCloudSecret(refreshed.accessToken, kind: .baiduAccessToken)
                if let newRefresh = refreshed.refreshToken, !newRefresh.isEmpty {
                    try KeychainStore.saveCloudSecret(newRefresh, kind: .baiduRefreshToken)
                }
                config.baiduTokenExpiresAt = Date().addingTimeInterval(TimeInterval(refreshed.expiresIn ?? 2_592_000))
                saveConfig()
                baiduAuthExpiredReason = nil
                return try await operation(refreshed.accessToken)
            } catch let refreshError {
                baiduAuthExpiredReason = "百度网盘自动续期失败，请重新授权：\(refreshError.localizedDescription)"
                throw refreshError
            }
        }
    }

    private func uploadToWebDAV(data: Data) async throws {
        let baseURL = config.webDAVBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseURL.isEmpty else {
            throw CloudSyncError.notConfigured("尚未填写 WebDAV 服务器地址。")
        }
        let password = KeychainStore.loadCloudSecret(kind: .webDAVPassword) ?? ""
        try await WebDAVClient.upload(
            data: data,
            remoteDirectory: config.webDAVRemoteDirectory,
            fileName: config.backupFileName,
            baseURL: baseURL,
            username: config.webDAVUsername,
            password: password
        )
    }

    private func downloadFromWebDAV() async throws -> Data {
        let baseURL = config.webDAVBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseURL.isEmpty else {
            throw CloudSyncError.notConfigured("尚未填写 WebDAV 服务器地址。")
        }
        let password = KeychainStore.loadCloudSecret(kind: .webDAVPassword) ?? ""
        return try await WebDAVClient.download(
            remoteDirectory: config.webDAVRemoteDirectory,
            fileName: config.backupFileName,
            baseURL: baseURL,
            username: config.webDAVUsername,
            password: password
        )
    }

    private func uniqueSafeFileName(base: String, used: inout Set<String>) -> String {
        let clean = URL(fileURLWithPath: base).lastPathComponent
        let fallback = clean.isEmpty ? "certificate.key" : clean
        if !used.contains(fallback) {
            used.insert(fallback)
            return fallback
        }
        var suffix = 2
        while true {
            let candidate = "\(suffix)-\(fallback)"
            if !used.contains(candidate) {
                used.insert(candidate)
                return candidate
            }
            suffix += 1
        }
    }

    private func setInfo(_ message: String) {
        statusMessage = message
        isStatusError = false
    }

    private func setError(_ message: String) {
        statusMessage = message
        isStatusError = true
    }

    private static func loadConfig(from url: URL) -> CloudSyncConfig {
        guard let data = try? Data(contentsOf: url) else {
            return CloudSyncConfig()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(CloudSyncConfig.self, from: data)) ?? CloudSyncConfig()
    }
}
