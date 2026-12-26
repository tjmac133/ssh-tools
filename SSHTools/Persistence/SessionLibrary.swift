import Foundation

/// 会话库：保存、分组、编辑、删除。文件里只有连接参数。
@MainActor
final class SessionLibrary: ObservableObject {
    @Published private(set) var groups: [SessionGroup] = []
    @Published private(set) var sessions: [SSHSession] = []
    @Published private(set) var lastModifiedAt: Date?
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
            lastModifiedAt = sessions.map(\.updatedAt).max()
            lastError = nil
        } catch {
            lastError = SSHToolsError.libraryCorrupted.localizedDescription
        }
    }

    func sessions(in groupID: UUID?) -> [SSHSession] {
        sessions.filter { $0.groupID == groupID }
    }

    func childGroups(of parentID: UUID?) -> [SessionGroup] {
        groups
            .filter { $0.parentID == parentID }
            .sorted {
                if $0.sortOrder != $1.sortOrder {
                    return $0.sortOrder < $1.sortOrder
                }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    /// 按树形前序遍历展开全部分组（供下拉选择器与移动菜单显示层级）。
    func flattenedGroups() -> [(group: SessionGroup, depth: Int, path: String)] {
        var result: [(SessionGroup, Int, String)] = []
        var visited = Set<UUID>()

        func walk(parentID: UUID?, depth: Int, prefix: String) {
            for group in childGroups(of: parentID) {
                guard visited.insert(group.id).inserted else { continue }
                let path = prefix.isEmpty ? group.name : "\(prefix) / \(group.name)"
                result.append((group, depth, path))
                walk(parentID: group.id, depth: depth + 1, prefix: path)
            }
        }

        walk(parentID: nil, depth: 0, prefix: "")
        // 兜底：若存在孤儿 parentID，也展示出来避免数据丢失。
        for group in groups where !visited.contains(group.id) {
            result.append((group, 0, group.name))
        }
        return result
    }

    func groupName(for id: UUID?) -> String? {
        guard let id else { return nil }
        return groups.first { $0.id == id }?.name
    }

    /// 统计分组及其所有子分组下的主机总数。
    func totalSessionCount(in groupID: UUID) -> Int {
        var visited = Set<UUID>()
        func count(_ id: UUID) -> Int {
            guard visited.insert(id).inserted else { return 0 }
            let direct = sessions(in: id).count
            let nested = childGroups(of: id).reduce(0) { $0 + count($1.id) }
            return direct + nested
        }
        return count(groupID)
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
    func addGroup(named name: String, parentID: UUID? = nil) -> SessionGroup {
        let siblings = childGroups(of: parentID)
        let group = SessionGroup(
            name: name,
            sortOrder: (siblings.map(\.sortOrder).max() ?? -1) + 1,
            parentID: parentID
        )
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
        let parentOfDeleted = groups.first(where: { $0.id == id })?.parentID
        groups.removeAll { $0.id == id }
        // 子分组和主机均上移到上一层分组（顶级则回到未分组），避免误删下级数据。
        for index in groups.indices where groups[index].parentID == id {
            groups[index].parentID = parentOfDeleted
        }
        for index in sessions.indices where sessions[index].groupID == id {
            sessions[index].groupID = parentOfDeleted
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

    /// 合并从网盘恢复的分组与主机，同 ID 主机保留更新时间较新的记录。
    func mergeSnapshot(_ snapshot: SessionLibrarySnapshot) {
        var groupMap = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        for group in snapshot.groups {
            groupMap[group.id] = group
        }
        groups = groupMap.values.sorted { $0.sortOrder < $1.sortOrder }

        var sessionMap = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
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
            lastModifiedAt = Date()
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
