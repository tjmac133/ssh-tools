import Citadel
import Foundation
import NIOCore
import NIOSSH

/// 一个已打开标签对应的 SSH 会话：登录、终端、SFTP、断线提示。
@MainActor
final class SSHSessionController: ObservableObject, Identifiable {
    enum AuxiliaryPanel: String, Equatable, CaseIterable {
        case files
        case hostMonitor
        case commands
    }

    enum ArchiveFormat: String, CaseIterable, Identifiable {
        case tarGz = "tar.gz"
        case zip = "zip"

        var id: String { rawValue }
        var title: String {
            switch self {
            case .tarGz: return ".tar.gz（推荐，通用）"
            case .zip: return ".zip"
            }
        }
    }

    enum Kind: Equatable {
        case ssh
        case local(shellPath: String, workingDirectory: String)
    }

    enum State: Equatable {
        case idle
        case connecting
        case connected
        case disconnected(String)
        case failed(String)
    }

    let id = UUID()
    let kind: Kind
    @Published var session: SSHSession
    @Published var state: State = .idle
    @Published var tabTitle: String
    @Published var hostKeyPrompt: HostKeyPrompt?
    @Published var credentialPrompt: CredentialPrompt?
    @Published var bannerMessage: String?
    @Published var currentDirectory: String = "."
    @Published var currentGitBranch: String?
    @Published var files: [RemoteFileItem] = []
    @Published var archiveStagingItems: [RemoteFileItem] = []
    @Published var fileError: String?
    @Published var isBrowsing = false
    @Published var transferStatus: String?
    @Published var editorPath: String?
    @Published var editorText: String = ""
    @Published var editorDirty = false
    @Published var pendingOpenPath: String?
    @Published var activePanel: AuxiliaryPanel? = .files
    @Published var followTerminalDirectory = true
    @Published var lastTerminalDirectory: String?
    @Published var hostMonitor: HostMonitorSnapshot?
    @Published var hostMonitorError: String?
    @Published var isCollectingHostMonitor = false
    @Published var commandWarning: String?
    @Published var inlineCommandHint: CommandUsageHint?
    @Published var inlineArgumentSuggestions: [CommandArgSuggestion] = []
    @Published var inlineCommandSuggestions: [CommandSnippet] = []

    var onSessionUpdated: ((SSHSession) -> Void)?

    private var client: SSHClient?
    private var sftp: SFTPService?
    private var localProcess: LocalTerminalProcess?
    private let outputHighlighter = TerminalOutputHighlighter()
    private var inputLineBuffer = ""
    private var commandHistory: [String] = []
    private var stdinWriter: TTYStdinWriter?
    private var stdinContinuation: AsyncStream<ByteBuffer>.Continuation?
    private var stdinTask: Task<Void, Never>?
    private var connectTask: Task<Void, Never>?
    private var ptyTask: Task<Void, Never>?
    private var hostMonitorTask: Task<Void, Never>?
    private var keepAliveTask: Task<Void, Never>?
    private var gitBranchTask: Task<Void, Never>?
    private var pendingPassword: String?
    private var pendingPassphrase: String?
    private var rememberPasswordChoice = false
    private var rememberPassphraseChoice = false
    private var hostKeyContinuation: CheckedContinuation<Bool, Never>?
    private var credentialContinuation: CheckedContinuation<String?, Never>?
    private var userClosed = false
    private var connectionGeneration: UInt64 = 0
    private var lastCols = 80
    private var lastRows = 24
    private var homeDirectory = "."
    private var applyingTerminalDirectory = false

    weak var terminalSink: TerminalSink?

    init(
        session: SSHSession,
        password: String? = nil,
        passphrase: String? = nil,
        onSessionUpdated: ((SSHSession) -> Void)? = nil
    ) {
        self.kind = .ssh
        self.session = session
        self.tabTitle = session.name
        self.pendingPassword = password
        self.pendingPassphrase = passphrase
        self.onSessionUpdated = onSessionUpdated
    }

    init(localName: String = "本地终端", workingDirectory: String = NSHomeDirectory()) {
        let shell = LocalTerminalProcess.defaultShell()
        self.kind = .local(shellPath: shell, workingDirectory: workingDirectory)
        self.session = SSHSession(
            name: localName,
            host: "localhost",
            port: 0,
            username: NSUserName(),
            authMethod: .password
        )
        self.tabTitle = localName
        self.activePanel = nil
    }

    var isLocal: Bool {
        if case .local = kind { return true }
        return false
    }

    var connectionSummary: String {
        switch kind {
        case .ssh:
            return session.displayTarget
        case .local(let shellPath, _):
            return "本地终端 · \(shellPath)"
        }
    }

    var isConnected: Bool {
        if case .connected = state { return true }
        return false
    }

    func connect() {
        guard state != .connecting, !isConnected else { return }
        userClosed = false
        connectionGeneration &+= 1
        let generation = connectionGeneration

        if case .local(let shellPath, let workingDirectory) = kind {
            connectLocal(shellPath: shellPath, workingDirectory: workingDirectory, generation: generation)
            return
        }

        state = .connecting
        bannerMessage = "正在连接 \(session.displayTarget)…"
        connectTask?.cancel()
        connectTask = Task { [weak self] in
            await self?.performConnect(generation: generation)
        }
    }

