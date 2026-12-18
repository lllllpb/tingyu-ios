import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum WebDAVError: LocalizedError, Equatable {
    case badBase
    case unauthorized
    case notFound
    case http(Int)
    case parseFailed

    var errorDescription: String? {
        switch self {
        case .badBase: return "WebDAV 地址无效"
        case .unauthorized: return "WebDAV 用户名或密码错误 (401)"
        case .notFound: return "WebDAV 路径不存在 (404)"
        case .http(let code): return "WebDAV 返回 \(code)"
        case .parseFailed: return "WebDAV 返回无法解析"
        }
    }
}

/// WebDAV 客户端：`PROPFIND Depth:1` + Basic 认证 + Alist/OpenList `/dav/` 前缀兼容。
final class WebDAVClient {
    static let propfindBody = """
    <?xml version="1.0" encoding="utf-8"?>
    <d:propfind xmlns:d="DAV:">
      <d:prop>
        <d:displayname/>
        <d:resourcetype/>
        <d:getcontentlength/>
        <d:getlastmodified/>
      </d:prop>
    </d:propfind>
    """

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func basePath(base: String) -> String {
        guard let url = URL(string: base) else { return "" }
        return url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    func requestURL(base: String, path: String) -> URL? {
        let trimmedBase = base.hasSuffix("/") ? String(base.dropLast()) : base
        let encoded = path.isEmpty || path == "/" ? "" : WebDAVParsing.encodePath(path)
        return URL(string: trimmedBase + encoded)
    }

    func list(base: String, user: String, pass: String, path: String) async throws -> [MediaItem] {
        guard let url = requestURL(base: base, path: path) else { throw WebDAVError.badBase }
        var request = URLRequest(url: url)
        request.httpMethod = "PROPFIND"
        request.timeoutInterval = 25
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue(TingShuHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        if !user.isEmpty {
            request.setValue("Basic " + TingShuHTTP.base64("\(user):\(pass)"), forHTTPHeaderField: "Authorization")
        }
        request.httpBody = Data(Self.propfindBody.utf8)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw WebDAVError.parseFailed }
        if http.statusCode == 401 { throw WebDAVError.unauthorized }
        if http.statusCode == 404 { throw WebDAVError.notFound }
        guard (200...299).contains(http.statusCode) else { throw WebDAVError.http(http.statusCode) }

        let entries = WebDAVXMLParser.parse(data)
        if entries.isEmpty {
            // 空目录也可能只返回自身；无 entry 且 XML 非结构 → 解析失败
            if data.isEmpty { throw WebDAVError.parseFailed }
        }
        return WebDAVParsing.items(from: entries, requestPath: path, basePath: basePath(base: base))
    }

    /// 直链（静态版，供本地代理/缓存层重算，不需要实例）。
    static func resolveStatic(base: String, user: String, pass: String, path: String) -> (url: String, headers: [String: String]) {
        let trimmedBase = base.hasSuffix("/") ? String(base.dropLast()) : base
        let encoded = path.isEmpty || path == "/" ? "" : WebDAVParsing.encodePath(path)
        let url = trimmedBase + encoded
        var headers: [String: String] = ["User-Agent": TingShuHTTP.userAgent]
        if !user.isEmpty {
            headers["Authorization"] = "Basic " + TingShuHTTP.base64("\(user):\(pass)")
        }
        return (url, headers)
    }

    /// 直链：`base + encodePath(path)` + Basic 头。
    func resolve(base: String, user: String, pass: String, path: String) -> (url: String, headers: [String: String]) {
        let url = requestURL(base: base, path: path)?.absoluteString ?? ""
        var headers: [String: String] = ["User-Agent": TingShuHTTP.userAgent]
        if !user.isEmpty {
            headers["Authorization"] = "Basic " + TingShuHTTP.base64("\(user):\(pass)")
        }
        return (url, headers)
    }
}
