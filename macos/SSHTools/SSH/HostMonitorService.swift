import Citadel
import Foundation
import NIOCore

/// 当前会话主机的一次运行快照。
struct HostMonitorSnapshot: Equatable {
    var collectedAt: Date
    var osText: String
    var uptimeText: String
    var loadText: String
    var cpuText: String
    var memoryText: String
    var diskText: String
    var networkText: String
}

/// 通过已登录的 SSH 连接采集远端 CPU、内存、磁盘和网络概况。
enum HostMonitorService {
    static func collect(client: SSHClient) async throws -> HostMonitorSnapshot {
        var buffer = try await client.executeCommand(shell(probeCommand), maxResponseSize: 64_000)
        let output = buffer.readString(length: buffer.readableBytes) ?? ""
        return parse(output, collectedAt: Date())
    }

    /// 采集本机运行状态（用于本地控制台会话）。
    static func collectLocal() async throws -> HostMonitorSnapshot {
        try await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", probeCommand]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let output = String(data: data, encoding: .utf8) ?? ""
            return parse(output, collectedAt: Date())
        }.value
    }

    /// 单次执行采集脚本：按系统类型分支，减少一次 SSH channel 开销。
    private static let probeCommand = """
    if [ "$(uname -s)" = "Darwin" ]; then
      echo '##OS##'
      uname -srm
      echo '##UPTIME##'
      uptime
      echo '##LOAD##'
      sysctl -n vm.loadavg
      echo '##CPU##'
      sysctl -n hw.ncpu
      echo '##MEM##'
      sysctl -n hw.memsize
      vm_stat
      echo '##DISK##'
      df -hP /
      echo '##NET##'
      ifconfig
    else
      echo '##OS##'
      uname -srm
      echo '##UPTIME##'
      (uptime -p 2>/dev/null || uptime)
      echo '##LOAD##'
      cat /proc/loadavg 2>/dev/null || true
      echo '##CPU##'
      (nproc 2>/dev/null || grep -c ^processor /proc/cpuinfo)
      echo '##MEM##'
      (free -m 2>/dev/null || awk '/MemTotal|MemAvailable/ {print}' /proc/meminfo)
      echo '##DISK##'
      df -hP / 2>/dev/null | tail -n +1
      echo '##NET##'
      (ip -br addr 2>/dev/null || ifconfig 2>/dev/null || true)
    fi
    """

    private static func parse(_ output: String, collectedAt: Date) -> HostMonitorSnapshot {
        let sections = split(output)
        return HostMonitorSnapshot(
            collectedAt: collectedAt,
            osText: sections["OS"] ?? "—",
            uptimeText: sections["UPTIME"] ?? "—",
            loadText: sections["LOAD"] ?? "—",
            cpuText: formatCPU(sections["CPU"]),
            memoryText: sections["MEM"] ?? "—",
            diskText: sections["DISK"] ?? "—",
            networkText: sections["NET"] ?? "—"
        )
    }

    private static func split(_ output: String) -> [String: String] {
        var result: [String: String] = [:]
        var current: String?
        var lines: [String] = []
        for raw in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if line.hasPrefix("##"), line.hasSuffix("##"), line.count > 4 {
                if let current {
                    result[current] = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                }
                current = String(line.dropFirst(2).dropLast(2))
                lines = []
            } else if current != nil {
                lines.append(line)
            }
        }
        if let current {
            result[current] = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    private static func formatCPU(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "—" }
        return "逻辑核心 \(raw)"
    }

    /// 用 /bin/sh 跑多行采集脚本，避免远端 exec 不经过 shell。
    private static func shell(_ script: String) -> String {
        let escaped = script.replacingOccurrences(of: "'", with: "'\\''")
        return "/bin/sh -c '\(escaped)'"
    }
}
