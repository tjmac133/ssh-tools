import SwiftUI

/// 展示当前会话主机的 CPU、内存、磁盘和网络概况。
struct HostMonitorView: View {
    @ObservedObject var controller: SSHSessionController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("主机状态")
                    .font(.headline)
                Spacer()
                if controller.isCollectingHostMonitor {
                    ProgressView()
                        .controlSize(.small)
                }
                Button("刷新") {
                    controller.refreshHostMonitor()
                }
                .disabled(!controller.isConnected)
                Button {
                    controller.showHostMonitor = false
                } label: {
                    Image(systemName: "sidebar.right")
                }
                .help("收起主机状态")
            }
            .padding(8)

            if let error = controller.hostMonitorError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 8)
            }

            if let snapshot = controller.hostMonitor {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        metric("系统", snapshot.osText)
                        metric("运行时间", snapshot.uptimeText)
                        metric("负载", snapshot.loadText)
                        metric("CPU", snapshot.cpuText)
                        metric("内存", snapshot.memoryText)
                        metric("磁盘", snapshot.diskText)
                        metric("网络", snapshot.networkText)
                        Text("采集时间 \(snapshot.collectedAt.formatted(date: .omitted, time: .standard))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
            } else if controller.isConnected {
                Text("正在读取主机运行情况…")
                    .foregroundStyle(.secondary)
                    .padding(8)
                Spacer()
            } else {
                Text("连接成功后可查看主机运行情况。")
                    .foregroundStyle(.secondary)
                    .padding(8)
                Spacer()
            }
        }
        .onAppear {
            controller.refreshHostMonitor()
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value.isEmpty ? "—" : value)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
        }
    }
}
