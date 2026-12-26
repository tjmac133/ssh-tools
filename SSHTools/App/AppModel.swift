import Combine
import Foundation
import SwiftUI

/// 主窗口状态：会话库、已打开标签、编辑器和快速连接草稿。
@MainActor
final class AppModel: ObservableObject {
    @Published var library = SessionLibrary()
    @Published var cloudSync = CloudSyncService()
    @Published var terminalPreferences = TerminalPreferences.shared
    @Published var tabs: [SSHSessionController] = []
    @Published var selectedTabID: UUID?
    @Published var editorSession: SSHSession?
    @Published var isCreatingSession = false
    @Published var groupNameDraft = ""
    @Published var showGroupSheet = false
    @Published var showCloudSyncSheet = false
    @Published var renamingGroup: SessionGroup?
    @Published var alertMessage: String?

    private var cancellables = Set<AnyCancellable>()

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
    }

    var selectedTab: SSHSessionController? {
        tabs.first { $0.id == selectedTabID }
    }

    func openQuickConnect() {
        editorSession = SSHSession(name: "新会话", host: "", username: NSUserName())
        isCreatingSession = true
    }

    func edit(_ session: SSHSession) {
        editorSession = session
        isCreatingSession = false
    }

    func saveEditor(_ session: SSHSession, password: String?, passphrase: String?) {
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
        open(stored, password: password, passphrase: passphrase)
    }

    func open(_ session: SSHSession, password: String? = nil, passphrase: String? = nil) {
        if let existing = tabs.first(where: { !$0.isLocal && $0.session.id == session.id && ($0.isConnected || $0.state == .connecting) }) {
            selectedTabID = existing.id
            return
        }
        let controller = SSHSessionController(
            session: session,
            password: password,
            passphrase: passphrase,
            onSessionUpdated: { [weak self] updated in
                self?.library.upsert(updated)
            }
        )
        tabs.append(controller)
        selectedTabID = controller.id
        controller.connect()
    }

    func openLocalTerminal(workingDirectory: String = NSHomeDirectory()) {
        let localCount = tabs.filter(\.isLocal).count
        let title = localCount == 0 ? "本地终端" : "本地终端 \(localCount + 1)"
        let controller = SSHSessionController(localName: title, workingDirectory: workingDirectory)
        tabs.append(controller)
        selectedTabID = controller.id
        controller.connect()
    }

    func closeTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].disconnect(reason: "标签已关闭。")
        tabs.remove(at: index)
        if selectedTabID == id {
            selectedTabID = tabs.last?.id
        }
    }

    func deleteSession(_ session: SSHSession) {
        tabs.filter { $0.session.id == session.id }.forEach { closeTab($0.id) }
        library.deleteSession(id: session.id)
    }
}
