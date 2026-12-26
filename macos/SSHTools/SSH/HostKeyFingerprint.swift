import CryptoKit
import Foundation
import NIOSSH

/// 计算与 `ssh-keygen -lf` 一致的 SHA256 指纹。
enum HostKeyFingerprint {
    static func sha256(of key: NIOSSHPublicKey) -> String {
        let openSSH = String(openSSHPublicKey: key)
        return sha256(openSSHPublicKey: openSSH)
    }

    static func sha256(openSSHPublicKey: String) -> String {
        let parts = openSSHPublicKey.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2, let blob = Data(base64Encoded: String(parts[1])) else {
            return "SHA256:无法计算"
        }
        let digest = SHA256.hash(data: blob)
        let encoded = Data(digest).base64EncodedString().replacingOccurrences(of: "=", with: "")
        return "SHA256:\(encoded)"
    }

    static func algorithm(of key: NIOSSHPublicKey) -> String {
        String(openSSHPublicKey: key).split(separator: " ").first.map(String.init) ?? "unknown"
    }
}
