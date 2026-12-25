import Foundation
import Security

/// 用系统 Keychain 保存密码和私钥口令。磁盘上的会话库不写这些值。
enum KeychainStore {
    private static let service = "com.shtools.ssh-tools.credentials"

    enum Kind: String {
        case password
        case passphrase
    }

    static func save(_ secret: String, sessionID: UUID, kind: Kind) throws {
        let account = accountName(sessionID: sessionID, kind: kind)
        let data = Data(secret.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        SecItemDelete(query as CFDictionary)

        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.unhandled(status)
        }
    }

    static func load(sessionID: UUID, kind: Kind) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountName(sessionID: sessionID, kind: kind),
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

    static func delete(sessionID: UUID, kind: Kind) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountName(sessionID: sessionID, kind: kind)
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func deleteAll(sessionID: UUID) {
        delete(sessionID: sessionID, kind: .password)
        delete(sessionID: sessionID, kind: .passphrase)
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
