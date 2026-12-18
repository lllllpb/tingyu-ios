import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum QuarkError: LocalizedError, Equatable {
    case invalidCookie
    case http(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .invalidCookie:
            return "Cookie 已失效，请重新复制"
        case .http(let message):
            return message
        case .network(let message):
            return "无法连接夸克：\(message)"
        }
    }
}

struct QuarkResolved: Equatable {
    var url: String
    var headers: [String: String]
}

/// 夸克网盘非官方接口客户端：4 host 轮询、列表、解析直链 + 5 分钟探活节流。
final class QuarkClient {
    static let hosts: [String] = [
        "https://drive-pc.quark.cn/1/clouddrive",
        "https://drive-m.quark.cn/1/clouddrive",
        "https://drive.quark.cn/1/clouddrive",
        "https://drive-h.quark.cn/1/clouddrive"
    ]
    static let probeInterval: TimeInterval = 300
    /// 直链解析结果内存缓存（ADR §4.7：8 分钟），按 fid 缓存并绑定 Cookie 指纹。
    static let resolveCacheTTL: TimeInterval = 480
    static let resolveCacheLimit = 200
    static let probeHistoryLimit = 64

    private struct ResolveCacheEntry {
        var resolved: QuarkResolved
        var at: Date
        var cookieTag: String
    }

    private let session: URLSession
    private let probeLock = NSLock()
    private var lastProbeAt: [String: Date] = [:]
    private let cacheLock = NSLock()
    private var resolveCache: [String: ResolveCacheEntry] = [:]

    init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - 请求构造

    private func makeURL(host: String, path: String, query: [(String, String)]) -> URL? {
        var comp = URLComponents(string: host + path)
        comp?.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        return comp?.url
    }

    private func baseRequest(url: URL, cookie: String, method: String) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
        req.setValue(TingShuHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        req.setValue(TingShuHTTP.quarkReferer, forHTTPHeaderField: "Referer")
        req.setValue(TingShuHTTP.quarkOrigin, forHTTPHeaderField: "Origin")
        return req
    }

