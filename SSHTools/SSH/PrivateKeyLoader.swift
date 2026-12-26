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
        // 传统 PEM 加密头。
        if contents.contains("Proc-Type: 4,ENCRYPTED") || contents.contains("BEGIN ENCRYPTED PRIVATE KEY") {
            return true
        }
        // 标准 OpenSSH 私钥的 ciphername 和 kdfname 编码在 Base64 载荷内。
        if let encrypted = isOpenSSHKeyEncrypted(contents) {
            return encrypted
        }
        return false
    }

    private static func isOpenSSHKeyEncrypted(_ pem: String) -> Bool? {
        let lines = pem.components(separatedBy: .newlines)
        guard let beginIndex = lines.firstIndex(where: { $0.contains("BEGIN OPENSSH PRIVATE KEY") }),
              let endIndex = lines.lastIndex(where: { $0.contains("END OPENSSH PRIVATE KEY") }),
              beginIndex < endIndex else {
            return nil
        }
        let base64 = lines[(beginIndex + 1)..<endIndex]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .joined()
        guard let data = Data(base64Encoded: base64) else { return nil }

        let magic = Data("openssh-key-v1\0".utf8)
        guard data.starts(with: magic) else { return nil }
        var offset = magic.count

        guard let cipherName = readSSHString(from: data, offset: &offset),
              let kdfName = readSSHString(from: data, offset: &offset) else {
            return nil
        }
        return cipherName != "none" || kdfName != "none"
    }

    private static func readSSHString(from data: Data, offset: inout Int) -> String? {
        guard offset + 4 <= data.count else { return nil }
        let length = (Int(data[offset]) << 24)
            | (Int(data[offset + 1]) << 16)
            | (Int(data[offset + 2]) << 8)
            | Int(data[offset + 3])
        offset += 4
        guard length >= 0, offset + length <= data.count else { return nil }
        let slice = data[offset..<(offset + length)]
        offset += length
        return String(data: slice, encoding: .utf8)
    }

    private static func mapKeyError(_ error: Error, passphraseProvided: Bool) -> Error {
        let text = String(describing: error).lowercased()
        if text.contains("missingdecryptionkey") || text.contains("passphrase") {
            return passphraseProvided
                ? SSHToolsError.transferFailed("私钥口令不正确，或私钥文件已损坏。")
                : SSHToolsError.missingPassphrase
        }
        if text.contains("invalidcheck") {
            return SSHToolsError.transferFailed("私钥口令不正确，或私钥文件已损坏。")
        }
        return error
    }
}
