import Foundation

/// 会话库：保存、分组、编辑、删除。文件里只有连接参数。
@MainActor
final class SessionLibrary: ObservableObject {
    @Published private(set) var groups: [SessionGroup] = []
    @Published private(set) var sessions: [SSHSession] = []
    @Published var lastError: String?

    private let fileURL: URL

    init(fileURL: URL = AppDirectories.sessionLibraryURL) {
        self.fileURL = fileURL
        load()
    }

    func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            groups = []
            sessions = []
            return
        }

        do {
            let data = try Data(contentsOf: fileURL)
            let snapshot = try JSONDecoder.sessionDecoder.decode(SessionLibrarySnapshot.self, from: data)
            groups = snapshot.groups.sorted { $0.sortOrder < $1.sortOrder }
            sessions = snapshot.sessions.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            lastError = nil
        } catch {
            lastError = SSHToolsError.libraryCorrupted.localizedDescription
        }
    }

    func sessions(in groupID: UUID?) -> [SSHSession] {
        sessions.filter { $0.groupID == groupID }
    }

    @discardableResult
    func upsert(_ session: SSHSession) -> SSHSession {
        var stored = session
        stored.updatedAt = Date()
        if let index = sessions.firstIndex(where: { $0.id == stored.id }) {
            sessions[index] = stored
        } else {
            sessions.append(stored)
        }
        persist()
        return stored
    }

    func deleteSession(id: UUID) {
        sessions.removeAll { $0.id == id }
        KeychainStore.deleteAll(sessionID: id)
        persist()
    }

    @discardableResult
    func addGroup(named name: String) -> SessionGroup {
        let group = SessionGroup(name: name, sortOrder: (groups.map(\.sortOrder).max() ?? -1) + 1)
        groups.append(group)
        persist()
        return group
    }

    func renameGroup(id: UUID, to name: String) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[index].name = name
        persist()
    }

    func deleteGroup(id: UUID) {
        groups.removeAll { $0.id == id }
        for index in sessions.indices where sessions[index].groupID == id {
            sessions[index].groupID = nil
        }
        persist()
    }

    func moveSession(id: UUID, to groupID: UUID?) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].groupID = groupID
        sessions[index].updatedAt = Date()
        persist()
    }

    func makeSnapshot() -> SessionLibrarySnapshot {
        SessionLibrarySnapshot(groups: groups, sessions: sessions)
    }

    /// 合并从网盘恢复的分组与会话，同 ID 会话保留更新时间较新的记录。
    func mergeSnapshot(_ snapshot: SessionLibrarySnapshot) {
        var groupMap = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0) })
        for group in snapshot.groups {
            groupMap[group.id] = group
        }
        groups = groupMap.values.sorted { $0.sortOrder < $1.sortOrder }

        var sessionMap = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        for incoming in snapshot.sessions {
            if let existing = sessionMap[incoming.id], existing.updatedAt > incoming.updatedAt {
                continue
            }
            sessionMap[incoming.id] = incoming
        }
        sessions = Array(sessionMap.values)
        persist()
    }

    private func persist() {
        sessions.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let snapshot = SessionLibrarySnapshot(groups: groups, sessions: sessions)
        do {
            let data = try JSONEncoder.sessionEncoder.encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
            lastError = nil
        } catch {
            lastError = "会话库写入失败：\(error.localizedDescription)"
        }
    }
}

private extension JSONEncoder {
    static var sessionEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension JSONDecoder {
    static var sessionDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