    private func connectLocal(shellPath: String, workingDirectory: String, generation: UInt64) {
        state = .connecting
        bannerMessage = "正在启动本地终端…"

        let process = LocalTerminalProcess(
            shellPath: shellPath,
            workingDirectory: workingDirectory,
            onOutput: { [weak self] bytes in
                Task { @MainActor [weak self] in
                    guard let self, self.connectionGeneration == generation else { return }
                    self.feedTerminal(bytes)
                }
            },
            onExit: { [weak self] exitCode in
                Task { @MainActor [weak self] in
                    guard let self, self.connectionGeneration == generation else { return }
                    self.localProcess = nil
                    self.handleRemoteDisconnect(
                        reason: "本地终端已退出（退出码 \(exitCode)）。",
                        generation: generation
                    )
                }
            }
        )

        do {
            try process.start(cols: lastCols, rows: lastRows)
            localProcess = process
            currentDirectory = (workingDirectory as NSString).expandingTildeInPath
            homeDirectory = NSHomeDirectory()
            lastTerminalDirectory = currentDirectory
            state = .connected
            bannerMessage = nil
            Task { await loadDirectory(currentDirectory) }
            if activePanel == .hostMonitor {
                startHostMonitorLoop()
            }
        } catch {
            let message = SSHConnector.describe(error)
            state = .failed(message)
            bannerMessage = message
        }
    }

    func disconnect(reason: String = "连接已关闭。") {
        userClosed = true
        connectionGeneration &+= 1
        connectTask?.cancel()
        connectTask = nil
        ptyTask?.cancel()
        ptyTask = nil
        hostMonitorTask?.cancel()
        hostMonitorTask = nil
        keepAliveTask?.cancel()
        keepAliveTask = nil
        stopStdinPipeline()
        outputHighlighter.reset()
        clearCommandTracking()
        resolveHostKey(accepted: false)
        resolveCredential(nil, remember: false)

        let sftp = self.sftp
        let client = self.client
        let local = self.localProcess
        self.sftp = nil
        self.client = nil
        self.localProcess = nil
        local?.stop()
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
        trackInputLine(data)
        sendRawTerminalBytes(data)
    }

    /// 从命令提醒面板填入或直接执行命令。
    func insertCommand(_ command: String, execute: Bool) {
        let payload = execute ? "\(command)\r" : command
        let bytes = Array(payload.utf8)
        if execute {
            clearCommandTracking()
        } else {
            inputLineBuffer = command
            refreshCommandAdvisories()
        }
        sendRawTerminalBytes(bytes[...])
    }

    /// 采纳实时输入联想：若当前输入已是目标命令前缀则只补全剩余部分，否则清行后填入。
    func applyInlineSuggestion(_ snippet: CommandSnippet) {
        let current = inputLineBuffer
        if snippet.command.lowercased().hasPrefix(current.lowercased()),
           snippet.command.count >= current.count {
            let suffix = String(snippet.command.dropFirst(current.count))
            let bytes = Array(suffix.utf8)
            inputLineBuffer = snippet.command
            refreshCommandAdvisories()
            sendRawTerminalBytes(bytes[...])
        } else {
            var bytes: [UInt8] = [0x15] // Ctrl+U 清空当前行
            bytes.append(contentsOf: snippet.command.utf8)
            inputLineBuffer = snippet.command
            refreshCommandAdvisories()
            sendRawTerminalBytes(bytes[...])
        }
    }

    func dismissCommandWarning() {
        commandWarning = nil
    }

    private func sendRawTerminalBytes(_ data: ArraySlice<UInt8>) {
        if let localProcess {
            localProcess.write(Array(data))
            return
        }
        guard let continuation = stdinContinuation else { return }
        var buffer = ByteBufferAllocator().buffer(capacity: data.count)
        buffer.writeBytes(data)
        continuation.yield(buffer)
    }

    private func feedTerminal(_ bytes: [UInt8]) {
        let highlighted = outputHighlighter.process(bytes, config: TerminalPreferences.shared.highlightConfig)
        terminalSink?.feed(highlighted)
    }

    /// 接收终端缓冲区当前光标行的真实内容（自动兼容 Tab 补全、上下键历史、左右移动编辑与粘贴）。
    func syncLiveTerminalLine(_ rawCursorLine: String?) {
        guard let rawCursorLine,
              let extracted = CommandSafetyAdvisor.extractCommand(fromTerminalLine: rawCursorLine) else {
            inputLineBuffer = ""
            commandWarning = nil
            inlineCommandHint = nil
            inlineArgumentSuggestions = []
            inlineCommandSuggestions = []
            return
        }
        if extracted != inputLineBuffer {
            inputLineBuffer = extracted
            refreshCommandAdvisories()
        }
    }

    private func trackInputLine(_ data: ArraySlice<UInt8>) {
        // 仅监听回车与中断键以记录历史并立即清空提示；实际行内容以终端光标行同步为准。
        for byte in data {
            switch byte {
            case 0x0D, 0x0A: // Enter
                clearCommandTracking(recordHistory: true)
                return
            case 0x03, 0x15, 0x04: // Ctrl+C, Ctrl+U, Ctrl+D
                clearCommandTracking(recordHistory: false)
                return
            default:
                break
            }
        }
    }

    /// 将点击的参数 / 子命令胶囊原地增量补全到控制台末尾（不清空前面已输入内容，不自动回车）。
    func applyArgumentSuggestion(_ arg: CommandArgSuggestion) {
        let insertion = arg.appendSpace ? "\(arg.token) " : arg.token
        let hasTrailingSpace = inputLineBuffer.last?.isWhitespace == true

        if hasTrailingSpace || inputLineBuffer.isEmpty {
            inputLineBuffer.append(insertion)
            sendRawTerminalBytes(Array(insertion.utf8)[...])
        } else {
            let lastToken = inputLineBuffer.split(separator: " ", omittingEmptySubsequences: false).last.map(String.init) ?? ""
            if arg.token.lowercased().hasPrefix(lastToken.lowercased()) {
                let suffix = String(insertion.dropFirst(lastToken.count))
                inputLineBuffer.append(suffix)
                sendRawTerminalBytes(Array(suffix.utf8)[...])
            } else {
                let backspaces = Array(repeating: UInt8(0x7F), count: lastToken.count)
                inputLineBuffer.removeLast(lastToken.count)
                inputLineBuffer.append(insertion)
                sendRawTerminalBytes((backspaces + Array(insertion.utf8))[...])
            }
        }
        refreshCommandAdvisories()
    }

