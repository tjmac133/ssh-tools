import Citadel
import Foundation
import NIOCore

/// 共享的 SSH 建连与主机指纹校验流程，供会话终端与连接测试复用。
enum SSHConnector {
    static func validate(_ session: SSHSession) throws {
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

    static func connect(
        session: SSHSession,
        password: String?,
        passphrase: String?,
        onHostKeyPrompt: @MainActor @Sendable (HostKeyDecision) async -> Bool
    ) async throws -> SSHClient {
        do {
            return try await connectWithAlgorithms(
                session: session,
                password: password,
                passphrase: passphrase,
                algorithms: SSHAlgorithms(),
                onHostKeyPrompt: onHostKeyPrompt
            )
        } catch let error as SSHToolsError {
            throw error
        } catch {
            // 默认算法协商失败时，回退到全量算法再试一次。
            if Task.isCancelled { throw CancellationError() }
            return try await connectWithAlgorithms(
                session: session,
                password: password,
                passphrase: passphrase,
                algorithms: .all,
                onHostKeyPrompt: onHostKeyPrompt
            )
        }
    }

    static func makePrompt(from decision: HostKeyDecision) -> HostKeyPrompt? {
        switch decision {
        case .trusted:
            return nil
        case .unknown(let record):
            return HostKeyPrompt(
                kind: .firstSeen,
                host: record.host,
                port: record.port,
                fingerprint: record.fingerprintSHA256,
                algorithm: record.openSSHPublicKey.split(separator: " ").first.map(String.init) ?? "",
                previousFingerprint: nil
            )
        case .changed(let previous, let presented):
            return HostKeyPrompt(
                kind: .changed,
                host: presented.host,
                port: presented.port,
                fingerprint: presented.fingerprintSHA256,
                algorithm: presented.openSSHPublicKey.split(separator: " ").first.map(String.init) ?? "",
                previousFingerprint: previous.fingerprintSHA256
            )
        }
    }

    static func describe(_ error: Error) -> String {
        if let error = error as? SSHToolsError {
            return error.localizedDescription
        }
        if error is InvalidHostKey {
            return "主机指纹校验失败。"
        }
        return error.localizedDescription
    }

    private static func connectWithAlgorithms(
        session: SSHSession,
        password: String?,
        passphrase: String?,
        algorithms: SSHAlgorithms,
        onHostKeyPrompt: @MainActor @Sendable (HostKeyDecision) async -> Bool
    ) async throws -> SSHClient {
        let validator = HostKeyValidator(host: session.host, port: session.port)
        do {
            return try await makeClient(
                session: session,
                password: password,
                passphrase: passphrase,
                validator: validator,
                algorithms: algorithms
            )
        } catch {
            if let decision = validator.lastDecision, needsPrompt(decision) {
                let accepted = await onHostKeyPrompt(decision)
                if accepted {
                    trust(decision)
                    let retryValidator = HostKeyValidator(host: session.host, port: session.port)
                    return try await makeClient(
                        session: session,
                        password: password,
                        passphrase: passphrase,
                        validator: retryValidator,
                        algorithms: algorithms
                    )
                }
                throw decisionError(decision)
            }
            throw error
        }
    }

    private static func makeClient(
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
        let box = AuthenticationBox(authentication)
        var settings = SSHClientSettings(
            host: session.host,
            port: session.port,
            authenticationMethod: { box.method },
            hostKeyValidator: .custom(validator)
        )
        settings.algorithms = algorithms
        return try await SSHClient.connect(to: settings)
    }

    private static func needsPrompt(_ decision: HostKeyDecision) -> Bool {
        switch decision {
        case .trusted:
            return false
        case .unknown, .changed:
            return true
        }
    }

    private static func trust(_ decision: HostKeyDecision) {
        switch decision {
        case .unknown(let record), .changed(_, let record):
            KnownHostStore.shared.trust(record)
        case .trusted:
            break
        }
    }

    private static func decisionError(_ decision: HostKeyDecision) -> SSHToolsError {
        switch decision {
        case .changed:
            return .hostKeyChanged
        default:
            return .hostKeyRejected
        }
    }
}

/// 只验证主机和登录，不打开终端。给会话编辑页的「测试」按钮用。
@MainActor
final class SSHConnectionProbe: ObservableObject {
    @Published var hostKeyPrompt: HostKeyPrompt?
    @Published var isTesting = false
    @Published var resultMessage: String?
    @Published var succeeded = false

    private var hostKeyContinuation: CheckedContinuation<Bool, Never>?
    private var testTask: Task<Void, Never>?

    func resolveHostKey(accepted: Bool) {
        hostKeyPrompt = nil
        hostKeyContinuation?.resume(returning: accepted)
        hostKeyContinuation = nil
    }

    func cancel() {
        testTask?.cancel()
        testTask = nil
        resolveHostKey(accepted: false)
        isTesting = false
    }

    func startTest(session: SSHSession, password: String?, passphrase: String?) {
        cancel()
        testTask = Task { [weak self] in
            await self?.runTest(session: session, password: password, passphrase: passphrase)
        }
    }

    private func runTest(session: SSHSession, password: String?, passphrase: String?) async {
        isTesting = true
        succeeded = false
        resultMessage = "正在测试连接…"
        defer { isTesting = false }

        do {
            try SSHConnector.validate(session)
            let effectivePassword = resolvePassword(for: session, input: password)
            let effectivePassphrase = resolvePassphrase(for: session, input: passphrase)
            let client = try await SSHConnector.connect(
                session: session,
                password: effectivePassword,
                passphrase: effectivePassphrase
            ) { [weak self] decision in
                await self?.askHostKey(decision) ?? false
            }
            defer {
                Task { try? await client.close() }
            }
            if Task.isCancelled { return }
            var buffer = try await client.executeCommand("/bin/sh -c 'uname -srm'", maxResponseSize: 8_192)
            let banner = buffer.readString(length: buffer.readableBytes)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if Task.isCancelled { return }
            succeeded = true
            if banner.isEmpty {
                resultMessage = "连接成功，认证已通过。"
            } else {
                resultMessage = "连接成功：\(banner)"
            }
        } catch {
            if Task.isCancelled { return }
            succeeded = false
            resultMessage = "连接失败：\(SSHConnector.describe(error))"
        }
    }

    private func resolvePassword(for session: SSHSession, input: String?) -> String? {
        guard session.authMethod.usesPassword else { return nil }
        if let input, !input.isEmpty { return input }
        if session.rememberPassword {
            return KeychainStore.load(sessionID: session.id, kind: .password)
        }
        return nil
    }

    private func resolvePassphrase(for session: SSHSession, input: String?) -> String? {
        guard session.authMethod.usesPrivateKey else { return nil }
        if let input, !input.isEmpty { return input }
        if session.rememberPassphrase {
            return KeychainStore.load(sessionID: session.id, kind: .passphrase)
        }
        return nil
    }

    private func askHostKey(_ decision: HostKeyDecision) async -> Bool {
        guard let prompt = SSHConnector.makePrompt(from: decision) else { return true }
        hostKeyPrompt = prompt
        return await withCheckedContinuation { continuation in
            hostKeyContinuation = continuation
        }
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

/// Citadel 的认证闭包要求 Sendable。认证方法本身是引用类型，这里做显式装箱。
private final class AuthenticationBox: @unchecked Sendable {
    let method: SSHAuthenticationMethod

    init(_ method: SSHAuthenticationMethod) {
        self.method = method
    }
}