    private func sendChecked(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw QuarkError.network("无响应")
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw QuarkError.invalidCookie
        }
        // 同时校验 status 与 code：HTTP 200 + status:200 + code:31004 必须判失败
        if !QuarkParsing.isBusinessSuccess(data) {
            let message = QuarkParsing.message(data) ?? "HTTP \(http.statusCode)"
            if message.lowercased().contains("require_login") || QuarkParsing.statusCode(data) == 401 || http.statusCode == 401 {
                throw QuarkError.invalidCookie
            }
            throw QuarkError.http(message)
        }
        return (data, http)
    }

    // MARK: - 列表

    func list(fid: String, cookie: String, page: Int = 1, size: Int = 200) async throws -> (items: [MediaItem], total: Int) {
        let safePage = max(1, page)
        let safeSize = max(1, min(200, size))
        let query: [(String, String)] = [
            ("pr", "ucpro"),
            ("fr", "pc"),
            ("uc_param_str", ""),
            ("pdir_fid", fid.isEmpty ? "0" : fid),
            ("_page", "\(safePage)"),
            ("_size", "\(safeSize)"),
            ("_fetch_total", "1"),
            ("_fetch_sub_dirs", "0"),
            ("_sort", "file_type:asc,file_name:asc")
        ]
        var lastError: QuarkError = .network("无法连接")
        for host in Self.hosts {
            guard let url = makeURL(host: host, path: "/file/sort", query: query) else { continue }
            let request = baseRequest(url: url, cookie: cookie, method: "GET")
            do {
                let (data, _) = try await sendChecked(request)
                if let parsed = QuarkParsing.parseList(data) {
                    return parsed
                }
                lastError = .http("返回格式异常")
            } catch let error as QuarkError {
                if error == .invalidCookie { throw error }
                lastError = error
            } catch {
                lastError = .network(error.localizedDescription)
            }
        }
        throw lastError
    }

    /// 夸克根/目录全量：200 条一页，最多翻 100 页（Api.listAll）。
    func listAll(fid: String, cookie: String) async throws -> [MediaItem] {
        var all: [MediaItem] = []
        for page in 1...100 {
            let result = try await list(fid: fid, cookie: cookie, page: page, size: 200)
            all.append(contentsOf: result.items)
            if result.items.count < 200 { break }
        }
        return all
    }

    // MARK: - 解析直链

    /// 清除某个 fid 的解析缓存（401/403 重解析前调用，避免命中旧失效直链）。
    func invalidate(fid: String) {
        cacheLock.lock()
        resolveCache.removeValue(forKey: fid)
        cacheLock.unlock()
    }

    func resolve(fid: String, cookie: String) async throws -> QuarkResolved {
        let cookieTag = String(MD5.hex(cookie).prefix(8))
        cacheLock.lock()
        if let cached = resolveCache[fid], cached.cookieTag == cookieTag,
           Date().timeIntervalSince(cached.at) < Self.resolveCacheTTL {
            cacheLock.unlock()
            return cached.resolved
        }
        cacheLock.unlock()

        let body: [String: Any] = ["fids": [fid]]
        var lastError: QuarkError = .network("无法连接")
        for host in Self.hosts {
            guard let url = makeURL(host: host, path: "/file/download", query: [("pr", "ucpro"), ("fr", "pc")]) else { continue }
            var request = baseRequest(url: url, cookie: cookie, method: "POST")
            request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
            do {
                let (data, _) = try await sendChecked(request)
                guard let downloadURL = QuarkParsing.parseDownloadURL(data) else {
                    lastError = .http("未取到下载地址")
                    continue
                }
                let headers = [
                    "User-Agent": TingShuHTTP.userAgent,
                    "Referer": TingShuHTTP.quarkReferer,
                    "Cookie": cookie
                ]
                try await probeIfNeeded(cookieTag: cookieTag, urlString: downloadURL, headers: headers)
                let resolved = QuarkResolved(url: downloadURL, headers: headers)
                storeResolvedCache(fid: fid, resolved: resolved, cookieTag: cookieTag)
                return resolved
            } catch let error as QuarkError {
                if error == .invalidCookie { throw error }
                lastError = error
            } catch {
                lastError = .network(error.localizedDescription)
            }
        }
        throw lastError
    }

    private func storeResolvedCache(fid: String, resolved: QuarkResolved, cookieTag: String) {
        cacheLock.lock()
        resolveCache[fid] = ResolveCacheEntry(resolved: resolved, at: Date(), cookieTag: cookieTag)
        if resolveCache.count > Self.resolveCacheLimit {
            let sorted = resolveCache.sorted { $0.value.at < $1.value.at }
            for (key, _) in sorted.prefix(resolveCache.count - Self.resolveCacheLimit) {
                resolveCache.removeValue(forKey: key)
            }
        }
        cacheLock.unlock()
    }

    private func recordProbe(_ cookieTag: String) {
        probeLock.lock()
        lastProbeAt[cookieTag] = Date()
        if lastProbeAt.count > Self.probeHistoryLimit {
            let sorted = lastProbeAt.sorted { $0.value < $1.value }
            for (key, _) in sorted.prefix(lastProbeAt.count - Self.probeHistoryLimit) {
                lastProbeAt.removeValue(forKey: key)
            }
        }
        probeLock.unlock()
    }

    /// 401/403 时清掉节流时间戳：下次立即重探，避免 5 分钟内跳过探活继续用失效身份。
    private func clearProbe(_ cookieTag: String) {
        probeLock.lock()
        lastProbeAt.removeValue(forKey: cookieTag)
        probeLock.unlock()
    }

    /// 直链探活：`Range: bytes=0-1`，按 Cookie 指纹 5 分钟节流一次（直链每次签名不同，不能按 URL 节流）。
    /// 仅 200/206 写时间戳；401/403 → Cookie 失效并清零；网络抖动不写时间戳也不阻断播放。
    private func probeIfNeeded(cookieTag: String, urlString: String, headers: [String: String]) async throws {
        probeLock.lock()
        let last = lastProbeAt[cookieTag]
        probeLock.unlock()
        if let last, Date().timeIntervalSince(last) < Self.probeInterval {
            return
        }
        guard let url = URL(string: urlString) else { throw QuarkError.network("下载地址无效") }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 4
        request.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return }
            if http.statusCode == 401 || http.statusCode == 403 {
                clearProbe(cookieTag)
                throw QuarkError.invalidCookie
            }
            if http.statusCode == 200 || http.statusCode == 206 {
                recordProbe(cookieTag)
            }
        } catch let error as QuarkError {
            throw error
        } catch {
            // 探活网络抖动不阻断播放，不写时间戳（下次仍可再探）
        }
    }

    // MARK: - 测活（添来源前先测）

    func check(cookie: String) async throws -> String {
        let root = try await list(fid: "0", cookie: cookie, page: 1, size: 50)
        var file = root.items.first(where: { !$0.dir })
        if file == nil {
            // Api.java:111-135：根目录只有「来自：分享」等目录时，进首个普通目录找测活文件
            if let dir = root.items.first(where: { $0.dir && !$0.name.contains("来自：分享") }) {
                let sub = try await list(fid: dir.id, cookie: cookie, page: 1, size: 50)
                file = sub.items.first(where: { !$0.dir })
            }
        }
        guard let file else {
            return "已连接夸克网盘（根目录暂无可测试文件）"
        }
        _ = try await resolve(fid: file.id, cookie: cookie)
        return "已能正常下载：\(file.name)"
    }
}