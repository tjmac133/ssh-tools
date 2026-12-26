import CryptoKit
import Foundation

/// 百度网盘开放平台 REST API 客户端（OAuth 授权、用户信息、三步上传、dlink 下载）。
enum BaiduNetdiskClient {
    struct OAuthTokens: Sendable {
        let accessToken: String
        let refreshToken: String?
        let expiresIn: Int?
    }

    struct UserInfo: Sendable {
        let accountName: String
    }

    /// 构造百度 OAuth 浏览器授权链接（桌面端使用 `redirect_uri=oob` 获取授权码）。
    static func authorizationURL(appKey: String) -> URL? {
        var components = URLComponents(string: "https://openapi.baidu.com/oauth/2.0/authorize")
        components?.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: appKey.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "redirect_uri", value: "oob"),
            URLQueryItem(name: "scope", value: "basic,netdisk")
        ]
        return components?.url
    }

    /// 用授权码换取 access_token 和 refresh_token。
    static func exchangeCode(code: String, appKey: String, secretKey: String) async throws -> OAuthTokens {
        var components = URLComponents(string: "https://openapi.baidu.com/oauth/2.0/token")
        components?.queryItems = [
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "code", value: code.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "client_id", value: appKey.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "client_secret", value: secretKey.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "redirect_uri", value: "oob")
        ]
        guard let url = components?.url else { throw CloudSyncError.invalidURL }
        let (data, response) = try await URLSession.shared.data(from: url)
        try ensureHTTP2xx(response, data: data)
        return try parseTokens(from: data)
    }

    /// 用 refresh_token 刷新 access_token。
    static func refreshToken(refreshToken: String, appKey: String, secretKey: String) async throws -> OAuthTokens {
        var components = URLComponents(string: "https://openapi.baidu.com/oauth/2.0/token")
        components?.queryItems = [
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: refreshToken),
            URLQueryItem(name: "client_id", value: appKey.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "client_secret", value: secretKey.trimmingCharacters(in: .whitespacesAndNewlines))
        ]
        guard let url = components?.url else { throw CloudSyncError.invalidURL }
        let (data, response) = try await URLSession.shared.data(from: url)
        try ensureHTTP2xx(response, data: data)
        return try parseTokens(from: data)
    }

    /// 获取已授权百度网盘账号信息，用于验证 Token 有效性与界面展示。
    static func fetchUserInfo(accessToken: String) async throws -> UserInfo {
        var components = URLComponents(string: "https://pan.baidu.com/rest/2.0/xpan/nas")
        components?.queryItems = [
            URLQueryItem(name: "method", value: "uinfo"),
            URLQueryItem(name: "access_token", value: accessToken)
        ]
        guard let url = components?.url else { throw CloudSyncError.invalidURL }
        let (data, response) = try await URLSession.shared.data(from: url)
        try ensureHTTP2xx(response, data: data)
        let json = try parseJSONObject(data)
        try checkBaiduErrno(json)
        let name = (json["netdisk_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (json["baidu_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? "百度网盘用户"
        return UserInfo(accountName: name)
    }

    /// 通过官方 precreate -> superfile2 -> create 三步上传覆盖备份文件。
    static func upload(data: Data, remotePath: String, accessToken: String) async throws {
        let normalizedPath = RemotePath.normalize(remotePath.hasPrefix("/") ? remotePath : "/\(remotePath)")
        let md5Hex = Insecure.MD5.hash(data: data)
            .map { String(format: "%02x", $0) }
            .joined()
        let blockListJSON = "[\"\(md5Hex)\"]"

        // 1. precreate
        let precreatePayload = try await postForm(
            urlString: "https://pan.baidu.com/rest/2.0/xpan/file?method=precreate&access_token=\(percentEncode(accessToken))",
            fields: [
                "path": normalizedPath,
                "size": String(data.count),
                "isdir": "0",
                "autoinit": "1",
                "rtype": "3",
                "block_list": blockListJSON
            ]
        )
        try checkBaiduErrno(precreatePayload)
        guard let uploadID = precreatePayload["uploadid"] as? String, !uploadID.isEmpty else {
            throw CloudSyncError.apiError("预上传未返回 uploadid。")
        }

        // 2. superfile2 分片上传（备份文件通常远小于 4MB，单分片 partseq=0 即可）
        var uploadComponents = URLComponents(string: "https://d.pcs.baidu.com/rest/2.0/pcs/superfile2")
        uploadComponents?.queryItems = [
            URLQueryItem(name: "method", value: "upload"),
            URLQueryItem(name: "access_token", value: accessToken),
            URLQueryItem(name: "type", value: "tmpfile"),
            URLQueryItem(name: "path", value: normalizedPath),
            URLQueryItem(name: "uploadid", value: uploadID),
            URLQueryItem(name: "partseq", value: "0")
        ]
        guard let uploadURL = uploadComponents?.url else { throw CloudSyncError.invalidURL }

        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"sshtools-backup.enc\"\r\n".utf8))
        body.append(Data("Content-Type: application/octet-stream\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var uploadRequest = URLRequest(url: uploadURL)
        uploadRequest.httpMethod = "POST"
        uploadRequest.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        uploadRequest.httpBody = body

        let (uploadRespData, uploadResp) = try await URLSession.shared.data(for: uploadRequest)
        try ensureHTTP2xx(uploadResp, data: uploadRespData)
        let uploadJSON = try parseJSONObject(uploadRespData)
        if let errCode = uploadJSON["error_code"] as? Int, errCode != 0 {
            let msg = (uploadJSON["error_msg"] as? String) ?? "分片上传失败（\(errCode)）"
            throw CloudSyncError.apiError(msg)
        }
        let uploadedMD5 = (uploadJSON["md5"] as? String) ?? md5Hex
        let finalBlockList = "[\"\(uploadedMD5)\"]"

        // 3. create
        let createPayload = try await postForm(
            urlString: "https://pan.baidu.com/rest/2.0/xpan/file?method=create&access_token=\(percentEncode(accessToken))",
            fields: [
                "path": normalizedPath,
                "size": String(data.count),
                "isdir": "0",
                "rtype": "3",
                "uploadid": uploadID,
                "block_list": finalBlockList
            ]
        )
        try checkBaiduErrno(createPayload)
    }

    /// 通过 list -> filemetas(dlink=1) -> 带 User-Agent 下载备份文件。
    static func download(remoteDirectory: String, fileName: String, accessToken: String) async throws -> Data {
        let dir = RemotePath.normalize(remoteDirectory.hasPrefix("/") ? remoteDirectory : "/\(remoteDirectory)")
        var listComponents = URLComponents(string: "https://pan.baidu.com/rest/2.0/xpan/file")
        listComponents?.queryItems = [
            URLQueryItem(name: "method", value: "list"),
            URLQueryItem(name: "dir", value: dir),
            URLQueryItem(name: "access_token", value: accessToken)
        ]
        guard let listURL = listComponents?.url else { throw CloudSyncError.invalidURL }
        let (listData, listResp) = try await URLSession.shared.data(from: listURL)
        try ensureHTTP2xx(listResp, data: listData)
        let listJSON = try parseJSONObject(listData)
        if let errno = listJSON["errno"] as? Int, errno == -9 {
            throw CloudSyncError.remoteFileNotFound
        }
        try checkBaiduErrno(listJSON)

        guard let entries = listJSON["list"] as? [[String: Any]],
              let matched = entries.first(where: { ($0["server_filename"] as? String) == fileName }),
              let fsID = matched["fs_id"] as? NSNumber else {
            throw CloudSyncError.remoteFileNotFound
        }

        var metaComponents = URLComponents(string: "https://pan.baidu.com/rest/2.0/xpan/multimedia")
        metaComponents?.queryItems = [
            URLQueryItem(name: "method", value: "filemetas"),
            URLQueryItem(name: "fsids", value: "[\(fsID.uint64Value)]"),
            URLQueryItem(name: "dlink", value: "1"),
            URLQueryItem(name: "access_token", value: accessToken)
        ]
        guard let metaURL = metaComponents?.url else { throw CloudSyncError.invalidURL }
        let (metaData, metaResp) = try await URLSession.shared.data(from: metaURL)
        try ensureHTTP2xx(metaResp, data: metaData)
        let metaJSON = try parseJSONObject(metaData)
        try checkBaiduErrno(metaJSON)

        guard let metaList = metaJSON["list"] as? [[String: Any]],
              let dlink = metaList.first?["dlink"] as? String,
              var dlinkComponents = URLComponents(string: dlink) else {
            throw CloudSyncError.apiError("未获取到文件下载链接。")
        }
        var items = dlinkComponents.queryItems ?? []
        items.append(URLQueryItem(name: "access_token", value: accessToken))
        dlinkComponents.queryItems = items
        guard let downloadURL = dlinkComponents.url else { throw CloudSyncError.invalidURL }

        var request = URLRequest(url: downloadURL)
        request.setValue("pan.baidu.com", forHTTPHeaderField: "User-Agent")
        let (fileData, fileResp) = try await URLSession.shared.data(for: request)
        try ensureHTTP2xx(fileResp, data: fileData)
        return fileData
    }

    private static func postForm(urlString: String, fields: [String: String]) async throws -> [String: Any] {
        guard let url = URL(string: urlString) else { throw CloudSyncError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let encoded = fields
            .map { "\(percentEncode($0.key))=\(percentEncode($0.value))" }
            .joined(separator: "&")
        request.httpBody = Data(encoded.utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        try ensureHTTP2xx(response, data: data)
        return try parseJSONObject(data)
    }

    private static func parseTokens(from data: Data) throws -> OAuthTokens {
        let json = try parseJSONObject(data)
        if let err = json["error"] as? String {
            let desc = (json["error_description"] as? String) ?? err
            throw CloudSyncError.apiError(desc)
        }
        guard let accessToken = json["access_token"] as? String, !accessToken.isEmpty else {
            throw CloudSyncError.apiError("授权响应缺少 access_token。")
        }
        return OAuthTokens(
            accessToken: accessToken,
            refreshToken: json["refresh_token"] as? String,
            expiresIn: json["expires_in"] as? Int
        )
    }

    private static func parseJSONObject(_ data: Data) throws -> [String: Any] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CloudSyncError.apiError("网盘返回了无法解析的数据。")
        }
        return obj
    }

    private static func checkBaiduErrno(_ json: [String: Any]) throws {
        guard let errno = json["errno"] as? Int, errno != 0 else { return }
        if errno == -6 || errno == 111 {
            throw CloudSyncError.apiError("百度网盘授权已失效（errno \(errno)），请重新绑定账号。")
        }
        let msg = (json["errmsg"] as? String) ?? "错误码 \(errno)"
        throw CloudSyncError.apiError(msg)
    }

    private static func ensureHTTP2xx(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200...299).contains(http.statusCode) else {
            let snippet = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw CloudSyncError.httpError(http.statusCode, snippet)
        }
    }

    private static func percentEncode(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=/?#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
