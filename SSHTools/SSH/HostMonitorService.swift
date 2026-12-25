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
    var rawError: String?
}

/// 通过已登录的 SSH 连接采集远端 CPU、内存、磁盘和网络概况。
enum HostMonitorService {
    static func collect(client: SSHClient) async throws -> HostMonitorSnapshot {
        var osBuffer = try await client.executeCommand(shell("uname -s"), maxResponseSize: 1_024)
        let os = (osBuffer.readString(length: osBuffer.readableBytes) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let command = os == "Darwin" ? darwinCommand : linuxCommand
        var buffer = try await client.executeCommand(shell(command), maxResponseSize: 64_000)
        let output = buffer.readString(length: buffer.readableBytes) ?? ""
        return parse(output, collectedAt: Date())
    }

    /// Linux 用 /proc 和常见命令，避免依赖图形化工具。
    private static let linuxCommand = """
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
    """

    /// macOS 远端没有 /proc，改用 sysctl、vm_stat 和 ifconfig。
    private static let darwinCommand = """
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
            networkText: sections["NET"] ?? "—",
            rawError: nil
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
