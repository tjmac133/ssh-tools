import Citadel
import Foundation
import NIOCore
import NIOSSH

/// 按顺序尝试多种认证。用于「私钥 + 密码」：先交私钥，服务器还要继续认证时再交密码。
final class SequentialAuthenticationDelegate: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var remaining: [SSHAuthenticationMethod]

    init(_ methods: [SSHAuthenticationMethod]) {
        self.remaining = methods
    }

    func nextAuthenticationType(
        availableMethods: NIOSSHAvailableUserAuthenticationMethods,
        nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
    ) {
        lock.lock()
        let next = remaining.isEmpty ? nil : remaining.removeFirst()
        lock.unlock()

        guard let next else {
            nextChallengePromise.fail(SSHClientError.allAuthenticationOptionsFailed)
            return
        }
        next.nextAuthenticationType(
            availableMethods: availableMethods,
            nextChallengePromise: nextChallengePromise
        )
    }
}
