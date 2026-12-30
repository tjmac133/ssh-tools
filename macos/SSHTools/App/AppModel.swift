import Combine
import Foundation
import SwiftUI

/// 主窗口状态：会话库、已打开标签、编辑器和快速连接草稿。
@MainActor
final class AppModel: ObservableObject {
    enum HostConnectionStatus {
        case none
        case connecting
        case connected
        case disconnected
    }

    @Published var library = SessionLibrary()
    @Published var cloudSync = CloudSyncService()
    @Published var terminalPreferences = TerminalPreferences.shared
    @Published var tabs: [SSHSessionController] = []
    @Published var selectedTabID: UUID? {
        didSet {
            syncSelectedHostFromActiveTab()
        }
    }
    @Published var selectedHostID: UUID?
    @Published var editorSession: SSHSession?
    @Published var isCreatingSession = false
    @Published var groupNameDraft = ""
    @Published var showGroupSheet = false
    @Published var showCloudSyncSheet = false
    @Published var renamingGroup: SessionGroup?
    @Published var creatingGroupParentID: UUID?
    @Published var renamingSession: SSHSession?
    @Published var sessionNameDraft = ""
    @Published var renamingTab: SSHSessionController?
    @Published var tabNameDraft = ""
    @Published var alertMessage: String?

    private var cancellables = Set<AnyCancellable>()
    private var tabStateCancellables: [UUID: AnyCancellable] = [:]

    init() {
        // 会话库是独立的 ObservableObject，变化时要带动主窗口刷新。
        library.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        terminalPreferences.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        cloudSync.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        // 主机库或控制台偏好变更时，触发防抖自动加密备份（已绑定网盘且已保存主密码时生效）。
        library.$lastModifiedAt
            .dropFirst()
            .compactMap { $0 }
            .sink { [weak self] _ in
                guard let self else { return }
                self.cloudSync.scheduleAutoBackup(library: self.library, preferences: self.terminalPreferences)
            }
            .store(in: &cancellables)

        terminalPreferences.$lastModifiedAt
            .dropFirst()
            .compactMap { $0 }
            .sink { [weak self] _ in
                guard let self else { return }
                if self.cloudSync.config.includeTerminalPreferences {
                    self.cloudSync.scheduleAutoBackup(library: self.library, preferences: self.terminalPreferences)
                }
            }
            .store(in: &cancellables)
    }

    var backupReminderReason: String? {
        cloudSync.backupReminderReason(library: library, preferences: terminalPreferences)
    }

    var selectedTab: SSHSessionController? {
        tabs.first { $0.id == selectedTabID }
    }

    func openQuickConnect(inGroup groupID: UUID? = nil) {
        editorSession = SSHSession(name: "新主机", groupID: groupID, host: "", username: NSUserName())
        isCreatingSession = true
    }

    func beginCreateGroup(parentID: UUID? = nil) {
        renamingGroup = nil
        creatingGroupParentID = parentID
        groupNameDraft = ""
        showGroupSheet = true
    }

    func beginRenameGroup(_ group: SessionGroup) {
        renamingGroup = group
        creatingGroupParentID = group.parentID
        groupNameDraft = group.name
        showGroupSheet = true
    }

    func edit(_ session: SSHSession) {
        editorSession = session
        isCreatingSession = false
    }

    func beginRenameSession(_ session: SSHSession) {
        renamingSession = session
        sessionNameDraft = session.name
    }

    func commitRenameSession() {
        guard var target = renamingSession else { return }
        let trimmed = sessionNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        target.name = trimmed
        let stored = library.upsert(target)
        let matchingTabs = tabs.filter { !$0.isLocal && $0.session.id == stored.id }
        for (idx, tab) in matchingTabs.enumerated() {
            tab.session = stored
            tab.tabTitle = matchingTabs.count > 1 ? "\(stored.name) #\(idx + 1)" : stored.name
        }
        renamingSession = nil
    }

