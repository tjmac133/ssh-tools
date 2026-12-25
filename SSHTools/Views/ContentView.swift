import SwiftUI

/// 主界面：左侧会话，右侧多标签工作区。
struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            VStack(spacing: 0) {
                tabBar
                Divider()
                if let tab = model.selectedTab {
                    SessionWorkspaceView(controller: tab)
                } else {
                    emptyState
                }
            }
        }
        .sheet(item: $model.editorSession) { session in
            SessionEditorView(
                session: session,
                isCreating: model.isCreatingSession,
                onCancel: { model.editorSession = nil },
                onSave: { draft, password, passphrase in
                    model.saveEditor(draft, password: password, passphrase: passphrase)
                }
            )
        }
        .sheet(isPresented: $model.showGroupSheet) {
            groupSheet
        }
        .alert("出错了", isPresented: Binding(
            get: { model.library.lastError != nil || model.alertMessage != nil },
            set: { if !$0 { model.library.lastError = nil; model.alertMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(model.alertMessage ?? model.library.lastError ?? "")
        }
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(model.tabs) { tab in
                    HStack(spacing: 6) {
                        Button(tab.tabTitle) {
                            model.selectedTabID = tab.id
                        }
                        .buttonStyle(.plain)
                        Button {
                            model.closeTab(tab.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(model.selectedTabID == tab.id ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                Button {
                    model.openQuickConnect()
                } label: {
                    Image(systemName: "plus")
                }
                .help("新建连接")
            }
            .padding(8)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Text("SSH Tools")
                .font(.largeTitle)
            Text("从左侧打开已保存会话，或快速连接一台主机。")
                .foregroundStyle(.secondary)
            Button("快速连接") { model.openQuickConnect() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var groupSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.renamingGroup == nil ? "新建分组" : "重命名分组")
                .font(.title3)
            TextField("分组名称", text: $model.groupNameDraft)
            HStack {
                Spacer()
                Button("取消") { model.showGroupSheet = false }
                Button("保存") {
                    let name = model.groupNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    if let group = model.renamingGroup {
                        model.library.renameGroup(id: group.id, to: name)
                    } else {
                        model.library.addGroup(named: name)
                    }
                    model.showGroupSheet = false
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 320)
    }
}
