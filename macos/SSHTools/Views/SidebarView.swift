import SwiftUI

/// 左侧主机树：与右侧控制台双向联动，支持多级子分组、单击切会话、双击新建会话、编辑主机、移动分组与网盘同步入口。
struct SidebarView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            Section("本地") {
                localTerminalRow
            }

            Section("未分组") {
                sessionRows(model.library.sessions(in: nil))
            }

            let rootGroups = model.library.childGroups(of: nil)
            if !rootGroups.isEmpty {
                Section("主机分组") {
                    ForEach(rootGroups) { group in
                        GroupTreeView(group: group)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button("添加主机") { model.openQuickConnect() }
                Spacer()
                Button {
                    model.showCloudSyncSheet = true
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "externaldrive.badge.icloud")
                            .padding(.trailing, 4)
                            .padding(.top, 2)
                        if model.backupReminderReason != nil {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white, .red)
                                .offset(x: 4, y: -3)
                        }
                    }
                }
                .help(model.backupReminderReason ?? "网盘备份与同步（已是最新）")
                Button("新建分组") {
                    model.beginCreateGroup(parentID: nil)
                }
            }
            .padding(8)
        }
    }

    private var localTerminalRow: some View {
        let localCount = model.localSessionCount
        let isLocalActive = model.selectedTab?.isLocal == true

        return HStack(spacing: 8) {
            Label("本地终端", systemImage: "apple.terminal")
            Spacer()
            if localCount > 0 {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 6, height: 6)
                    Text("\(localCount)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.12))
                .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(isLocalActive ? Color.accentColor.opacity(0.18) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .help(localCount > 0 ? "单击切换到本地终端（多个可循环切换），双击新开本地终端" : "单击或双击打开本地终端")
        .onTapGesture(count: 2) {
            model.openLocalTerminal()
        }
        .onTapGesture(count: 1) {
            model.selectLocalTerminal()
        }
        .contextMenu {
            Button("新开本地终端") {
                model.openLocalTerminal()
            }
        }
    }

    @ViewBuilder
    private func sessionRows(_ sessions: [SSHSession]) -> some View {
        if sessions.isEmpty {
            Text("没有主机")
                .foregroundStyle(.secondary)
        } else {
            ForEach(sessions) { session in
                HostRowView(session: session)
            }
        }
    }
}

/// 递归展示多级子分组与下属主机；当选中主机位于子分组中时自动展开。
private struct GroupTreeView: View {
    @EnvironmentObject private var model: AppModel
    let group: SessionGroup
    @State private var isExpanded = true

    var body: some View {
        let subGroups = model.library.childGroups(of: group.id)
        let hosts = model.library.sessions(in: group.id)
        let totalCount = model.library.totalSessionCount(in: group.id)

        DisclosureGroup(isExpanded: $isExpanded) {
            ForEach(subGroups) { child in
                GroupTreeView(group: child)
            }
            if hosts.isEmpty && subGroups.isEmpty {
                Text("空分组")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(hosts) { session in
                    HostRowView(session: session)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isExpanded ? "folder.fill" : "folder")
                    .foregroundStyle(.blue)
                Text(group.name)
                    .fontWeight(.medium)
                Spacer()
                if totalCount > 0 {
                    Text("\(totalCount)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
            .contextMenu {
                Button("新建子分组") {
                    isExpanded = true
                    model.beginCreateGroup(parentID: group.id)
                }
                Button("在此分组添加主机") {
                    isExpanded = true
                    model.openQuickConnect(inGroup: group.id)
                }
                Divider()
                Button("重命名分组") {
                    model.beginRenameGroup(group)
                }
                Button("删除分组", role: .destructive) {
                    model.library.deleteGroup(id: group.id)
                }
            }
        }
        .onChange(of: model.selectedHostID) { _, newHostID in
            guard let newHostID, containsHost(newHostID, in: group.id) else { return }
            isExpanded = true
        }
    }

    private func containsHost(_ hostID: UUID, in groupID: UUID) -> Bool {
        if model.library.sessions(in: groupID).contains(where: { $0.id == hostID }) {
            return true
        }
        for child in model.library.childGroups(of: groupID) {
            if containsHost(hostID, in: child.id) {
                return true
            }
        }
        return false
    }
}

/// 单条主机行：单击选中并联动切换到已有会话，双击新建独立会话。
private struct HostRowView: View {
    @EnvironmentObject private var model: AppModel
    let session: SSHSession

    var body: some View {
        let activeCount = model.activeSessionCount(for: session.id)
        let status = model.hostConnectionStatus(for: session.id)
        let isSelected = model.selectedHostID == session.id

        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.name)
                    .fontWeight(isSelected ? .semibold : .regular)
                Text(session.displayTarget)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if activeCount > 0 {
                HStack(spacing: 4) {
                    Circle()
                        .fill(statusColor(status))
                        .frame(width: 6, height: 6)
                    Text("\(activeCount)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.12))
                .clipShape(Capsule())
                .help("当前已打开 \(activeCount) 个会话，单击切换会话，双击再开新会话")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .help(activeCount > 0 ? "单击切换到控制台会话（多会话可循环切换），双击新建会话" : "单击选中，双击新建会话")
        .onTapGesture(count: 2) {
            model.openNewSession(for: session)
        }
        .onTapGesture(count: 1) {
            model.selectHost(session)
        }
        .contextMenu {
            Button("新建会话") { model.openNewSession(for: session) }
            if activeCount > 0 {
                Button("切换到控制台会话") { model.selectHost(session) }
            }
            Divider()
            Button("重命名连接…") { model.beginRenameSession(session) }
            Button("复制连接") { model.duplicateSession(session) }
            Button("编辑主机") { model.edit(session) }
            Menu("移动到分组") {
                Button("未分组") { model.library.moveSession(id: session.id, to: nil) }
                let options = model.library.flattenedGroups()
                if !options.isEmpty {
                    Divider()
                    ForEach(options, id: \.group.id) { item in
                        Button(item.path) {
                            model.library.moveSession(id: session.id, to: item.group.id)
                        }
                    }
                }
            }
            Divider()
            Button("删除主机", role: .destructive) { model.deleteSession(session) }
        }
    }

    private func statusColor(_ status: AppModel.HostConnectionStatus) -> Color {
        switch status {
        case .connected:
            return .green
        case .connecting:
            return .orange
        case .disconnected:
            return .red
        case .none:
            return .secondary
        }
    }
}