    /// 复制一个主机连接（保留分组、认证与 X11 配置，并安全复制 Keychain 中已保存的密码/私钥口令）。
    func duplicateSession(_ session: SSHSession) {
        let existingNames = Set(library.sessions.map(\.name))
        var copyName = "\(session.name) 副本"
        var index = 2
        while existingNames.contains(copyName) {
            copyName = "\(session.name) 副本 \(index)"
            index += 1
        }

        var copy = session
        copy.id = UUID()
        copy.name = copyName
        copy.updatedAt = Date()
        let stored = library.upsert(copy)

        if session.rememberPassword,
           let savedPassword = KeychainStore.load(sessionID: session.id, kind: .password),
           !savedPassword.isEmpty {
            try? KeychainStore.save(savedPassword, sessionID: stored.id, kind: .password)
        }
        if session.rememberPassphrase,
           let savedPassphrase = KeychainStore.load(sessionID: session.id, kind: .passphrase),
           !savedPassphrase.isEmpty {
            try? KeychainStore.save(savedPassphrase, sessionID: stored.id, kind: .passphrase)
        }
        selectedHostID = stored.id
    }

    func beginRenameTab(_ tab: SSHSessionController) {
        renamingTab = tab
        tabNameDraft = tab.tabTitle
    }

    func commitRenameTab() {
        guard let tab = renamingTab else { return }
        let trimmed = tabNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        tab.tabTitle = trimmed
        renamingTab = nil
    }

    func saveEditor(_ session: SSHSession, password: String?, passphrase: String?, connectImmediately: Bool = true) {
        var stored = session
        if stored.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            stored.name = stored.displayTarget
        }
        stored = library.upsert(stored)

        if stored.authMethod.usesPassword {
            if stored.rememberPassword, let password, !password.isEmpty {
                do {
                    try KeychainStore.save(password, sessionID: stored.id, kind: .password)
                } catch {
                    alertMessage = error.localizedDescription
                }
            } else if !stored.rememberPassword {
                KeychainStore.delete(sessionID: stored.id, kind: .password)
            }
        } else {
            KeychainStore.delete(sessionID: stored.id, kind: .password)
        }

        if stored.authMethod.usesPrivateKey {
            if stored.rememberPassphrase, let passphrase, !passphrase.isEmpty {
                do {
                    try KeychainStore.save(passphrase, sessionID: stored.id, kind: .passphrase)
                } catch {
                    alertMessage = error.localizedDescription
                }
            } else if !stored.rememberPassphrase {
                KeychainStore.delete(sessionID: stored.id, kind: .passphrase)
            }
        } else {
            KeychainStore.delete(sessionID: stored.id, kind: .passphrase)
        }

