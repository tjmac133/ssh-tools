import Foundation
import Security

/// 用系统 Keychain 保存密码、私钥口令和网盘鉴权凭据。磁盘上的配置文件不写这些值。
enum KeychainStore {
    private static let service = "com.shtools.ssh-tools.credentials"

    enum Kind: String {
        case password
        case passphrase
    }

    enum CloudSecretKind: String {
        case baiduSecretKey
        case baiduAccessToken
        case baiduRefreshToken
        case webDAVPassword
        case backupMasterPassword
        case backupRecoveryKey
        case llmAPIKey
    }

    static func saveCloudSecret(_ secret: String, kind: CloudSecretKind) throws {
        try saveRaw(secret, account: "cloud.\(kind.rawValue)")
    }

    static func loadCloudSecret(kind: CloudSecretKind) -> String? {
        loadRaw(account: "cloud.\(kind.rawValue)")
    }

    static func deleteCloudSecret(kind: CloudSecretKind) {
        deleteRaw(account: "cloud.\(kind.rawValue)")
    }

    static func save(_ secret: String, sessionID: UUID, kind: Kind) throws {
        try saveRaw(secret, account: accountName(sessionID: sessionID, kind: kind))
    }

    static func load(sessionID: UUID, kind: Kind) -> String? {
        loadRaw(account: accountName(sessionID: sessionID, kind: kind))
    }

    static func delete(sessionID: UUID, kind: Kind) {
        deleteRaw(account: accountName(sessionID: sessionID, kind: kind))
    }

    static func deleteAll(sessionID: UUID) {
        delete(sessionID: sessionID, kind: .password)
        delete(sessionID: sessionID, kind: .passphrase)
    }

    private static func saveRaw(_ secret: String, account: String) throws {
        let data = Data(secret.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw KeychainError.unhandled(updateStatus)
        }

        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError.unhandled(addStatus)
        }
    }

    private static func loadRaw(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func deleteRaw(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func accountName(sessionID: UUID, kind: Kind) -> String {
        "\(sessionID.uuidString).\(kind.rawValue)"
    }
}

enum KeychainError: LocalizedError {
    case unhandled(OSStatus)

    var errorDescription: String? {
        switch self {
        case .unhandled(let status):
            return "Keychain 写入失败（\(status)）。"
        }
    }
}
