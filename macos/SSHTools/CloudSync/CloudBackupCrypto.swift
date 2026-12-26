import CommonCrypto
import CryptoKit
import Foundation
import Security

/// 使用 PBKDF2-HMAC-SHA256 + AES-256-GCM 对备份包进行本地端到端加密与解密。
/// v2 采用双密钥信封（主密码 + 恢复密钥分别包裹同一份随机 DEK），并兼容 v1 备份包。
enum CloudBackupCrypto {
    private static let currentVersion = 2
    private static let algorithmName = "PBKDF2-HMAC-SHA256+AES-256-GCM-DEK"
    private static let pbkdf2Iterations = 200_000
    private static let saltLength = 32
    private static let keyLength = 32

    /// 生成 128-bit 强随机恢复密钥，格式如 `SSH-A1B2-C3D4-E5F6-7890-1234-5678-9ABC-DEF0`。
    static func generateRecoveryKey() throws -> String {
        let bytes = try randomBytes(count: 16)
        let hex = bytes.map { String(format: "%02X", $0) }.joined()
        var groups: [String] = []
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 4, limitedBy: hex.endIndex) ?? hex.endIndex
            groups.append(String(hex[idx..<next]))
            idx = next
        }
        return "SSH-" + groups.joined(separator: "-")
    }

    static func normalizeRecoveryKey(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "")
    }

    static func encrypt(
        _ bundle: CloudBackupBundle,
        masterPassword: String,
        recoveryKey: String? = nil
    ) throws -> Data {
        guard !masterPassword.isEmpty else {
            throw CloudSyncError.emptyMasterPassword
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let plaintext = try encoder.encode(bundle)

        // 生成 256-bit 随机 DEK 并加密明文数据
        let dekData = try randomBytes(count: keyLength)
        let dek = SymmetricKey(data: dekData)
        guard let sealedPayload = try? AES.GCM.seal(plaintext, using: dek),
              let combinedPayload = sealedPayload.combined else {
            throw CloudSyncError.encryptionFailed
        }

        // 使用主密码包裹 DEK
        let masterSalt = try randomBytes(count: saltLength)
        let masterKEK = try deriveKey(password: masterPassword, salt: masterSalt, iterations: pbkdf2Iterations)
        guard let sealedMasterDEK = try? AES.GCM.seal(dekData, using: masterKEK),
              let wrappedMasterDEK = sealedMasterDEK.combined else {
            throw CloudSyncError.encryptionFailed
        }

        // 若提供恢复密钥，同时用恢复密钥包裹同一份 DEK
        var recoverySalt: Data?
        var recoveryWrappedDEK: Data?
        if let rawRecovery = recoveryKey, !rawRecovery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let normalized = normalizeRecoveryKey(rawRecovery)
            let rSalt = try randomBytes(count: saltLength)
            let rKEK = try deriveKey(password: normalized, salt: rSalt, iterations: pbkdf2Iterations)
            guard let sealedRecoveryDEK = try? AES.GCM.seal(dekData, using: rKEK),
                  let wrappedRecovery = sealedRecoveryDEK.combined else {
                throw CloudSyncError.encryptionFailed
            }
            recoverySalt = rSalt
            recoveryWrappedDEK = wrappedRecovery
        }

        let envelope = CloudEncryptedEnvelope(
            version: currentVersion,
            algorithm: algorithmName,
            iterations: pbkdf2Iterations,
            salt: masterSalt,
            ciphertext: combinedPayload,
            wrappedDEK: wrappedMasterDEK,
            recoverySalt: recoverySalt,
            recoveryWrappedDEK: recoveryWrappedDEK
        )
        let envelopeEncoder = JSONEncoder()
        envelopeEncoder.outputFormatting = [.sortedKeys]
        return try envelopeEncoder.encode(envelope)
    }

    /// 使用主密码或恢复密钥解密备份包（自动识别 v1 / v2 与主密码 / 恢复密钥）。
    static func decrypt(_ data: Data, secret: String) throws -> CloudBackupBundle {
        guard !secret.isEmpty else {
            throw CloudSyncError.emptyMasterPassword
        }

        let envelope: CloudEncryptedEnvelope
        do {
            envelope = try JSONDecoder().decode(CloudEncryptedEnvelope.self, from: data)
        } catch {
            throw CloudSyncError.decryptionFailed
        }

        let iterations = max(envelope.iterations, 10_000)
        let plaintext: Data

        if let wrappedDEK = envelope.wrappedDEK {
            // v2 双密钥信封：先尝试按主密码解 DEK，失败则尝试按恢复密钥解 DEK。
            var unlockedDEK: Data?
            if let kek = try? deriveKey(password: secret, salt: envelope.salt, iterations: iterations),
               let box = try? AES.GCM.SealedBox(combined: wrappedDEK),
               let dekData = try? AES.GCM.open(box, using: kek) {
                unlockedDEK = dekData
            } else if let rSalt = envelope.recoverySalt,
                      let rWrapped = envelope.recoveryWrappedDEK {
                let normalized = normalizeRecoveryKey(secret)
                if let rKEK = try? deriveKey(password: normalized, salt: rSalt, iterations: iterations),
                   let rBox = try? AES.GCM.SealedBox(combined: rWrapped),
                   let dekData = try? AES.GCM.open(rBox, using: rKEK) {
                    unlockedDEK = dekData
                }
            }

            guard let dekData = unlockedDEK else {
                throw CloudSyncError.decryptionFailed
            }
            let dek = SymmetricKey(data: dekData)
            do {
                let payloadBox = try AES.GCM.SealedBox(combined: envelope.ciphertext)
                plaintext = try AES.GCM.open(payloadBox, using: dek)
            } catch {
                throw CloudSyncError.decryptionFailed
            }
        } else {
            // v1 兼容路径：主密码派生密钥直接解密正文
            let key = try deriveKey(password: secret, salt: envelope.salt, iterations: iterations)
            do {
                let box = try AES.GCM.SealedBox(combined: envelope.ciphertext)
                plaintext = try AES.GCM.open(box, using: key)
            } catch {
                throw CloudSyncError.decryptionFailed
            }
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
