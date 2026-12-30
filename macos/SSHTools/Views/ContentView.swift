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
                if model.tabs.isEmpty {
                    emptyState
                } else {
                    ZStack {
                        ForEach(model.tabs) { tab in
                            let isSelected = tab.id == model.selectedTabID
                            SessionWorkspaceView(controller: tab)
                                .id(tab.id)
                                .opacity(isSelected ? 1 : 0)
                                .allowsHitTesting(isSelected)
                                .zIndex(isSelected ? 1 : 0)
                        }
                    }
                }
            }
        }
        .sheet(item: $model.editorSession) { session in
            SessionEditorView(
                session: session,
                isCreating: model.isCreatingSession,
                onCancel: { model.editorSession = nil },
                onSave: { draft, password, passphrase, connectImmediately in
                    model.saveEditor(
                        draft,
                        password: password,
                        passphrase: passphrase,
                        connectImmediately: connectImmediately
                    )
                }
            )
        }
        .sheet(isPresented: $model.showGroupSheet) {
            groupSheet
        }
        .sheet(item: $model.renamingSession) { _ in
            renameSessionSheet
        }
        .sheet(item: $model.renamingTab) { _ in
            renameTabSheet
        }
        .sheet(isPresented: $model.showCloudSyncSheet) {
            CloudSyncView(sync: model.cloudSync) {
                model.showCloudSyncSheet = false
            }
            .environmentObject(model)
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
                        Button {
                            model.selectedTabID = tab.id
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: tab.isLocal ? "apple.terminal" : "network")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(tab.tabTitle)
                            }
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
                    .contextMenu {
                        Button("重命名标签…") {
                            model.beginRenameTab(tab)
                        }
                        Button(tab.isLocal ? "新开本地终端" : "同主机新建会话") {
                            model.duplicateTab(tab)
                        }
                        Divider()
                        Button("关闭此会话") {
                            model.closeTab(tab.id)
                        }
                        Button("关闭其他会话") {
                            model.closeOtherTabs(keeping: tab.id)
                        }
                    }
                }
                Button {
                    model.openLocalTerminal()
                } label: {
                    Image(systemName: "apple.terminal")
                }
                .help("新建本地终端（⌘T）")
                Button {
                    model.openQuickConnect()
                } label: {
                    Image(systemName: "plus")
                }
                .help("添加主机并连接（⌘N）")
            }
            .padding(8)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Text("SSH Tools")
                .font(.largeTitle)
            Text("从左侧主机列表双击打开新会话（同一主机可同时开启多个会话），或直接添加主机。")
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("添加主机") { model.openQuickConnect() }
                    .buttonStyle(.borderedProminent)
                Button("打开本地终端") { model.openLocalTerminal() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var groupSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.renamingGroup != nil {
                Text("重命名分组")
                    .font(.title3)
            } else if let parentName = model.library.groupName(for: model.creatingGroupParentID) {
                Text("新建子分组")
                    .font(.title3)
                Text("上级分组：\(parentName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("新建分组")
                    .font(.title3)
            }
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
                        model.library.addGroup(named: name, parentID: model.creatingGroupParentID)
                    }
                    model.showGroupSheet = false
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 340)
    }

    private var renameSessionSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("重命名连接")
                .font(.title3)
            TextField("连接名称", text: $model.sessionNameDraft)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("取消") { model.renamingSession = nil }
                Button("保存") {
                    model.commitRenameSession()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.sessionNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 340)
    }

    private var renameTabSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("重命名会话标签")
                .font(.title3)
            TextField("标签名称", text: $model.tabNameDraft)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("取消") { model.renamingTab = nil }
                Button("保存") {
                    model.commitRenameTab()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.tabNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 340)
    }
}
