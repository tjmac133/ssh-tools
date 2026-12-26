import SwiftUI

/// 左侧会话树：分组、快速重开、编辑、删除。
struct SidebarView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            Section("本地") {
                Button {
                    model.openLocalTerminal()
                } label: {
                    Label("本地终端", systemImage: "apple.terminal")
                }
                .buttonStyle(.plain)
            }

            Section("未分组") {
                sessionRows(model.library.sessions(in: nil))
            }

            ForEach(model.library.groups) { group in
                Section(group.name) {
                    sessionRows(model.library.sessions(in: group.id))
                }
                .contextMenu {
                    Button("重命名分组") {
                        model.renamingGroup = group
                        model.groupNameDraft = group.name
                        model.showGroupSheet = true
                    }
                    Button("删除分组", role: .destructive) {
                        model.library.deleteGroup(id: group.id)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button("快速连接") { model.openQuickConnect() }
                Spacer()
                Button {
                    model.showCloudSyncSheet = true
                } label: {
                    Image(systemName: "externaldrive.badge.icloud")
                }
                .help("网盘备份与同步")
                Button("新建分组") {
                    model.renamingGroup = nil
                    model.groupNameDraft = ""
                    model.showGroupSheet = true
                }
            }
            .padding(8)
        }
    }

    @ViewBuilder
    private func sessionRows(_ sessions: [SSHSession]) -> some View {
        if sessions.isEmpty {
            Text("没有会话")
                .foregroundStyle(.secondary)
        } else {
            ForEach(sessions) { session in
                Button {
                    model.open(session)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.name)
                        Text(session.displayTarget)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("打开") { model.open(session) }
                    Button("编辑") { model.edit(session) }
                    Menu("移动到") {
                        Button("未分组") { model.library.moveSession(id: session.id, to: nil) }
                        ForEach(model.library.groups) { group in
                            Button(group.name) { model.library.moveSession(id: session.id, to: group.id) }
                        }
                    }
                    Button("删除", role: .destructive) { model.deleteSession(session) }
                }
            }
        }
    }
}
