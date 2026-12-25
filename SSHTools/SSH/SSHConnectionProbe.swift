import Citadel
import Foundation
import NIOCore

/// 只验证主机和登录，不打开终端。给会话编辑页的「测试」按钮用。
@MainActor
final class SSHConnectionProbe: ObservableObject {
    @Published var hostKeyPrompt: HostKeyPrompt?
    @Published var isTesting = false
    @Published var resultMessage: String?
    @Published var succeeded = false

    private var hostKeyContinuation: CheckedContinuation<Bool, Never>?

    func resolveHostKey(accepted: Bool) {
        hostKeyPrompt = nil
        hostKeyContinuation?.resume(returning: accepted)
        hostKeyContinuation = nil
    }

    func test(session: SSHSession, password: String?, passphrase: String?) async {
        isTesting = true
        succeeded = false
        resultMessage = "正在测试连接…"
        defer { isTesting = false }

        do {
            try validate(session)
            let client = try await connect(session: session, password: password, passphrase: passphrase, allowAlgorithmRetry: true)
            defer {
                Task { try? await client.close() }
            }
            var buffer = try await client.executeCommand("/bin/sh -c 'uname -srm'", maxResponseSize: 8_192)
            let banner = buffer.readString(length: buffer.readableBytes)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            succeeded = true
            if banner.isEmpty {
                resultMessage = "连接成功，认证已通过。"
            } else {
                resultMessage = "连接成功：\(banner)"
            }
        } catch {
            succeeded = false
            resultMessage = "连接失败：\(describe(error))"
        }
    }

    private func connect(
        session: SSHSession,
        password: String?,
        passphrase: String?,
        allowAlgorithmRetry: Bool
    ) async throws -> SSHClient {
        let validator = HostKeyValidator(host: session.host, port: session.port)
        do {
            return try await makeClient(
                session: session,
                password: password,
                passphrase: passphrase,
                validator: validator,
                algorithms: SSHAlgorithms()
            )
        } catch {
            if let decision = validator.lastDecision, needsPrompt(decision) {
                let accepted = await askHostKey(decision)
                if accepted {
                    trust(decision)
                    let retryValidator = HostKeyValidator(host: session.host, port: session.port)
                    return try await makeClient(
                        session: session,
                        password: password,
                        passphrase: passphrase,
                        validator: retryValidator,
                        algorithms: SSHAlgorithms()
                    )
                }
                throw decisionError(decision)
            }

            if allowAlgorithmRetry {
                let retryValidator = HostKeyValidator(host: session.host, port: session.port)
                do {
                    return try await makeClient(
                        session: session,
                        password: password,
                        passphrase: passphrase,
                        validator: retryValidator,
                        algorithms: .all
                    )
                } catch {
                    if let decision = retryValidator.lastDecision, needsPrompt(decision) {
                        let accepted = await askHostKey(decision)
                        if accepted {
                            trust(decision)
                            let trustedValidator = HostKeyValidator(host: session.host, port: session.port)
                            return try await makeClient(
                                session: session,
                                password: password,
                                passphrase: passphrase,
                                validator: trustedValidator,
                                algorithms: .all
                            )
                        }
                        throw decisionError(decision)
                    }
                    throw error
                }
            }
            throw error
        }
    }

    private func makeClient(
        session: SSHSession,
        password: String?,
        passphrase: String?,
        validator: HostKeyValidator,
        algorithms: SSHAlgorithms
    ) async throws -> SSHClient {
        let authentication = try SSHAuthenticationFactory.make(
            session: session,
            password: password,
            passphrase: passphrase
        )
        let box = ProbeAuthenticationBox(authentication)
        var settings = SSHClientSettings(
            host: session.host,
            port: session.port,
            authenticationMethod: { box.method },
            hostKeyValidator: .custom(validator)
        )
        settings.algorithms = algorithms
        return try await SSHClient.connect(to: settings)
    }

    private func validate(_ session: SSHSession) throws {
        if session.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SSHToolsError.invalidSession("请填写主机。")
        }
        if session.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SSHToolsError.invalidSession("请填写用户名。")
        }
        if session.port <= 0 || session.port > 65535 {
            throw SSHToolsError.invalidSession("端口无效。")
        }
        if session.authMethod.usesPrivateKey {
            let path = session.privateKeyPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if path.isEmpty {
                throw SSHToolsError.missingPrivateKey
            }
        }
    }

    private func askHostKey(_ decision: HostKeyDecision) async -> Bool {
        switch decision {
        case .trusted:
            return true
        case .unknown(let record):
            hostKeyPrompt = HostKeyPrompt(
                kind: .firstSeen,
                host: record.host,
                port: record.port,
                fingerprint: record.fingerprintSHA256,
                algorithm: record.openSSHPublicKey.split(separator: " ").first.map(String.init) ?? "",
                previousFingerprint: nil
            )
        case .changed(let previous, let presented):
            hostKeyPrompt = HostKeyPrompt(
                kind: .changed,
                host: presented.host,
                port: presented.port,
                fingerprint: presented.fingerprintSHA256,
                algorithm: presented.openSSHPublicKey.split(separator: " ").first.map(String.init) ?? "",
                previousFingerprint: previous.fingerprintSHA256
            )
        }
        return await withCheckedContinuation { continuation in
            hostKeyContinuation = continuation
        }
    }

    private func needsPrompt(_ decision: HostKeyDecision) -> Bool {
        switch decision {
        case .trusted:
            return false
        case .unknown, .changed:
            return true
        }
    }

    private func trust(_ decision: HostKeyDecision) {
        switch decision {
        case .unknown(let record), .changed(_, let record):
            KnownHostStore.shared.trust(record)
        case .trusted:
            break
        }
    }

    private func decisionError(_ decision: HostKeyDecision) -> SSHToolsError {
        switch decision {
        case .changed:
            return .hostKeyChanged
        default:
            return .hostKeyRejected
        }
    }

    private func describe(_ error: Error) -> String {
        if let error = error as? SSHToolsError {
            return error.localizedDescription
        }
        return error.localizedDescription
    }
}

/// 认证工厂：密码、私钥、私钥+密码。私钥口令只用于解开本地密钥文件。
enum SSHAuthenticationFactory {
    static func make(session: SSHSession, password: String?, passphrase: String?) throws -> SSHAuthenticationMethod {
        switch session.authMethod {
        case .password:
            return .passwordBased(username: session.username, password: password ?? "")
        case .privateKey:
            return try privateKeyMethod(session: session, passphrase: passphrase)
        case .privateKeyAndPassword:
            let key = try privateKeyMethod(session: session, passphrase: passphrase)
            let passwordMethod = SSHAuthenticationMethod.passwordBased(
                username: session.username,
                password: password ?? ""
            )
            return .custom(SequentialAuthenticationDelegate([key, passwordMethod]))
        }
    }

    private static func privateKeyMethod(session: SSHSession, passphrase: String?) throws -> SSHAuthenticationMethod {
        guard let path = session.privateKeyPath, !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SSHToolsError.missingPrivateKey
        }
        return try PrivateKeyLoader.authenticationMethod(
            username: session.username,
            path: path,
            passphrase: passphrase
        )
    }
}

private final class ProbeAuthenticationBox: @unchecked Sendable {
    let method: SSHAuthenticationMethod

    init(_ method: SSHAuthenticationMethod) {
        self.method = method
    }
}
