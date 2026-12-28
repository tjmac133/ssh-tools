import Foundation

/// 会话认证方式。密码和私钥口令不进入这个模型。
enum AuthMethod: String, Codable, CaseIterable, Identifiable {
    case password
    case privateKey
    case privateKeyAndPassword

    var id: String { rawValue }

    var title: String {
        switch self {
        case .password:
            return "密码"
        case .privateKey:
            return "私钥"
        case .privateKeyAndPassword:
            return "私钥 + 密码"
        }
    }

    var usesPassword: Bool {
        self == .password || self == .privateKeyAndPassword
    }

    var usesPrivateKey: Bool {
        self == .privateKey || self == .privateKeyAndPassword
    }
}

/// 一条可保存的 SSH 会话。只保存连接参数和凭据引用，不保存明文秘密。
struct SSHSession: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var groupID: UUID?
    var host: String
    var port: Int
    var username: String
    var authMethod: AuthMethod
    /// 私钥文件路径。私钥内容留在用户自己的文件里，不复制进应用目录。
    var privateKeyPath: String?
    /// 是否把密码写入 Keychain。
    var rememberPassword: Bool
    /// 是否把私钥口令写入 Keychain。
    var rememberPassphrase: Bool
    /// 是否启用 X11 图形转发（远端图形界面在本地 XQuartz 显示）。
    var enableX11Forwarding: Bool
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        groupID: UUID? = nil,
        host: String,
        port: Int = 22,
        username: String,
        authMethod: AuthMethod = .password,
        privateKeyPath: String? = nil,
        rememberPassword: Bool = false,
        rememberPassphrase: Bool = false,
        enableX11Forwarding: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.groupID = groupID
        self.host = host
        self.port = port
        self.username = username
        self.authMethod = authMethod
        self.privateKeyPath = privateKeyPath
        self.rememberPassword = rememberPassword
        self.rememberPassphrase = rememberPassphrase
        self.enableX11Forwarding = enableX11Forwarding
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.groupID = try container.decodeIfPresent(UUID.self, forKey: .groupID)
        self.host = try container.decode(String.self, forKey: .host)
        self.port = try container.decode(Int.self, forKey: .port)
        self.username = try container.decode(String.self, forKey: .username)
        self.authMethod = try container.decode(AuthMethod.self, forKey: .authMethod)
        self.privateKeyPath = try container.decodeIfPresent(String.self, forKey: .privateKeyPath)
        self.rememberPassword = try container.decodeIfPresent(Bool.self, forKey: .rememberPassword) ?? false
        self.rememberPassphrase = try container.decodeIfPresent(Bool.self, forKey: .rememberPassphrase) ?? false
        self.enableX11Forwarding = try container.decodeIfPresent(Bool.self, forKey: .enableX11Forwarding) ?? false
        self.updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    var displayTarget: String {
        "\(username)@\(host):\(port)"
    }
}

/// 主机分组（支持多级子分组）。
struct SessionGroup: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var sortOrder: Int
    var parentID: UUID?

    init(id: UUID = UUID(), name: String, sortOrder: Int = 0, parentID: UUID? = nil) {
        self.id = id
        self.name = name
        self.sortOrder = sortOrder
        self.parentID = parentID
    }
}

/// 本地会话库快照。
struct SessionLibrarySnapshot: Codable {
    var groups: [SessionGroup]
    var sessions: [SSHSession]
}

/// 已信任的主机公钥。只存公钥文本和指纹，不含任何登录秘密。
struct KnownHostRecord: Codable, Hashable {
    var host: String
    var port: Int
    var openSSHPublicKey: String
    var fingerprintSHA256: String
    var trustedAt: Date

    var identity: String {
        KnownHostRecord.identity(host: host, port: port)
    }

    static func identity(host: String, port: Int) -> String {
        "\(host.lowercased()):\(port)"
    }
}

/// 远端目录项。
struct RemoteFileItem: Identifiable, Hashable {
    var id: String { path }
    var name: String
    var path: String
    var isDirectory: Bool
    var size: UInt64?
    var permissions: UInt32?
    var modifiedAt: Date?

    var sizeText: String {
        guard let size, !isDirectory else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    var modifiedText: String {
        guard let modifiedAt else { return "—" }
        return modifiedAt.formatted(date: .abbreviated, time: .shortened)
    }
}

/// 主机指纹确认请求。连接会等到用户做出选择。
struct HostKeyPrompt: Identifiable {
    enum Kind {
        case firstSeen
        case changed
    }

    let id = UUID()
    var kind: Kind
    var host: String
    var port: Int
    var fingerprint: String
    var algorithm: String
    var previousFingerprint: String?
}

/// 连接过程中需要用户补全的凭据。
struct CredentialPrompt: Identifiable {
    enum Kind {
        case password
        case passphrase
    }

    let id = UUID()
    var kind: Kind
    var sessionName: String
    var allowsRemember: Bool
}

/// 应用内统一错误文案。
enum SSHToolsError: LocalizedError {
    case invalidSession(String)
    case missingPassword
    case missingPrivateKey
    case missingPassphrase
    case unsupportedPrivateKey(String)
    case hostKeyRejected
    case hostKeyChanged
    case notConnected
    case fileTooLarge(Int)
    case notTextFile
    case transferFailed(String)
    case libraryCorrupted

    var errorDescription: String? {
        switch self {
        case .invalidSession(let message):
            return message
        case .missingPassword:
            return "需要输入密码。"
        case .missingPrivateKey:
            return "需要选择私钥文件。"
        case .missingPassphrase:
            return "私钥已加密，需要输入口令。"
        case .unsupportedPrivateKey(let type):
            return "暂不支持这种私钥：\(type)。第一期支持 OpenSSH 格式的 Ed25519 和 RSA。"
        case .hostKeyRejected:
            return "已拒绝该主机指纹，连接中止。"
        case .hostKeyChanged:
            return "主机指纹与已保存记录不一致，连接已中止。"
        case .notConnected:
            return "当前会话尚未连接。"
        case .fileTooLarge(let limit):
            return "文件超过 \(limit) 字节，第一期只打开较小的文本文件。"
        case .notTextFile:
            return "这个文件看起来不是文本，无法在编辑器中打开。"
        case .transferFailed(let message):
            return message
        case .libraryCorrupted:
            return "本地会话库无法读取。"
        }
    }
}
