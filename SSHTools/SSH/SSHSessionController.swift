import Citadel
import Foundation
import NIOCore
import NIOSSH

/// 一个已打开标签对应的 SSH 会话：登录、终端、SFTP、断线提示。
@MainActor
final class SSHSessionController: ObservableObject, Identifiable {
    enum State: Equatable {
        case idle
        case connecting
        case connected
        case disconnected(String)
        case failed(String)
    }

    let id = UUID()
    @Published var session: SSHSession
    @Published var state: State = .idle
    @Published var tabTitle: String
    @Published var hostKeyPrompt: HostKeyPrompt?
    @Published var credentialPrompt: CredentialPrompt?
    @Published var bannerMessage: String?
    @Published var currentDirectory: String = "."
    @Published var files: [RemoteFileItem] = []
    @Published var fileError: String?
    @Published var isBrowsing = false
    @Published var transferStatus: String?
    @Published var editorPath: String?
    @Published var editorText: String = ""
    @Published var editorDirty = false
    @Published var showFileBrowser = true
    @Published var followTerminalDirectory = true
    @Published var lastTerminalDirectory: String?
    @Published var showHostMonitor = false
    @Published var hostMonitor: HostMonitorSnapshot?
    @Published var hostMonitorError: String?
    @Published var isCollectingHostMonitor = false

    private var client: SSHClient?
    private var sftp: SFTPService?
    private var stdinWriter: TTYStdinWriter?
    private var ptyTask: Task<Void, Never>?
    private var pendingPassword: String?
    private var pendingPassphrase: String?
    private var rememberPasswordChoice = false
    private var rememberPassphraseChoice = false
    private var hostKeyContinuation: CheckedContinuation<Bool, Never>?
    private var credentialContinuation: CheckedContinuation<String?, Never>?
    private var userClosed = false
    private var lastCols = 80
    private var lastRows = 24
    private var homeDirectory = "."
    private var applyingTerminalDirectory = false
    private var hostMonitorTask: Task<Void, Never>?

    weak var terminalSink: TerminalSink?

    init(session: SSHSession, password: String? = nil, passphrase: String? = nil) {
        self.session = session
        self.tabTitle = session.name
        self.pendingPassword = password
        self.pendingPassphrase = passphrase
    }

    var isConnected: Bool {
        if case .connected = state { return true }
        return false
    }

    func connect() {
        guard state != .connecting, !isConnected else { return }
        userClosed = false
        state = .connecting
        bannerMessage = "正在连接 \(session.displayTarget)…"
        Task { await self.performConnect() }
    }

    func disconnect(reason: String = "连接已关闭。") {
        userClosed = true
        ptyTask?.cancel()
        ptyTask = nil
        hostMonitorTask?.cancel()
        hostMonitorTask = nil
        stdinWriter = nil
        let sftp = self.sftp
        let client = self.client
        self.sftp = nil
        self.client = nil
        Task {
            await sftp?.close()
            try? await client?.close()
        }
        if case .connected = state {
            state = .disconnected(reason)
            bannerMessage = reason
        } else if case .connecting = state {
            state = .disconnected(reason)
            bannerMessage = reason
        }
    }

    func reconnect() {
        disconnect(reason: "正在重新连接…")
        userClosed = false
        connect()
    }

    func sendTerminalInput(_ data: ArraySlice<UInt8>) {
        guard let writer = stdinWriter else { return }
        var buffer = ByteBufferAllocator().buffer(capacity: data.count)
        buffer.writeBytes(data)
        Task {
            try? await writer.write(buffer)
        }
    }

    func resizeTerminal(cols: Int, rows: Int) {
        lastCols = max(cols, 20)
        lastRows = max(rows, 8)
        guard let writer = stdinWriter else { return }
        Task {
            try? await writer.changeSize(cols: lastCols, rows: lastRows, pixelWidth: 0, pixelHeight: 0)
        }
    }

    func resolveHostKey(accepted: Bool) {
        hostKeyPrompt = nil
        hostKeyContinuation?.resume(returning: accepted)
        hostKeyContinuation = nil
    }

    func resolveCredential(_ value: String?, remember: Bool) {
        if credentialPrompt?.kind == .password {
            rememberPasswordChoice = remember
        } else if credentialPrompt?.kind == .passphrase {
            rememberPassphraseChoice = remember
        }
        credentialPrompt = nil
        credentialContinuation?.resume(returning: value)
        credentialContinuation = nil
    }

    func refreshDirectory() {
        Task { await loadDirectory(currentDirectory) }
    }

    func openDirectory(_ path: String) {
        pauseDirectoryFollowForManualBrowse()
        Task { await loadDirectory(path) }
    }

    func goParent() {
        openDirectory(RemotePath.parent(of: currentDirectory))
    }

