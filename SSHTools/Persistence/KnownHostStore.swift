import Foundation

/// 已确认的主机公钥。用来做指纹校验和变更告警。
final class KnownHostStore: @unchecked Sendable {
    static let shared = KnownHostStore()

    private let fileURL: URL
    private let lock = NSLock()
    private var records: [String: KnownHostRecord] = [:]

    init(fileURL: URL = AppDirectories.knownHostsURL) {
        self.fileURL = fileURL
        load()
    }

    func record(host: String, port: Int) -> KnownHostRecord? {
        lock.lock()
        defer { lock.unlock() }
        return records[KnownHostRecord.identity(host: host, port: port)]
    }

    func trust(_ record: KnownHostRecord) {
        lock.lock()
        records[record.identity] = record
        let snapshot = Array(records.values)
        lock.unlock()
        persist(snapshot)
    }

    func forget(host: String, port: Int) {
        lock.lock()
        records.removeValue(forKey: KnownHostRecord.identity(host: host, port: port))
        let snapshot = Array(records.values)
        lock.unlock()
        persist(snapshot)
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let list = try? decoder.decode([KnownHostRecord].self, from: data) else { return }
        lock.lock()
        records = Dictionary(uniqueKeysWithValues: list.map { ($0.identity, $0) })
        lock.unlock()
    }

    private func persist(_ snapshot: [KnownHostRecord]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
