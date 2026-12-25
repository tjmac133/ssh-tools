import Foundation

/// 应用自己的本地目录。会话库和主机指纹放这里，秘密不放这里。
enum AppDirectories {
    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let directory = base.appendingPathComponent("SSHTools", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static var sessionLibraryURL: URL {
        supportDirectory.appendingPathComponent("sessions.json")
    }

    static var knownHostsURL: URL {
        supportDirectory.appendingPathComponent("known_hosts.json")
    }
}
