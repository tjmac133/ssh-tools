import CommonCrypto
import CryptoKit
import Foundation
import Security

/// 使用 PBKDF2-HMAC-SHA256 + AES-256-GCM 对备份包进行本地端到端加密与解密。
enum CloudBackupCrypto {
    private static let currentVersion = 1
    private static let algorithmName = "PBKDF2-HMAC-SHA256+AES-256-GCM"
    private static let pbkdf2Iterations = 200_000
    private static let saltLength = 32
    private static let keyLength = 32

    static func encrypt(_ bundle: CloudBackupBundle, masterPassword: String) throws -> Data {
        guard !masterPassword.isEmpty else {
            throw CloudSyncError.emptyMasterPassword
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let plaintext = try encoder.encode(bundle)

        let salt = try randomBytes(count: saltLength)
        let key = try deriveKey(password: masterPassword, salt: salt, iterations: pbkdf2Iterations)

        guard let sealed = try? AES.GCM.seal(plaintext, using: key),
              let combined = sealed.combined else {
            throw CloudSyncError.encryptionFailed
        }

        let envelope = CloudEncryptedEnvelope(
            version: currentVersion,
            algorithm: algorithmName,
            iterations: pbkdf2Iterations,
            salt: salt,
            ciphertext: combined
        )
        let envelopeEncoder = JSONEncoder()
        envelopeEncoder.outputFormatting = [.sortedKeys]
        return try envelopeEncoder.encode(envelope)
    }

    static func decrypt(_ data: Data, masterPassword: String) throws -> CloudBackupBundle {
        guard !masterPassword.isEmpty else {
            throw CloudSyncError.emptyMasterPassword
        }

        let envelope: CloudEncryptedEnvelope
        do {
            envelope = try JSONDecoder().decode(CloudEncryptedEnvelope.self, from: data)
        } catch {
            throw CloudSyncError.decryptionFailed
        }

        let iterations = max(envelope.iterations, 10_000)
        let key = try deriveKey(password: masterPassword, salt: envelope.salt, iterations: iterations)

        let plaintext: Data
        do {
            let box = try AES.GCM.SealedBox(combined: envelope.ciphertext)
            plaintext = try AES.GCM.open(box, using: key)
        } catch {
            throw CloudSyncError.decryptionFailed
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(CloudBackupBundle.self, from: plaintext)
        } catch {
            throw CloudSyncError.decryptionFailed
        }
    }

    private static func deriveKey(password: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        let passwordData = Data(password.utf8)
        var derived = Data(repeating: 0, count: keyLength)

        let status: Int32 = derived.withUnsafeMutableBytes { derivedPtr in
            salt.withUnsafeBytes { saltPtr in
                passwordData.withUnsafeBytes { passPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passPtr.bindMemory(to: Int8.self).baseAddress,
                        passwordData.count,
                        saltPtr.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        derivedPtr.bindMemory(to: UInt8.self).baseAddress,
                        keyLength
                    )
                }
            }
        }

        guard status == kCCSuccess else {
            throw CloudSyncError.encryptionFailed
        }
        return SymmetricKey(data: derived)
    }

    private static func randomBytes(count: Int) throws -> Data {
        var bytes = Data(repeating: 0, count: count)
        let status = bytes.withUnsafeMutableBytes { ptr -> OSStatus in
            guard let base = ptr.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, count, base)
        }
        guard status == errSecSuccess else {
            throw CloudSyncError.encryptionFailed
        }
        return bytes
    }
}