    private func refreshCommandAdvisories() {
        let prefs = TerminalPreferences.shared
        if prefs.dangerousCommandWarningEnabled {
            commandWarning = CommandSafetyAdvisor.warning(for: inputLineBuffer)
        } else {
            commandWarning = nil
        }
        inlineCommandHint = CommandSafetyAdvisor.usageHint(for: inputLineBuffer)
        inlineArgumentSuggestions = CommandSafetyAdvisor.argumentSuggestions(for: inputLineBuffer)
        inlineCommandSuggestions = CommandSafetyAdvisor.suggestions(
            for: inputLineBuffer,
            snippets: prefs.allSnippets,
            history: commandHistory
        )
    }

    private func clearCommandTracking(recordHistory: Bool = false) {
        if recordHistory {
            let executed = inputLineBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if executed.count >= 2 {
                commandHistory.removeAll { $0 == executed }
                commandHistory.append(executed)
                if commandHistory.count > 50 {
                    commandHistory.removeFirst(commandHistory.count - 50)
                }
            }
            if isLocal {
                // 本地终端零子进程探测真实进程工作目录与 .git/HEAD，兼容 cd / z / .. / gco 等任意别名
                refreshGitBranch(delayNanoseconds: 250_000_000)
            } else {
                let lower = executed.lowercased()
                if lower.hasPrefix("git ") || lower == "cd" || lower.hasPrefix("cd ") {
                    refreshGitBranch(delayNanoseconds: 450_000_000)
                }
            }
        }
        inputLineBuffer = ""
        commandWarning = nil
        inlineCommandHint = nil
        inlineArgumentSuggestions = []
        inlineCommandSuggestions = []
    }

    /// 检测指定目录（默认当前终端/文件浏览目录）是否位于 Git 仓库中，若是则更新 `currentGitBranch`。
    func refreshGitBranch(for directory: String? = nil, delayNanoseconds: UInt64 = 0) {
        let targetDir = directory ?? lastTerminalDirectory ?? currentDirectory
        guard !targetDir.isEmpty else {
            currentGitBranch = nil
            return
        }
        gitBranchTask?.cancel()
        let generation = connectionGeneration
        gitBranchTask = Task { [weak self] in
            if delayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: delayNanoseconds)
            }
            guard let self, !Task.isCancelled, self.connectionGeneration == generation else { return }

            if self.isLocal {
                let liveCWD = directory ?? self.localProcess?.currentWorkingDirectory() ?? targetDir
                let expanded = (liveCWD as NSString).expandingTildeInPath
                if directory == nil, let realCWD = self.localProcess?.currentWorkingDirectory(), realCWD != self.lastTerminalDirectory {
                    self.lastTerminalDirectory = realCWD
                    self.applyTerminalDirectoryIfNeeded(realCWD)
                }
                let branch = Self.detectLocalGitBranch(at: expanded)
                guard !Task.isCancelled, self.connectionGeneration == generation else { return }
                self.currentGitBranch = branch
                return
            }