    func openItem(_ item: RemoteFileItem) {
        if item.isDirectory {
            openDirectory(item.path)
        } else {
            Task { await openTextFile(item.path) }
        }
    }

    func collapseFileBrowser() {
        showFileBrowser = false
    }

    func setFollowTerminalDirectory(_ enabled: Bool) {
        followTerminalDirectory = enabled
        if enabled {
            applyTerminalDirectoryIfNeeded(lastTerminalDirectory)
        }
    }

    /// 终端通过 OSC 7 上报当前目录。
    func handleTerminalDirectoryUpdate(_ raw: String?) {
        guard let raw, let path = RemotePath.directoryReportedByTerminal(raw) else { return }
        rememberTerminalDirectory(path)
    }

    /// 部分远端只把目录写进窗口标题，作为 OSC 7 的补充。
    func handleTerminalTitle(_ title: String) {
        guard let hint = RemotePath.directoryHint(fromTerminalTitle: title) else { return }
        let expanded = RemotePath.expandHome(hint, home: homeDirectory)
        rememberTerminalDirectory(expanded)
    }

    private func rememberTerminalDirectory(_ path: String) {
        let resolved = RemotePath.normalize(path)
        lastTerminalDirectory = resolved
        applyTerminalDirectoryIfNeeded(resolved)
    }

    private func applyTerminalDirectoryIfNeeded(_ path: String?) {
        guard followTerminalDirectory, isConnected, let path, !path.isEmpty else { return }
        if path == currentDirectory { return }
        applyingTerminalDirectory = true
        Task {
            await loadDirectory(path)
            applyingTerminalDirectory = false
        }
    }

    private func pauseDirectoryFollowForManualBrowse() {
        guard !applyingTerminalDirectory else { return }
        followTerminalDirectory = false
    }

    func setShowHostMonitor(_ visible: Bool) {
        showHostMonitor = visible
        if visible {
            startHostMonitorLoop()
        } else {
            hostMonitorTask?.cancel()
            hostMonitorTask = nil
        }
    }

    func refreshHostMonitor() {
        Task { await collectHostMonitor() }
    }