        editorSession = nil
        // 同步更新已打开同主机标签的名称与主机配置
        let matchingTabs = tabs.filter { !$0.isLocal && $0.session.id == stored.id }
        for (idx, tab) in matchingTabs.enumerated() {
            tab.session = stored
            tab.tabTitle = matchingTabs.count > 1 ? "\(stored.name) #\(idx + 1)" : stored.name
        }
        if connectImmediately {
            openNewSession(for: stored, password: password, passphrase: passphrase)
        }
    }

    /// 切换当前控制台标签，并自动同步左侧主机列表高亮。
    func selectTab(_ id: UUID?) {
        selectedTabID = id
    }

    /// 单击左侧主机：选中高亮；若该主机已有打开的控制台会话则切换过去（多会话时可循环切换），不自动新建会话。
    func selectHost(_ host: SSHSession) {
        selectedHostID = host.id
        let matching = tabs.filter { !$0.isLocal && $0.session.id == host.id }
        guard !matching.isEmpty else { return }
        if let currentID = selectedTabID,
           let currentIdx = matching.firstIndex(where: { $0.id == currentID }),
           matching.count > 1 {
            selectedTabID = matching[(currentIdx + 1) % matching.count].id
        } else {
            selectedTabID = matching[0].id
        }
    }

    /// 单击左侧「本地终端」：若已有本地终端标签则切换/循环切换；若尚无本地终端则直接打开一个。
    func selectLocalTerminal() {
        let localTabs = tabs.filter(\.isLocal)
        guard !localTabs.isEmpty else {
            openLocalTerminal()
            return
        }
        if let currentID = selectedTabID,
           let currentIdx = localTabs.firstIndex(where: { $0.id == currentID }),
           localTabs.count > 1 {
            selectedTabID = localTabs[(currentIdx + 1) % localTabs.count].id
        } else {
            selectedTabID = localTabs[0].id
        }
    }

    private func syncSelectedHostFromActiveTab() {
        guard let tab = selectedTab else { return }
        if tab.isLocal {
            selectedHostID = nil
        } else {
            selectedHostID = tab.session.id
        }
    }

    private func observeTabState(_ controller: SSHSessionController) {
        tabStateCancellables[controller.id] = controller.$state
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
    }

    /// 为指定主机新建一个独立会话标签（同一主机允许同时打开多个会话）。
    func openNewSession(for host: SSHSession, password: String? = nil, passphrase: String? = nil) {
        let existingCount = tabs.filter { !$0.isLocal && $0.session.id == host.id }.count
        let controller = SSHSessionController(
            session: host,
            password: password,
            passphrase: passphrase,
            onSessionUpdated: { [weak self] updated in
                self?.library.upsert(updated)
            }
        )
        if existingCount > 0 {
            controller.tabTitle = "\(host.name) #\(existingCount + 1)"
        }
        tabs.append(controller)
        observeTabState(controller)
        selectedHostID = host.id
        selectedTabID = controller.id
        controller.connect()
    }

    func open(_ session: SSHSession, password: String? = nil, passphrase: String? = nil) {
        openNewSession(for: session, password: password, passphrase: passphrase)
    }

    /// 基于当前标签再开一个同主机（或本地终端）的新会话。
    func duplicateTab(_ controller: SSHSessionController) {
        if controller.isLocal {
            openLocalTerminal(workingDirectory: controller.currentDirectory)
        } else {
            let latestHost = library.sessions.first { $0.id == controller.session.id } ?? controller.session
            openNewSession(for: latestHost)
        }
    }

    func activeSessionCount(for hostID: UUID) -> Int {
        tabs.filter { !$0.isLocal && $0.session.id == hostID }.count
    }

    var localSessionCount: Int {
        tabs.filter(\.isLocal).count
    }

    func hostConnectionStatus(for hostID: UUID) -> HostConnectionStatus {
        let matching = tabs.filter { !$0.isLocal && $0.session.id == hostID }
        guard !matching.isEmpty else { return .none }
        if matching.contains(where: { if case .connected = $0.state { return true }; return false }) {
            return .connected
        }
        if matching.contains(where: { if case .connecting = $0.state { return true }; return false }) {
            return .connecting
        }
        return .disconnected
    }

    func closeOtherTabs(keeping id: UUID) {
        let toClose = tabs.filter { $0.id != id }.map(\.id)
        for tabID in toClose {
            closeTab(tabID)
        }
    }

    func openLocalTerminal(workingDirectory: String = NSHomeDirectory()) {
        let localCount = tabs.filter(\.isLocal).count
        let title = localCount == 0 ? "本地终端" : "本地终端 \(localCount + 1)"
        let controller = SSHSessionController(localName: title, workingDirectory: workingDirectory)
        tabs.append(controller)
        observeTabState(controller)
        selectedTabID = controller.id
        controller.connect()
    }

    func closeTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].disconnect(reason: "标签已关闭。")
        tabStateCancellables.removeValue(forKey: id)
        tabs.remove(at: index)
        if selectedTabID == id {
            selectedTabID = tabs.last?.id
        }
    }

    func deleteSession(_ session: SSHSession) {
        tabs.filter { !$0.isLocal && $0.session.id == session.id }.forEach { closeTab($0.id) }
        if selectedHostID == session.id {
            selectedHostID = nil
        }
        library.deleteSession(id: session.id)
    }
}
