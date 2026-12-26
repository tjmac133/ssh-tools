import AppKit
import Foundation

/// 网盘账号绑定、加密备份上传与下载恢复协调器。
@MainActor
final class CloudSyncService: ObservableObject {
    @Published var config: CloudSyncConfig
    @Published var isBusy = false
    @Published var statusMessage: String?
    @Published var isStatusError = false

    private let configURL: URL

    init(configURL: URL = AppDirectories.cloudSyncConfigURL) {
        self.configURL = configURL
        self.config = Self.loadConfig(from: configURL)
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

    /// 打包连接配置和证书/私钥文件，使用主密码 AES-256-GCM 本地加密后上传至网盘。
    func uploadBackup(
        library: SessionLibrary,
        knownHosts: KnownHostStore = .shared,
        masterPassword: String
    ) async {
        guard !masterPassword.isEmpty else {
            setError(CloudSyncError.emptyMasterPassword.localizedDescription)
            return
        }
        saveConfig()
        isBusy = true
        defer { isBusy = false }

        do {
            let bundle = try buildBackupBundle(library: library, knownHosts: knownHosts)
            let encryptedData = try CloudBackupCrypto.encrypt(bundle, masterPassword: masterPassword)

            switch config.provider {
            case .baiduNetdisk:
                try await uploadToBaidu(data: encryptedData)
            case .webDAV:
                try await uploadToWebDAV(data: encryptedData)
            }

            config.lastBackupAt = Date()
            saveConfig()
            let certCount = bundle.certificates.count
            let sessionCount = bundle.library.sessions.count
            setInfo("已加密上传备份（\(sessionCount) 条会话，\(certCount) 个证书/私钥文件）。")
        } catch {
            setError("上传备份失败：\(error.localizedDescription)")
        }
    }

    /// 从网盘下载加密备份，使用主密码解密并恢复连接配置与证书/私钥文件。
    func restoreBackup(
        into library: SessionLibrary,
        knownHosts: KnownHostStore = .shared,
        masterPassword: String
    ) async {
        guard !masterPassword.isEmpty else {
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

            let bundle = try CloudBackupCrypto.decrypt(encryptedData, masterPassword: masterPassword)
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

            config.lastRestoreAt = Date()
            saveConfig()
            setInfo("已从网盘恢复 \(restoredSnapshot.sessions.count) 条会话与 \(bundle.certificates.count) 个证书/私钥文件。")
        } catch {
            setError("下载恢复失败：\(error.localizedDescription)")
        }
    }

    private func buildBackupBundle(
        library: SessionLibrary,
        knownHosts: KnownHostStore
    ) throws -> CloudBackupBundle {
        let snapshot = library.makeSnapshot()
        let hostRecords = config.includeKnownHosts ? knownHosts.allRecords() : []

        var certificates: [CloudCertificateItem] = []
        var sessionCertMap: [String: String] = [:]
        var pathToStoredName: [String: String] = [:]
        var usedNames = Set<String>()

        func includeFile(at rawPath: String) throws -> String {
            let expanded = (rawPath as NSString).expandingTildeInPath
            if let existingName = pathToStoredName[expanded] {
                return existingName
            }
            let fileURL = URL(fileURLWithPath: expanded)
            guard let data = try? Data(contentsOf: fileURL) else {
                throw CloudSyncError.certificateReadFailed(rawPath)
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
                let storedName = try includeFile(at: path)
                sessionCertMap[session.id.uuidString] = storedName
            }

            for extraPath in config.extraCertificatePaths {
                let trimmed = extraPath.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                _ = try includeFile(at: trimmed)
            }
        }

        return CloudBackupBundle(
            version: 1,
            createdAt: Date(),
            library: snapshot,
            knownHosts: hostRecords,
            certificates: certificates,
            sessionCertificateMap: sessionCertMap
        )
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
            let refreshed = try await BaiduNetdiskClient.refreshToken(
                refreshToken: refresh,
                appKey: config.baiduAppKey,
                secretKey: secretKey
            )
            try KeychainStore.saveCloudSecret(refreshed.accessToken, kind: .baiduAccessToken)
            if let newRefresh = refreshed.refreshToken, !newRefresh.isEmpty {
                try KeychainStore.saveCloudSecret(newRefresh, kind: .baiduRefreshToken)
            }
            return try await operation(refreshed.accessToken)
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