    private func startHostMonitorLoop() {
        hostMonitorTask?.cancel()
        hostMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.collectHostMonitor()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func collectHostMonitor() async {
        guard let client, isConnected else {
            hostMonitorError = SSHToolsError.notConnected.localizedDescription
            return
        }
        isCollectingHostMonitor = true
        defer { isCollectingHostMonitor = false }
        do {
            hostMonitor = try await HostMonitorService.collect(client: client)
            hostMonitorError = nil
        } catch {
            hostMonitorError = "无法读取主机状态：\(Self.describe(error))"
        }
    }

    func saveEditor() {
        guard let path = editorPath else { return }
        Task { await writeEditor(path: path) }
    }

    func closeEditor() {
        editorPath = nil
        editorText = ""
        editorDirty = false
    }

    func upload(localURL: URL) {
        Task { await performUpload(localURL) }
    }

    func download(item: RemoteFileItem, to localURL: URL) {
        Task { await performDownload(item: item, localURL: localURL) }
    }

    private func performConnect() async {
        do {
            try validateSession()
            let password = try await resolvePasswordIfNeeded()
            let passphrase = try await resolvePassphraseIfNeeded()
            try await connectOnce(password: password, passphrase: passphrase, allowAlgorithmRetry: true)
        } catch {
            if userClosed { return }
            state = .failed(Self.describe(error))
            bannerMessage = Self.describe(error)
        }
    }

    private func connectOnce(password: String?, passphrase: String?, allowAlgorithmRetry: Bool) async throws {
        let validator = HostKeyValidator(host: session.host, port: session.port)
        do {
            let client = try await makeClient(
                password: password,
                passphrase: passphrase,
                validator: validator,
                algorithms: SSHAlgorithms()
            )
            try await finishConnect(client: client, password: password, passphrase: passphrase)
        } catch {
            if let decision = validator.lastDecision, Self.needsHostKeyPrompt(decision) {
                let accepted = await askHostKey(decision)
                if accepted {
                    try await connectAfterTrust(decision, password: password, passphrase: passphrase)
                    return
                }
                throw decisionError(decision)
            }

            if allowAlgorithmRetry {
                let retryValidator = HostKeyValidator(host: session.host, port: session.port)
                do {
                    let client = try await makeClient(
                        password: password,
                        passphrase: passphrase,
                        validator: retryValidator,
                        algorithms: .all
                    )
                    try await finishConnect(client: client, password: password, passphrase: passphrase)
                    return
                } catch {
                    if let decision = retryValidator.lastDecision, Self.needsHostKeyPrompt(decision) {
                        let accepted = await askHostKey(decision)
                        if accepted {
                            try await connectAfterTrust(decision, password: password, passphrase: passphrase)
                            return
                        }
                        throw decisionError(decision)
                    }
                    throw error
                }
            }
            throw error
        }
    }

    private func connectAfterTrust(
        _ decision: HostKeyDecision,
        password: String?,
        passphrase: String?
    ) async throws {
        switch decision {
        case .unknown(let record), .changed(_, let record):
            KnownHostStore.shared.trust(record)
        case .trusted:
            break
        }
        let validator = HostKeyValidator(host: session.host, port: session.port)
        do {
            let client = try await makeClient(
                password: password,
                passphrase: passphrase,
                validator: validator,
                algorithms: SSHAlgorithms()
            )
            try await finishConnect(client: client, password: password, passphrase: passphrase)
        } catch {
            if let latest = validator.lastDecision, Self.needsHostKeyPrompt(latest) {
                throw decisionError(latest)
            }
            let retryValidator = HostKeyValidator(host: session.host, port: session.port)
            let client = try await makeClient(
                password: password,
                passphrase: passphrase,
                validator: retryValidator,
                algorithms: .all
            )
            try await finishConnect(client: client, password: password, passphrase: passphrase)
        }
    }

    private func makeClient(
        password: String?,
        passphrase: String?,
        validator: HostKeyValidator,
        algorithms: SSHAlgorithms
    ) async throws -> SSHClient {
        // 先解析私钥，失败时直接中止，避免用空密码去撞认证。
        let authentication = try Self.makeAuthentication(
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

    private func finishConnect(client: SSHClient, password: String?, passphrase: String?) async throws {
        self.client = client
        persistSecrets(password: password, passphrase: passphrase)

        client.onDisconnect { [weak self] in
            Task { @MainActor in
                self?.handleRemoteDisconnect()
            }
        }

        let sftpClient = try await client.openSFTP()
        let service = SFTPService(client: sftpClient)
        self.sftp = service
        currentDirectory = (try? await service.realPath(".")) ?? "."
        homeDirectory = currentDirectory
        lastTerminalDirectory = currentDirectory
        await loadDirectory(currentDirectory)

        state = .connected
        bannerMessage = nil
        startPTY(client: client)
        if showHostMonitor {
            startHostMonitorLoop()
        }
    }

    private func startPTY(client: SSHClient) {
        ptyTask = Task { [weak self] in
            guard let self else { return }
            let request = SSHChannelRequestEvent.PseudoTerminalRequest(
                wantReply: true,
                term: "xterm-256color",
                terminalCharacterWidth: self.lastCols,
                terminalRowHeight: self.lastRows,
                terminalPixelWidth: 0,
                terminalPixelHeight: 0,
                terminalModes: SSHTerminalModes([:])
            )

            do {
                try await client.withPTY(request) { inbound, outbound in
                    await MainActor.run {
                        self.stdinWriter = outbound
                    }
                    for try await chunk in inbound {
                        if Task.isCancelled { break }
                        switch chunk {
                        case .stdout(let buffer), .stderr(let buffer):
                            let bytes = Array(buffer.readableBytesView)
                            await MainActor.run {
                                self.terminalSink?.feed(bytes)
                            }
                        }
                    }
                }
                await MainActor.run {
                    self.handleRemoteDisconnect()
                }
            } catch {
                await MainActor.run {
                    if !self.userClosed {
                        self.handleRemoteDisconnect(reason: "终端通道已断开：\(Self.describe(error))")
                    }
                }
            }
        }
    }

    private func handleRemoteDisconnect(reason: String = "与远端的连接已断开。") {
        guard !userClosed else { return }
        stdinWriter = nil
        state = .disconnected(reason)
        bannerMessage = reason
        fileError = reason
    }

    private func loadDirectory(_ path: String) async {
        guard let sftp else {
            fileError = SSHToolsError.notConnected.localizedDescription
            return
        }
        isBrowsing = true
        defer { isBrowsing = false }
        do {
            let resolved = try await sftp.realPath(path)
            files = try await sftp.list(directory: resolved)
            currentDirectory = resolved
            fileError = nil
        } catch {
            fileError = "无法浏览目录：\(Self.describe(error))"
        }
    }

    private func openTextFile(_ path: String) async {
        guard let sftp else { return }
        do {
            editorText = try await sftp.readText(path: path)
            editorPath = path
            editorDirty = false
            fileError = nil
        } catch {
            fileError = Self.describe(error)
        }
    }

    private func writeEditor(path: String) async {
        guard let sftp else { return }
        do {
            try await sftp.writeText(path: path, text: editorText)
            editorDirty = false
            transferStatus = "已写回 \(RemotePath.fileName(of: path))"
            await loadDirectory(currentDirectory)
        } catch {
            fileError = "保存失败：\(Self.describe(error))"
        }
    }

    private func performUpload(_ localURL: URL) async {
        guard let sftp else { return }
        let accessed = localURL.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                localURL.stopAccessingSecurityScopedResource()
            }
        }
        let remotePath = RemotePath.join(currentDirectory, localURL.lastPathComponent)
        transferStatus = "正在上传 \(localURL.lastPathComponent)…"
        do {
            try await sftp.upload(localURL: localURL, remotePath: remotePath)
            transferStatus = "已上传 \(localURL.lastPathComponent)"
            await loadDirectory(currentDirectory)
        } catch {
            transferStatus = nil
            fileError = "上传失败：\(Self.describe(error))"
        }
    }

    private func performDownload(item: RemoteFileItem, localURL: URL) async {
        guard let sftp else { return }
        transferStatus = "正在下载 \(item.name)…"
        do {
            try await sftp.download(remotePath: item.path, localURL: localURL)
            transferStatus = "已下载到 \(localURL.path)"
        } catch {
            transferStatus = nil
            fileError = "下载失败：\(Self.describe(error))"
        }
    }

    private func validateSession() throws {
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

    private func resolvePasswordIfNeeded() async throws -> String? {
        guard session.authMethod.usesPassword else { return nil }
        if let pendingPassword, !pendingPassword.isEmpty {
            return pendingPassword
        }
        if session.rememberPassword, let saved = KeychainStore.load(sessionID: session.id, kind: .password) {
            pendingPassword = saved
            return saved
        }
        let entered = await askCredential(kind: .password)
        guard let entered, !entered.isEmpty else {
            throw SSHToolsError.missingPassword
        }
        pendingPassword = entered
        return entered
    }

    private func resolvePassphraseIfNeeded() async throws -> String? {
        guard session.authMethod.usesPrivateKey, let path = session.privateKeyPath else { return nil }
        if !PrivateKeyLoader.isEncrypted(path: path) {
            return nil
        }
        if let pendingPassphrase {
            return pendingPassphrase
        }
        if session.rememberPassphrase, let saved = KeychainStore.load(sessionID: session.id, kind: .passphrase) {
            pendingPassphrase = saved
            return saved
        }
        let entered = await askCredential(kind: .passphrase)
        guard let entered else {
            throw SSHToolsError.missingPassphrase
        }
        pendingPassphrase = entered
        return entered
    }

    private func persistSecrets(password: String?, passphrase: String?) {
        if session.authMethod.usesPassword {
            if rememberPasswordChoice || session.rememberPassword, let password {
                try? KeychainStore.save(password, sessionID: session.id, kind: .password)
                session.rememberPassword = true
            } else if !session.rememberPassword {
                KeychainStore.delete(sessionID: session.id, kind: .password)
            }
        } else {
            KeychainStore.delete(sessionID: session.id, kind: .password)
        }
        if session.authMethod.usesPrivateKey {
            if rememberPassphraseChoice || session.rememberPassphrase, let passphrase {
                try? KeychainStore.save(passphrase, sessionID: session.id, kind: .passphrase)
                session.rememberPassphrase = true
            } else if !session.rememberPassphrase {
                KeychainStore.delete(sessionID: session.id, kind: .passphrase)
            }
        } else {
            KeychainStore.delete(sessionID: session.id, kind: .passphrase)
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

    private func askCredential(kind: CredentialPrompt.Kind) async -> String? {
        credentialPrompt = CredentialPrompt(kind: kind, sessionName: session.name, allowsRemember: true)
        return await withCheckedContinuation { continuation in
            credentialContinuation = continuation
        }
    }

    private static func needsHostKeyPrompt(_ decision: HostKeyDecision) -> Bool {
        switch decision {
        case .trusted:
            return false
        case .unknown, .changed:
            return true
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

    nonisolated private static func makeAuthentication(
        session: SSHSession,
        password: String?,
        passphrase: String?
    ) throws -> SSHAuthenticationMethod {
        try SSHAuthenticationFactory.make(
            session: session,
            password: password,
            passphrase: passphrase
        )
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? SSHToolsError {
            return error.localizedDescription
        }
        if error is InvalidHostKey {
            return "主机指纹校验失败。"
        }
        return error.localizedDescription
    }
}

/// 终端视图把远端输出喂进来。
protocol TerminalSink: AnyObject {
    func feed(_ bytes: [UInt8])
}

/// Citadel 的认证闭包要求 Sendable。认证方法本身是引用类型，这里做显式装箱。
private final class AuthenticationBox: @unchecked Sendable {
    let method: SSHAuthenticationMethod

    init(_ method: SSHAuthenticationMethod) {
        self.method = method
    }
}
