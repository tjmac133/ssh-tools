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

    static var cloudSyncConfigURL: URL {
        supportDirectory.appendingPathComponent("cloud_sync.json")
    }

    static var terminalPreferencesURL: URL {
        supportDirectory.appendingPathComponent("terminal_preferences.json")
    }

    /// 从网盘恢复的私钥与证书文件目录，权限收紧为仅当前用户可读写。
    static var syncedCertificatesDirectory: URL {
        let directory = supportDirectory.appendingPathComponent("Certificates", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        return directory
    }
}
