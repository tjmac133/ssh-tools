import Darwin
import Foundation

/// 基于 macOS PTY（forkpty）的本地交互式 Shell 会话。
final class LocalTerminalProcess: @unchecked Sendable {
    private let lock = NSLock()
    private var masterFD: Int32 = -1
    private var childPID: pid_t = -1
    private var readSource: DispatchSourceRead?
    private var isStopped = false

    private let ioQueue = DispatchQueue(label: "com.shtools.local-terminal.io")
    private let onOutput: @Sendable ([UInt8]) -> Void
    private let onExit: @Sendable (Int32) -> Void

    let shellPath: String
    let arguments: [String]
    let workingDirectory: String
    let extraEnvironment: [String: String]

    init(
        shellPath: String? = nil,
        arguments: [String] = [],
        workingDirectory: String = NSHomeDirectory(),
        extraEnvironment: [String: String] = [:],
        onOutput: @escaping @Sendable ([UInt8]) -> Void,
        onExit: @escaping @Sendable (Int32) -> Void
    ) {
        self.shellPath = shellPath ?? Self.defaultShell()
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.extraEnvironment = extraEnvironment
        self.onOutput = onOutput
        self.onExit = onExit
    }

    deinit {
        stop()
    }

    func start(cols: Int, rows: Int) throws {
        var winSize = winsize(
            ws_row: UInt16(clamping: max(rows, 8)),
            ws_col: UInt16(clamping: max(cols, 20)),
            ws_xpixel: 0,
            ws_ypixel: 0
        )

        // 在 fork 之前准备好所有 C 字符串参数，确保子进程只调用 async-signal-safe 接口。
        let shellName = URL(fileURLWithPath: shellPath).lastPathComponent
        let cShell = strdup(shellPath)
        let cDir = strdup((workingDirectory as NSString).expandingTildeInPath)

        var envDict = ProcessInfo.processInfo.environment
        envDict["TERM"] = "xterm-256color"
        envDict["COLORTERM"] = "truecolor"
        if envDict["CLICOLOR"] == nil {
            envDict["CLICOLOR"] = "1"
        }
        if envDict["LSCOLORS"] == nil {
            envDict["LSCOLORS"] = "GxFxCxDxBxegedabagaced"
        }
        if envDict["LANG"] == nil {
            envDict["LANG"] = "zh_CN.UTF-8"
        }
        for (k, v) in extraEnvironment {
            envDict[k] = v
        }
        let envStrings = envDict.map { "\($0.key)=\($0.value)" }
        var cEnv: [UnsafeMutablePointer<CChar>?] = envStrings.map { strdup($0) }
        cEnv.append(nil)

        let argvStrings: [String] = arguments.isEmpty ? ["-\(shellName)"] : ([shellPath] + arguments)
        var cArgv: [UnsafeMutablePointer<CChar>?] = argvStrings.map { strdup($0) }
        cArgv.append(nil)

        defer {
            free(cShell)
            free(cDir)
            for ptr in cArgv where ptr != nil {
                free(ptr)
            }
            for ptr in cEnv where ptr != nil {
                free(ptr)
            }
        }

        var fd: Int32 = -1
        let pid = forkpty(&fd, nil, nil, &winSize)
        if pid < 0 {
            throw SSHToolsError.transferFailed("无法创建本地终端（errno \(errno)）。")
        }

        if pid == 0 {
            if let cDir {
                _ = chdir(cDir)
            }
            if let cShell {
                execve(cShell, &cArgv, &cEnv)
            }
            _exit(127)
        }

        // 父进程：设为非阻塞并用 DispatchSourceRead 异步读取输出。
        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        lock.lock()
        masterFD = fd
        childPID = pid
        isStopped = false
        lock.unlock()

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: ioQueue)
        source.setEventHandler { [weak self] in
            self?.drainOutput()
        }
        source.setCancelHandler {
            close(fd)
        }

        lock.lock()
        readSource = source
        lock.unlock()

        source.resume()
    }

    func write(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        ioQueue.async { [weak self] in
            guard let self else { return }
            let fd = self.currentMasterFD()
            guard fd >= 0 else { return }
            bytes.withUnsafeBytes { rawBuffer in
                guard let base = rawBuffer.baseAddress else { return }
                var written = 0
                while written < bytes.count {
                    let result = Darwin.write(fd, base.advanced(by: written), bytes.count - written)
                    if result > 0 {
                        written += result
                    } else if result < 0 && (errno == EINTR || errno == EAGAIN) {
                        continue
                    } else {
                        break
                    }
                }
            }
        }
    }

    func currentWorkingDirectory() -> String? {
        lock.lock()
        let pid = childPID
        lock.unlock()
        guard pid > 0 else { return nil }
        var pathInfo = proc_vnodepathinfo()
        let expectedSize = Int32(MemoryLayout<proc_vnodepathinfo>.stride)
        let result = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &pathInfo, expectedSize)
        guard result == expectedSize else { return nil }
        return withUnsafePointer(to: &pathInfo.pvi_cdir.vip_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { cStr in
                let path = String(cString: cStr)
                return path.isEmpty ? nil : path
            }
        }
    }

    func resize(cols: Int, rows: Int) {
        let fd = currentMasterFD()
        guard fd >= 0 else { return }
        var winSize = winsize(
            ws_row: UInt16(clamping: max(rows, 8)),
            ws_col: UInt16(clamping: max(cols, 20)),
            ws_xpixel: 0,
            ws_ypixel: 0
        )
        _ = ioctl(fd, TIOCSWINSZ, &winSize)
    }

    func stop() {
        lock.lock()
        if isStopped {
            lock.unlock()
            return
        }
        isStopped = true
        let pid = childPID
        let source = readSource
        childPID = -1
        masterFD = -1
        readSource = nil
        lock.unlock()

        source?.cancel()
        if pid > 0 {
            _ = kill(pid, SIGHUP)
            _ = kill(pid, SIGTERM)
            var status: Int32 = 0
            _ = waitpid(pid, &status, WNOHANG)
        }
    }

    private func drainOutput() {
        let fd = currentMasterFD()
        guard fd >= 0 else { return }
        var buffer = [UInt8](repeating: 0, count: 8192)
        while true {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count > 0 {
                onOutput(Array(buffer[0..<count]))
            } else if count == 0 {
                handleEOF()
                return
            } else {
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    return
                }
                if errno == EINTR {
                    continue
                }
                handleEOF()
                return
            }
        }
    }

    private func handleEOF() {
        lock.lock()
        if isStopped {
            lock.unlock()
            return
        }
        isStopped = true
        let pid = childPID
        let source = readSource
        childPID = -1
        masterFD = -1
        readSource = nil
        lock.unlock()

        source?.cancel()

        var exitCode: Int32 = 0
        if pid > 0 {
            var status: Int32 = 0
            if waitpid(pid, &status, 0) > 0 {
                if (status & 0x7f) == 0 {
                    exitCode = (status >> 8) & 0xff
                } else {
                    exitCode = 128 + (status & 0x7f)
                }
            }
        }
        onExit(exitCode)
    }

    private func currentMasterFD() -> Int32 {
        lock.lock()
        defer { lock.unlock() }
        return masterFD
    }

    static func defaultShell() -> String {
        if let envShell = ProcessInfo.processInfo.environment["SHELL"],
           !envShell.isEmpty,
           FileManager.default.isExecutableFile(atPath: envShell) {
            return envShell
        }
        if FileManager.default.isExecutableFile(atPath: "/bin/zsh") {
            return "/bin/zsh"
        }
        return "/bin/sh"
    }
}