            guard let client = self.client else {
                self.currentGitBranch = nil
                return
            }
            let cmd = "/bin/sh -c \(Self.shellQuote("cd \(Self.shellQuote(targetDir)) 2>/dev/null && (git symbolic-ref --short HEAD 2>/dev/null || git rev-parse --short HEAD 2>/dev/null)"))"
            do {
                var buf = try await client.executeCommand(cmd, maxResponseSize: 1_024)
                guard !Task.isCancelled, self.connectionGeneration == generation else { return }
                let raw = (buf.readString(length: buf.readableBytes) ?? "")
                    .split(whereSeparator: \.isNewline)
                    .first
                    .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
                self.currentGitBranch = raw.isEmpty ? nil : raw
            } catch {
                guard !Task.isCancelled, self.connectionGeneration == generation else { return }
                self.currentGitBranch = nil
            }
        }
    }

    /// 本地零子进程读取 `.git/HEAD`（支持子目录向上查找及 worktree/submodule 的 `gitdir:` 文件）。
    nonisolated private static func detectLocalGitBranch(at directory: String) -> String? {
        let fm = FileManager.default
        var current = URL(fileURLWithPath: directory).standardizedFileURL
        for _ in 0..<64 {
            let dotGit = current.appendingPathComponent(".git")
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: dotGit.path, isDirectory: &isDir) {
                let headURL: URL
                if isDir.boolValue {
                    headURL = dotGit.appendingPathComponent("HEAD")
                } else if let content = try? String(contentsOf: dotGit, encoding: .utf8),
                          let firstLine = content.split(whereSeparator: \.isNewline).first,
                          firstLine.hasPrefix("gitdir:") {
                    let rawPath = firstLine.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                    let gitDirURL = rawPath.hasPrefix("/")
                        ? URL(fileURLWithPath: rawPath)
                        : current.appendingPathComponent(rawPath)
                    headURL = gitDirURL.appendingPathComponent("HEAD")
                } else {
                    return nil
                }

                guard let head = try? String(contentsOf: headURL, encoding: .utf8)
                    .trimmingCharacters(in: .whitespacesAndNewlines), !head.isEmpty else {
                    return nil
                }
                if head.hasPrefix("ref: refs/heads/") {
                    return String(head.dropFirst("ref: refs/heads/".count))
                }
                if head.hasPrefix("ref: ") {
                    return (String(head.dropFirst("ref: ".count)) as NSString).lastPathComponent
                }
                return String(head.prefix(7))
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            current = parent
        }
        return nil
    }

    func resizeTerminal(cols: Int, rows: Int) {
        lastCols = max(cols, 20)
        lastRows = max(rows, 8)
        if let localProcess {
            localProcess.resize(cols: lastCols, rows: lastRows)
            return
        }
        guard let writer = stdinWriter else { return }
        let targetCols = lastCols
        let targetRows = lastRows
        Task {
            try? await writer.changeSize(cols: targetCols, rows: targetRows, pixelWidth: 0, pixelHeight: 0)
        }
    }

    func resolveHostKey(accepted: Bool) {
        hostKeyPrompt = nil
        let continuation = hostKeyContinuation
        hostKeyContinuation = nil
        continuation?.resume(returning: accepted)
    }

    func resolveCredential(_ value: String?, remember: Bool) {
        if credentialPrompt?.kind == .password {
            rememberPasswordChoice = remember
        } else if credentialPrompt?.kind == .passphrase {
            rememberPassphraseChoice = remember
        }
        credentialPrompt = nil
        let continuation = credentialContinuation
        credentialContinuation = nil
        continuation?.resume(returning: value)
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
            if editorPath != nil, editorDirty, editorPath != item.path {
                pendingOpenPath = item.path
            } else {
                Task { await openTextFile(item.path) }
            }
        }
    }

    func confirmDiscardAndOpenPendingFile() {
        guard let path = pendingOpenPath else { return }
        pendingOpenPath = nil
        Task { await openTextFile(path) }
    }

    func cancelPendingOpenFile() {
        pendingOpenPath = nil
    }

    func selectPanel(_ panel: AuxiliaryPanel?) {
        activePanel = panel
        if panel == .hostMonitor {
            startHostMonitorLoop()
        } else {
            hostMonitorTask?.cancel()
            hostMonitorTask = nil
        }
    }

    func togglePanel(_ panel: AuxiliaryPanel) {
        if activePanel == panel {
            selectPanel(nil)
        } else {
            selectPanel(panel)
        }
    }

    func closePanel() {
        selectPanel(nil)
    }

    func collapseFileBrowser() {
        if activePanel == .files {
            selectPanel(nil)
        }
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
        refreshGitBranch(for: resolved)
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
        selectPanel(visible ? .hostMonitor : nil)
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
        guard isConnected else {
            hostMonitorError = SSHToolsError.notConnected.localizedDescription
            return
        }
        isCollectingHostMonitor = true
        defer { isCollectingHostMonitor = false }
        do {
            if isLocal {
                hostMonitor = try await HostMonitorService.collectLocal()
            } else if let client {
                hostMonitor = try await HostMonitorService.collect(client: client)
            } else {
                throw SSHToolsError.notConnected
            }
            hostMonitorError = nil
        } catch {
            hostMonitorError = "无法读取主机状态：\(SSHConnector.describe(error))"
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

    func stageForArchive(_ items: [RemoteFileItem]) {
        var added = 0
        for item in items {
            if !archiveStagingItems.contains(where: { $0.path == item.path }) {
                archiveStagingItems.append(item)
                added += 1
            }
        }
        if added > 0 {
            transferStatus = "已加入打包清单（新增 \(added) 项，共 \(archiveStagingItems.count) 项）"
        } else {
            transferStatus = "所选项目已在打包清单中（共 \(archiveStagingItems.count) 项）"
        }
    }

    func unstageForArchive(path: String) {
        archiveStagingItems.removeAll { $0.path == path }
    }

    func clearArchiveStaging() {
        archiveStagingItems.removeAll()
    }

    func createArchive(
        items: [RemoteFileItem],
        archiveName: String,
        format: ArchiveFormat,
        clearStagingAfter: Bool
    ) {
        let trimmed = archiveName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !items.isEmpty else {
            fileError = "请先选择至少一个文件或文件夹。"
            return
        }
        guard !trimmed.isEmpty, !trimmed.contains("/") else {
            fileError = "压缩包文件名无效。"
            return
        }
        let ext = ".\(format.rawValue)"
        let finalName = trimmed.lowercased().hasSuffix(ext) ? trimmed : "\(trimmed)\(ext)"
        let outputPath = isLocal
            ? RemotePath.join((currentDirectory as NSString).expandingTildeInPath, finalName)
            : RemotePath.join(currentDirectory, finalName)

        let resolvedPaths = items.map { item -> String in
            isLocal ? (item.path as NSString).expandingTildeInPath : item.path
        }
        let (baseDir, relPaths) = Self.computeArchiveBaseAndRelatives(paths: resolvedPaths)

        fileError = nil
        transferStatus = "正在打包 \(finalName)（共 \(items.count) 项）…"

        Task {
            do {
                if isLocal {
                    try await Self.runLocalArchive(
                        baseDir: baseDir,
                        relativePaths: relPaths,
                        outputPath: outputPath,
                        format: format
                    )
                } else {
                    guard let client else { throw SSHToolsError.notConnected }
                    let cmd = Self.buildRemoteArchiveCommand(
                        baseDir: baseDir,
                        relativePaths: relPaths,
                        outputPath: outputPath,
                        format: format
                    )
                    var outBuffer = try await client.executeCommand(cmd, maxResponseSize: 64_000)
                    let output = outBuffer.readString(length: outBuffer.readableBytes) ?? ""
                    if output.contains("__SSHTOOLS_ARCHIVE_ERR__") {
                        let detail = output.replacingOccurrences(of: "__SSHTOOLS_ARCHIVE_ERR__", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                        throw SSHToolsError.transferFailed(detail.isEmpty ? "远端打包命令执行失败。" : detail)
                    }
                }
                if clearStagingAfter {
                    archiveStagingItems.removeAll()
                }
                transferStatus = "已生成压缩包：\(finalName)（含 \(items.count) 项）"
                await loadDirectory(currentDirectory)
            } catch {
                transferStatus = nil
                fileError = "打包失败：\(SSHConnector.describe(error))"
            }
        }
    }

    /// 计算跨目录路径列表的最长公共父目录与对应相对路径，保证解压层级干净且无绝对路径风险。
    nonisolated private static func computeArchiveBaseAndRelatives(paths: [String]) -> (baseDir: String, relativePaths: [String]) {
        let normalized = paths.map { p -> String in
            var s = p
            while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
            return s
        }
        let parentComponentsList: [[String]] = normalized.map { p in
            let parent = (p as NSString).deletingLastPathComponent
            let parts = parent.split(separator: "/").map(String.init)
            return parts
        }
        var common = parentComponentsList.first ?? []
        for parts in parentComponentsList.dropFirst() {
            var idx = 0
            while idx < common.count && idx < parts.count && common[idx] == parts[idx] {
                idx += 1
            }
            common = Array(common.prefix(idx))
        }
        let baseDir = common.isEmpty ? "/" : "/" + common.joined(separator: "/")
        let prefix = baseDir == "/" ? "/" : baseDir + "/"
        let relatives = normalized.map { p -> String in
            if p.hasPrefix(prefix) {
                let rel = String(p.dropFirst(prefix.count))
                return rel.isEmpty ? "." : rel
            }
            return p.hasPrefix("/") ? String(p.dropFirst()) : p
        }
        return (baseDir, relatives)
    }

    nonisolated private static func shellQuote(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    nonisolated private static func buildRemoteArchiveCommand(
        baseDir: String,
        relativePaths: [String],
        outputPath: String,
        format: ArchiveFormat
    ) -> String {
        let quotedRels = relativePaths.map(shellQuote).joined(separator: " ")
        let cdCmd = "cd \(shellQuote(baseDir))"
        let core: String
        switch format {
        case .tarGz:
            core = "\(cdCmd) && tar -czf \(shellQuote(outputPath)) -- \(quotedRels)"
        case .zip:
            core = "\(cdCmd) && (command -v zip >/dev/null 2>&1 || { echo '远端主机未安装 zip 命令，请改用 .tar.gz 格式。'; exit 127; }) && zip -r \(shellQuote(outputPath)) \(quotedRels)"
        }
        return "/bin/sh -c \(shellQuote("(\(core)) 2>&1 || { echo '__SSHTOOLS_ARCHIVE_ERR__'; }"))"
    }

    nonisolated private static func runLocalArchive(
        baseDir: String,
        relativePaths: [String],
        outputPath: String,
        format: ArchiveFormat
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.currentDirectoryURL = URL(fileURLWithPath: baseDir)
            switch format {
            case .tarGz:
                process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
                process.arguments = ["-czf", outputPath, "--"] + relativePaths
            case .zip:
                process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
                process.arguments = ["-r", outputPath] + relativePaths
            }
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let msg = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                throw SSHToolsError.transferFailed(msg.isEmpty ? "本地打包失败（退出码 \(process.terminationStatus)）。" : msg)
            }
        }.value
    }

    func createDirectory(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/") else {
            fileError = "文件夹名称无效。"
            return
        }
        let target = RemotePath.join(currentDirectory, trimmed)
        Task {
            do {
                if isLocal {
                    try LocalFileService.createDirectory(at: target)
                } else if let sftp {
                    try await sftp.createDirectory(at: target)
                } else {
                    throw SSHToolsError.notConnected
                }
                transferStatus = "已新建文件夹：\(trimmed)"
                await loadDirectory(currentDirectory)
            } catch {
                fileError = "新建文件夹失败：\(SSHConnector.describe(error))"
            }
        }
    }

    func createFile(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/") else {
            fileError = "文件名无效。"
            return
        }
        let target = RemotePath.join(currentDirectory, trimmed)
        Task {
            do {
                if isLocal {
                    try LocalFileService.createEmptyFile(at: target)
                } else if let sftp {
                    try await sftp.createEmptyFile(at: target)
                } else {
                    throw SSHToolsError.notConnected
                }
                transferStatus = "已新建文件：\(trimmed)"
                await loadDirectory(currentDirectory)
            } catch {
                fileError = "新建文件失败：\(SSHConnector.describe(error))"
            }
        }
    }

    func renameItem(_ item: RemoteFileItem, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"), trimmed != item.name else { return }
        let parentDir = RemotePath.parent(of: item.path)
        let newPath = RemotePath.join(parentDir, trimmed)
        Task {
            do {
                if isLocal {
                    try LocalFileService.rename(from: item.path, to: newPath)
                } else if let sftp {
                    try await sftp.rename(from: item.path, to: newPath)
                } else {
                    throw SSHToolsError.notConnected
                }
                if editorPath == item.path {
                    editorPath = newPath
                }
                transferStatus = "已重命名为 \(trimmed)"
                await loadDirectory(currentDirectory)
            } catch {
                fileError = "重命名失败：\(SSHConnector.describe(error))"
            }
        }
    }

    func deleteItem(_ item: RemoteFileItem) {
        Task {
            do {
                if isLocal {
                    try LocalFileService.delete(path: item.path)
                } else if let sftp {
                    try await sftp.delete(path: item.path, isDirectory: item.isDirectory)
                } else {
                    throw SSHToolsError.notConnected
                }
                if editorPath == item.path {
                    closeEditor()
                }
                transferStatus = "已删除 \(item.name)"
                await loadDirectory(currentDirectory)
            } catch {
                fileError = "删除失败：\(SSHConnector.describe(error))"
            }
        }
    }

    func chmodItem(_ item: RemoteFileItem, octalString: String) {
        let cleaned = octalString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let mode = UInt32(cleaned, radix: 8), mode <= 0o7777 else {
            fileError = "权限格式无效，请输入八进制数字（如 755、644、600）。"
            return
        }
        Task {
            do {
                if isLocal {
                    try LocalFileService.chmod(path: item.path, permissions: mode)
                } else if let sftp {
                    try await sftp.chmod(path: item.path, permissions: mode)
                } else {
                    throw SSHToolsError.notConnected
                }
                transferStatus = "已将 \(item.name) 权限修改为 \(cleaned)"
                await loadDirectory(currentDirectory)
            } catch {
                fileError = "修改权限失败：\(SSHConnector.describe(error))"
            }
        }
    }

    private func performConnect(generation: UInt64) async {
        do {
            try SSHConnector.validate(session)
            let password = try await resolvePasswordIfNeeded()
            if generation != connectionGeneration || Task.isCancelled { return }
            let passphrase = try await resolvePassphraseIfNeeded()
            if generation != connectionGeneration || Task.isCancelled { return }

            let client = try await SSHConnector.connect(
                session: session,
                password: password,
                passphrase: passphrase
            ) { [weak self] decision in
                await self?.askHostKey(decision) ?? false
            }

            if generation != connectionGeneration || userClosed || Task.isCancelled {
                try? await client.close()
                return
            }

            try await finishConnect(
                client: client,
                password: password,
                passphrase: passphrase,
                generation: generation
            )
        } catch {
            if generation != connectionGeneration || userClosed || error is CancellationError {
                return
            }
            // 清空本次尝试缓存的凭据，确保点「重试」时可以重新输入正确密码或口令。
            pendingPassword = nil
            pendingPassphrase = nil
            rememberPasswordChoice = false
            rememberPassphraseChoice = false
            let message = SSHConnector.describe(error)
            state = .failed(message)
            bannerMessage = message
        }
    }

    private func finishConnect(
        client: SSHClient,
        password: String?,
        passphrase: String?,
        generation: UInt64
    ) async throws {
        self.client = client
        persistSecrets(password: password, passphrase: passphrase)

        client.onDisconnect { [weak self] in
            Task { @MainActor in
                self?.handleRemoteDisconnect(generation: generation)
            }
        }

        let sftpClient = try await client.openSFTP()
        if generation != connectionGeneration || userClosed || Task.isCancelled {
            try? await sftpClient.close()
            try? await client.close()
            return
        }

        let service = SFTPService(client: sftpClient)
        self.sftp = service
        currentDirectory = (try? await service.realPath(".")) ?? "."
        homeDirectory = currentDirectory
        lastTerminalDirectory = currentDirectory
        await loadDirectory(currentDirectory)

        if generation != connectionGeneration || userClosed || Task.isCancelled {
            return
        }

        state = .connected
        bannerMessage = nil
        if session.enableX11Forwarding {
            startX11Terminal(generation: generation)
        } else {
            startPTY(client: client, generation: generation)
        }
        startKeepAliveLoop(generation: generation)
        if activePanel == .hostMonitor {
            startHostMonitorLoop()
        }
    }

    /// 启用 X11 图形转发时，通过系统原生 `ssh -Y` 承载交互终端，完美兼容 XQuartz 与 xauth。
    private func startX11Terminal(generation: UInt64) {
        var args = [
            "-Y",
            "-C",
            "-o", "ServerAliveInterval=25",
            "-o", "ServerAliveCountMax=6",
            "-o", "StrictHostKeyChecking=accept-new",
            "-p", String(session.port)
        ]
        if session.authMethod.usesPrivateKey,
           let rawKey = session.privateKeyPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawKey.isEmpty {
            args.append(contentsOf: ["-i", (rawKey as NSString).expandingTildeInPath])
        }
        args.append("\(session.username)@\(session.host)")

        var extraEnv: [String: String] = [:]
        if let detectedDisplay = Self.resolveLocalX11Display() {
            extraEnv["DISPLAY"] = detectedDisplay
        } else {
            bannerMessage = "已开启 X11 转发，未检测到本机 XQuartz（请先安装并启动 XQuartz）。"
        }

        let process = LocalTerminalProcess(
            shellPath: "/usr/bin/ssh",
            arguments: args,
            workingDirectory: NSHomeDirectory(),
            extraEnvironment: extraEnv,
            onOutput: { [weak self] bytes in
                Task { @MainActor [weak self] in
                    guard let self, self.connectionGeneration == generation else { return }
                    self.feedTerminal(bytes)
                }
            },
            onExit: { [weak self] exitCode in
                Task { @MainActor [weak self] in
                    guard let self, self.connectionGeneration == generation else { return }
                    self.localProcess = nil
                    self.handleRemoteDisconnect(
                        reason: "X11 终端通道已断开（退出码 \(exitCode)）。",
                        generation: generation
                    )
                }
            }
        )

        do {
            try process.start(cols: lastCols, rows: lastRows)
            localProcess = process
        } catch {
            bannerMessage = "无法启动 X11 终端，已回退普通终端：\(SSHConnector.describe(error))"
            if let client {
                startPTY(client: client, generation: generation)
            }
        }
    }

    /// 查找本机 XQuartz 的 DISPLAY socket（Finder 启动的 .app 常未继承 DISPLAY）。
    private static func resolveLocalX11Display() -> String? {
        if let existing = ProcessInfo.processInfo.environment["DISPLAY"], !existing.isEmpty {
            return existing
        }
        let tmpDir = "/private/tmp"
        if let entries = try? FileManager.default.contentsOfDirectory(atPath: tmpDir) {
            for entry in entries where entry.hasPrefix("com.apple.launchd.") {
                let candidate = "\(tmpDir)/\(entry)/org.xquartz:0"
                if FileManager.default.fileExists(atPath: candidate) {
                    return candidate
                }
            }
        }
        if FileManager.default.fileExists(atPath: "/tmp/.X11-unix/X0") {
            return ":0"
        }
        return nil
    }

    /// 每 25 秒通过 SFTP 子通道发送一次轻量保活请求，防止服务端或 NAT/防火墙空闲断开连接。
    private func startKeepAliveLoop(generation: UInt64) {
        keepAliveTask?.cancel()
        keepAliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(25))
                if Task.isCancelled { break }
                guard let self, self.connectionGeneration == generation, self.isConnected else { break }
                guard let sftp = self.sftp else { continue }
                _ = try? await sftp.realPath(".")
            }
        }
    }

    private func startStdinPipeline(writer: TTYStdinWriter) {
        stopStdinPipeline()
        stdinWriter = writer
        let (stream, continuation) = AsyncStream<ByteBuffer>.makeStream()
        stdinContinuation = continuation
        stdinTask = Task {
            for await buffer in stream {
                if Task.isCancelled { break }
                try? await writer.write(buffer)
            }
        }
    }

    private func stopStdinPipeline() {
        stdinContinuation?.finish()
        stdinContinuation = nil
        stdinTask?.cancel()
        stdinTask = nil
        stdinWriter = nil
    }

    private func startPTY(client: SSHClient, generation: UInt64) {
        ptyTask?.cancel()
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
                        guard self.connectionGeneration == generation else { return }
                        self.startStdinPipeline(writer: outbound)
                    }
                    for try await chunk in inbound {
                        if Task.isCancelled { break }
                        switch chunk {
                        case .stdout(let buffer), .stderr(let buffer):
                            let bytes = Array(buffer.readableBytesView)
                            await MainActor.run {
                                guard self.connectionGeneration == generation else { return }
                                self.feedTerminal(bytes)
                            }
                        }
                    }
                }
                await MainActor.run {
                    self.handleRemoteDisconnect(generation: generation)
                }
            } catch {
                await MainActor.run {
                    if !self.userClosed {
                        self.handleRemoteDisconnect(
                            reason: "终端通道已断开：\(SSHConnector.describe(error))",
                            generation: generation
                        )
                    }
                }
            }
        }
    }

    private func handleRemoteDisconnect(
        reason: String = "与远端的连接已断开。",
        generation: UInt64
    ) {
        guard !userClosed, generation == connectionGeneration else { return }
        stopStdinPipeline()
        hostMonitorTask?.cancel()
        hostMonitorTask = nil
        keepAliveTask?.cancel()
        keepAliveTask = nil
        gitBranchTask?.cancel()
        gitBranchTask = nil
        currentGitBranch = nil
        state = .disconnected(reason)
        bannerMessage = reason
        fileError = reason
    }

    private func loadDirectory(_ path: String) async {
        if isLocal {
            isBrowsing = true
            defer { isBrowsing = false }
            do {
                let (resolved, items) = try LocalFileService.list(directory: path)
                files = items
                currentDirectory = resolved
                fileError = nil
                refreshGitBranch(for: resolved)
            } catch {
                fileError = "无法浏览目录：\(SSHConnector.describe(error))"
            }
            return
        }
        guard let sftp else {
            fileError = SSHToolsError.notConnected.localizedDescription
            return
        }
        isBrowsing = true
        defer { isBrowsing = false }
        do {
            let (resolved, items) = try await sftp.list(directory: path)
            files = items
            currentDirectory = resolved
            fileError = nil
            refreshGitBranch(for: resolved)
        } catch {
            fileError = "无法浏览目录：\(SSHConnector.describe(error))"
        }
    }

    private func openTextFile(_ path: String) async {
        if isLocal {
            do {
                editorText = try LocalFileService.readText(path: path)
                editorPath = path
                editorDirty = false
                fileError = nil
            } catch {
                fileError = SSHConnector.describe(error)
            }
            return
        }
        guard let sftp else { return }
        do {
            editorText = try await sftp.readText(path: path)
            editorPath = path
            editorDirty = false
            fileError = nil
        } catch {
            fileError = SSHConnector.describe(error)
        }
    }

    private func writeEditor(path: String) async {
        if isLocal {
            do {
                try LocalFileService.writeText(path: path, text: editorText)
                editorDirty = false
                transferStatus = "已保存 \(RemotePath.fileName(of: path))"
                await loadDirectory(currentDirectory)
            } catch {
                fileError = "保存失败：\(SSHConnector.describe(error))"
            }
            return
        }
        guard let sftp else { return }
        do {
            try await sftp.writeText(path: path, text: editorText)
            editorDirty = false
            transferStatus = "已写回 \(RemotePath.fileName(of: path))"
            await loadDirectory(currentDirectory)
        } catch {
            fileError = "保存失败：\(SSHConnector.describe(error))"
        }
    }

    private func performUpload(_ localURL: URL) async {
        if isLocal {
            let destPath = RemotePath.join(currentDirectory, localURL.lastPathComponent)
            do {
                try LocalFileService.copyFile(from: localURL, to: destPath)
                transferStatus = "已复制到当前目录：\(localURL.lastPathComponent)"
                await loadDirectory(currentDirectory)
            } catch {
                fileError = "复制失败：\(SSHConnector.describe(error))"
            }
            return
        }
        guard let sftp else { return }
        let accessed = localURL.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                localURL.stopAccessingSecurityScopedResource()
            }
        }
        let remotePath = RemotePath.join(currentDirectory, localURL.lastPathComponent)
        let fileName = localURL.lastPathComponent
        transferStatus = "正在上传 \(fileName)…"
        do {
            try await sftp.upload(localURL: localURL, remotePath: remotePath) { [weak self] done, total, resumed in
                let text = Self.formatTransferProgress(
                    action: resumed ? "续传上传" : "正在上传",
                    name: fileName,
                    done: done,
                    total: total
                )
                Task { @MainActor [weak self] in
                    self?.transferStatus = text
                }
            }
            transferStatus = "已上传 \(fileName)"
            await loadDirectory(currentDirectory)
        } catch {
            transferStatus = nil
            fileError = "上传中断（已保留断点，重连后再次上传可续传）：\(SSHConnector.describe(error))"
        }
    }

    private func performDownload(item: RemoteFileItem, localURL: URL) async {
        if isLocal {
            let sourcePath = (item.path as NSString).expandingTildeInPath
            if item.isDirectory && (localURL.path == sourcePath || localURL.path.hasPrefix(sourcePath + "/")) {
                fileError = "不能将文件夹复制到其自身目录内部。"
                return
            }
            do {
                try LocalFileService.copyFile(from: URL(fileURLWithPath: sourcePath), to: localURL.path)
                transferStatus = "已复制到 \(localURL.path)"
            } catch {
                fileError = "复制失败：\(SSHConnector.describe(error))"
            }
            return
        }
        guard let sftp else { return }
        let accessed = localURL.startAccessingSecurityScopedResource()
        let parentAccessed = localURL.deletingLastPathComponent().startAccessingSecurityScopedResource()
        defer {
            if accessed {
                localURL.stopAccessingSecurityScopedResource()
            }
            if parentAccessed {
                localURL.deletingLastPathComponent().stopAccessingSecurityScopedResource()
            }
        }
        let itemName = item.name
        if item.isDirectory {
            transferStatus = "正在扫描目录 \(itemName)…"
            do {
                let count = try await sftp.downloadDirectory(remotePath: item.path, localURL: localURL) { [weak self] done, total, relPath in
                    let text: String
                    if total == 0 {
                        text = "正在创建空目录 \(itemName)…"
                    } else if relPath.isEmpty {
                        text = "正在下载目录 \(itemName)（共 \(total) 个文件）…"
                    } else {
                        text = "正在下载目录 \(itemName)（\(done)/\(total)）：\(relPath)"
                    }
                    Task { @MainActor [weak self] in
                        self?.transferStatus = text
                    }
                }
                transferStatus = "已下载目录 \(itemName)（共 \(count) 个文件）到 \(localURL.path)"
            } catch {
                transferStatus = nil
                fileError = "目录下载中断（已保留未完成文件断点，再次下载可续传）：\(SSHConnector.describe(error))"
            }
            return
        }
        transferStatus = "正在下载 \(itemName)…"
        do {
            try await sftp.download(remotePath: item.path, localURL: localURL) { [weak self] done, total, resumed in
                let text = Self.formatTransferProgress(
                    action: resumed ? "续传下载" : "正在下载",
                    name: itemName,
                    done: done,
                    total: total
                )
                Task { @MainActor [weak self] in
                    self?.transferStatus = text
                }
            }
            transferStatus = "已下载到 \(localURL.path)"
        } catch {
            transferStatus = nil
            fileError = "下载中断（已保留断点，再次下载到同一位置可续传）：\(SSHConnector.describe(error))"
        }
    }

    nonisolated private static func formatTransferProgress(
        action: String,
        name: String,
        done: UInt64,
        total: UInt64
    ) -> String {
        let doneText = ByteCountFormatter.string(fromByteCount: Int64(done), countStyle: .file)
        guard total > 0 else {
            return "\(action) \(name)（\(doneText)）"
        }
        let percent = min(100, Int((Double(done) / Double(total)) * 100))
        let totalText = ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file)
        return "\(action) \(name)：\(percent)%（\(doneText) / \(totalText)）"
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
        var sessionChanged = false

        if session.authMethod.usesPassword {
            if rememberPasswordChoice || session.rememberPassword, let password, !password.isEmpty {
                do {
                    try KeychainStore.save(password, sessionID: session.id, kind: .password)
                    if !session.rememberPassword {
                        session.rememberPassword = true
                        sessionChanged = true
                    }
                } catch {
                    bannerMessage = error.localizedDescription
                }
            } else if !session.rememberPassword {
                KeychainStore.delete(sessionID: session.id, kind: .password)
            }
        } else {
            KeychainStore.delete(sessionID: session.id, kind: .password)
        }

        if session.authMethod.usesPrivateKey {
            if rememberPassphraseChoice || session.rememberPassphrase, let passphrase, !passphrase.isEmpty {
                do {
                    try KeychainStore.save(passphrase, sessionID: session.id, kind: .passphrase)
                    if !session.rememberPassphrase {
                        session.rememberPassphrase = true
                        sessionChanged = true
                    }
                } catch {
                    bannerMessage = error.localizedDescription
                }
            } else if !session.rememberPassphrase {
                KeychainStore.delete(sessionID: session.id, kind: .passphrase)
            }
        } else {
            KeychainStore.delete(sessionID: session.id, kind: .passphrase)
        }

        if sessionChanged {
            onSessionUpdated?(session)
        }
    }

    private func askHostKey(_ decision: HostKeyDecision) async -> Bool {
        guard let prompt = SSHConnector.makePrompt(from: decision) else { return true }
        hostKeyPrompt = prompt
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
}

/// 终端视图把远端输出喂进来。
protocol TerminalSink: AnyObject {
    func feed(_ bytes: [UInt8])
}
