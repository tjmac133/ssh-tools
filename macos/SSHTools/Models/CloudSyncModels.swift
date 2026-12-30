import Foundation

/// 网盘提供方类型。
enum CloudSyncProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case baiduNetdisk
    case webDAV

    var id: String { rawValue }

    var title: String {
        switch self {
        case .baiduNetdisk:
            return "百度网盘"
        case .webDAV:
            return "WebDAV"
        }
    }
}

/// 百度网盘鉴权方式。
enum BaiduAuthMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case oauth
    case accessToken

    var id: String { rawValue }

    var title: String {
        switch self {
        case .oauth:
            return "OAuth 授权"
        case .accessToken:
            return "手动 Access Token"
        }
    }
}

/// 网盘绑定与同步配置。Token、SecretKey、WebDAV 密码与加密主密码不进入此模型。
struct CloudSyncConfig: Codable, Equatable, Sendable {
    var provider: CloudSyncProvider = .baiduNetdisk
    var baiduAuthMode: BaiduAuthMode = .oauth
    var baiduAppKey: String = ""
    var baiduRemoteDirectory: String = "/apps/SSHTools"
    var baiduAccountName: String?
    var baiduTokenExpiresAt: Date?
    var webDAVBaseURL: String = ""
    var webDAVUsername: String = ""
    var webDAVRemoteDirectory: String = "/SSHTools"
    var includeKnownHosts: Bool = true
    var includeCertificateFiles: Bool = true
    var includeCredentials: Bool = true
    var includeTerminalPreferences: Bool = true
    var autoBackupEnabled: Bool = true
    var extraCertificatePaths: [String] = []
    var lastBackupAt: Date?
    var lastRestoreAt: Date?

    var backupFileName: String {
        "sshtools-backup.enc"
    }
}

/// 打包进加密备份的证书或私钥文件。
struct CloudCertificateItem: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    /// 恢复到本地时的安全文件名（防路径穿越）。
    var storedFileName: String
    /// 原始路径（仅供参考）。
    var originalPath: String
    /// 原始文件二进制内容。
    var content: Data
}

/// 打包进加密备份的主机凭据（仅存在于主密码加密后的密文中，恢复后写回新机 Keychain）。
struct CloudSessionCredential: Codable, Equatable, Sendable {
    var sessionID: UUID
    var password: String?
    var passphrase: String?
}

/// 加密前的备份包明文结构。
struct CloudBackupBundle: Codable, Sendable {
    var version: Int
    var createdAt: Date
    var library: SessionLibrarySnapshot
    var knownHosts: [KnownHostRecord]
    var certificates: [CloudCertificateItem]
    /// 会话 ID -> 对应证书在 `certificates` 中的 `storedFileName`。
    var sessionCertificateMap: [String: String]
    /// 可选：随主机一并加密备份的 Keychain 密码与私钥口令。
    var credentials: [CloudSessionCredential]?
    /// 可选：控制台主题、字号、高亮规则、自定义命令与大模型配置。
    var terminalPreferences: TerminalPreferencesSnapshot?
    /// 可选：大模型 API Key（随备份加密，恢复后写回新机 Keychain）。
    var llmAPIKey: String?
}

/// 上传到网盘的 AES-256-GCM 加密信封（v2 支持主密码与恢复密钥双密钥解锁，兼容 v1）。
struct CloudEncryptedEnvelope: Codable, Sendable {
    var version: Int
    var algorithm: String
    var iterations: Int
    var salt: Data
    var ciphertext: Data
    /// v2：使用主密码派生密钥包裹的 256-bit 数据密钥（DEK）。
    var wrappedDEK: Data?
    /// v2：使用恢复密钥派生密钥包裹的同一份数据密钥（DEK）及其独立盐值。
    var recoverySalt: Data?
    var recoveryWrappedDEK: Data?
}

/// 网盘同步统一错误文案。
enum CloudSyncError: LocalizedError {
    case emptyMasterPassword
    case encryptionFailed
    case decryptionFailed
    case notConfigured(String)
    case invalidURL
    case remoteFileNotFound
    case apiError(String)
    case httpError(Int, String)
    case certificateReadFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyMasterPassword:
            return "请先输入加密/解密主密码。"
        case .encryptionFailed:
            return "本地加密失败，请重试。"
        case .decryptionFailed:
            return "解密失败：主密码不正确，或网盘上的备份文件已损坏。"
        case .notConfigured(let message):
            return message
        case .invalidURL:
            return "网盘地址格式不正确。"
        case .remoteFileNotFound:
            return "网盘上未找到备份文件（sshtools-backup.enc）。"
        case .apiError(let message):
            return "网盘接口返回错误：\(message)"
        case .httpError(let code, let detail):
            if detail.isEmpty {
                return "网盘请求失败（HTTP \(code)）。"
            }
            return "网盘请求失败（HTTP \(code)）：\(detail)"
        case .certificateReadFailed(let path):
            return "无法读取本地证书/私钥文件：\(path)"
        }
    }
}
