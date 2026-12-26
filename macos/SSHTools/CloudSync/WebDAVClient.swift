import Foundation

/// 通用 WebDAV 客户端（兼容 Alist 挂载百度网盘、坚果云、Nextcloud 等）。
enum WebDAVClient {
    static func testConnection(baseURL: String, username: String, password: String) async throws {
        let rootURL = try resolveURL(baseURL: baseURL, relativePath: "")
        var request = makeRequest(url: rootURL, method: "PROPFIND", username: username, password: password)
        request.setValue("0", forHTTPHeaderField: "Depth")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { return }
        if (200...299).contains(http.statusCode) || http.statusCode == 207 {
            return
        }
        // 部分 WebDAV 服务不支持 PROPFIND 根目录时回退 OPTIONS。
        if http.statusCode == 405 {
            let optionsReq = makeRequest(url: rootURL, method: "OPTIONS", username: username, password: password)
            let (optData, optResp) = try await URLSession.shared.data(for: optionsReq)
            if let optHTTP = optResp as? HTTPURLResponse, (200...299).contains(optHTTP.statusCode) {
                return
            }
            let detail = String(data: optData.prefix(200), encoding: .utf8) ?? ""
            throw CloudSyncError.httpError((optResp as? HTTPURLResponse)?.statusCode ?? http.statusCode, detail)
        }
        let detail = String(data: data.prefix(200), encoding: .utf8) ?? ""
        throw CloudSyncError.httpError(http.statusCode, detail)
    }

    static func upload(
        data: Data,
        remoteDirectory: String,
        fileName: String,
        baseURL: String,
        username: String,
        password: String
    ) async throws {
        let trimmedDir = remoteDirectory.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        if !trimmedDir.isEmpty {
            try await ensureDirectory(
                path: trimmedDir,
                baseURL: baseURL,
                username: username,
                password: password
            )
        }

        let relative = trimmedDir.isEmpty ? fileName : "\(trimmedDir)/\(fileName)"
        let fileURL = try resolveURL(baseURL: baseURL, relativePath: relative)
        var request = makeRequest(url: fileURL, method: "PUT", username: username, password: password)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.httpBody = data

        let (respData, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { return }
        guard (200...299).contains(http.statusCode) else {
            let detail = String(data: respData.prefix(200), encoding: .utf8) ?? ""
            throw CloudSyncError.httpError(http.statusCode, detail)
        }
    }

    static func download(
        remoteDirectory: String,
        fileName: String,
        baseURL: String,
        username: String,
        password: String
    ) async throws -> Data {
        let trimmedDir = remoteDirectory.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let relative = trimmedDir.isEmpty ? fileName : "\(trimmedDir)/\(fileName)"
        let fileURL = try resolveURL(baseURL: baseURL, relativePath: relative)
        let request = makeRequest(url: fileURL, method: "GET", username: username, password: password)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { return data }
        if http.statusCode == 404 {
            throw CloudSyncError.remoteFileNotFound
        }
        guard (200...299).contains(http.statusCode) else {
            let detail = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw CloudSyncError.httpError(http.statusCode, detail)
        }
        return data
    }

    private static func ensureDirectory(
        path: String,
        baseURL: String,
        username: String,
        password: String
    ) async throws {
        var current = ""
        for part in path.split(separator: "/") {
            current = current.isEmpty ? String(part) : "\(current)/\(part)"
            let dirURL = try resolveURL(baseURL: baseURL, relativePath: current)
            let req = makeRequest(url: dirURL, method: "MKCOL", username: username, password: password)
            let (_, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse,
               ![200, 201, 204, 301, 302, 405, 409].contains(http.statusCode) {
                throw CloudSyncError.httpError(http.statusCode, "创建远端目录 \(current) 失败")
            }
        }
    }

    private static func resolveURL(baseURL: String, relativePath: String) throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw CloudSyncError.invalidURL
        }
        for segment in relativePath.split(separator: "/") {
            url.appendPathComponent(String(segment))
        }
        return url
    }

    private static func makeRequest(url: URL, method: String, username: String, password: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        if !username.isEmpty || !password.isEmpty {
            let token = Data("\(username):\(password)".utf8).base64EncodedString()
            request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }
}
