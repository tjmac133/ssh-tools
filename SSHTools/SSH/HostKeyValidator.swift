import Foundation
import NIOCore
import NIOSSH

/// 主机指纹校验结果。校验发生在握手阶段，必须同步给出信任或拒绝。
enum HostKeyDecision {
    case trusted
    case unknown(KnownHostRecord)
    case changed(previous: KnownHostRecord, presented: KnownHostRecord)
}

/// 对照本地 known_hosts 记录校验远端主机公钥。
final class HostKeyValidator: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    private let host: String
    private let port: Int
    private let store: KnownHostStore
    private let lock = NSLock()
    private(set) var lastDecision: HostKeyDecision?

    init(host: String, port: Int, store: KnownHostStore = .shared) {
        self.host = host
        self.port = port
        self.store = store
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let presentedKey = String(openSSHPublicKey: hostKey)
        let presented = KnownHostRecord(
            host: host,
            port: port,
            openSSHPublicKey: presentedKey,
            fingerprintSHA256: HostKeyFingerprint.sha256(of: hostKey),
            trustedAt: Date()
        )

        if let existing = store.record(host: host, port: port) {
            if existing.openSSHPublicKey == presentedKey {
                remember(.trusted)
                validationCompletePromise.succeed(())
            } else {
                remember(.changed(previous: existing, presented: presented))
                validationCompletePromise.fail(SSHToolsError.hostKeyChanged)
            }
            return
        }

        remember(.unknown(presented))
        validationCompletePromise.fail(SSHToolsError.hostKeyRejected)
    }

    private func remember(_ decision: HostKeyDecision) {
        lock.lock()
        lastDecision = decision
        lock.unlock()
    }
}
