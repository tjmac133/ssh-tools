import Citadel
import Crypto
import Foundation

/// 从用户选择的 OpenSSH 私钥文件构造认证方法。私钥内容不写入会话库。
enum PrivateKeyLoader {
    static func authenticationMethod(
        username: String,
        path: String,
        passphrase: String?
    ) throws -> SSHAuthenticationMethod {
        let expanded = (path as NSString).expandingTildeInPath
        let contents = try String(contentsOfFile: expanded, encoding: .utf8)
        let keyType = try SSHKeyDetection.detectPrivateKeyType(from: contents)
        let decryptionKey = passphrase.flatMap { $0.isEmpty ? nil : Data($0.utf8) }

        switch keyType {
        case .ed25519:
            do {
                let key = try Curve25519.Signing.PrivateKey(sshEd25519: contents, decryptionKey: decryptionKey)
                return .ed25519(username: username, privateKey: key)
            } catch {
                throw mapKeyError(error, passphraseProvided: decryptionKey != nil)
            }
        case .rsa:
            do {
                let key = try Insecure.RSA.PrivateKey(sshRsa: contents, decryptionKey: decryptionKey)
                return .rsa(username: username, privateKey: key)
            } catch {
                throw mapKeyError(error, passphraseProvided: decryptionKey != nil)
            }
        default:
            throw SSHToolsError.unsupportedPrivateKey(keyType.description)
        }
    }

    static func isEncrypted(path: String) -> Bool {
        let expanded = (path as NSString).expandingTildeInPath
        guard let contents = try? String(contentsOfFile: expanded, encoding: .utf8) else {
            return false
        }
        // OpenSSH 私钥头部能看出是否使用了加密算法。
        return contents.contains("aes256-ctr") || contents.contains("aes128-ctr") || contents.contains("bcrypt")
    }

    private static func mapKeyError(_ error: Error, passphraseProvided: Bool) -> Error {
        let text = String(describing: error).lowercased()
        if text.contains("missingdecryptionkey") || text.contains("passphrase") {
            return passphraseProvided ? SSHToolsError.missingPassphrase : SSHToolsError.missingPassphrase
        }
        if text.contains("invalidcheck") {
            return SSHToolsError.transferFailed("私钥口令不正确，或私钥文件已损坏。")
        }
        return error
    }
}
