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
    /// 阶段 A：直链探活专用会话（无 Cookie 托管 + 302 保头），不复用 API 的 JSON 会话。
    private let probeSession: URLSession
    private let log: DiagnosticLog?
    private let probeLock = NSLock()
    private var lastProbeAt: [String: Date] = [:]
    private let cacheLock = NSLock()
    private var resolveCache: [String: ResolveCacheEntry] = [:]

    init(session: URLSession = .shared, log: DiagnosticLog? = nil) {
        self.session = session
        self.log = log
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        self.probeSession = URLSession(configuration: config, delegate: HTTPRedirectDelegate.shared, delegateQueue: nil)
    }

    // MARK: - 请求构造

    private func makeURL(host: String, path: String, query: [(String, String)]) -> URL? {
        var comp = URLComponents(string: host + path)
        comp?.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        return comp?.url
    }

    private func baseRequest(url: URL, cookie: String, method: String, userAgent: String = TingShuHTTP.userAgent) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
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

    /// `/file/sort` 查询参数（纯逻辑，可单测）。`retry` 用于默认参数返回空列表时的补拉：
    /// 带 `_fetch_sub_dirs=1` + `fetch_all_file=1` 再取一次，排序始终 `file_type:asc,file_name:asc`。
    static func listQuery(fid: String, page: Int, size: Int, retry: Bool = false) -> [(String, String)] {
        var query: [(String, String)] = [
            ("pr", "ucpro"),
            ("fr", "pc"),
            ("uc_param_str", ""),
            ("pdir_fid", fid.isEmpty ? "0" : fid),
            ("_page", "\(page)"),
            ("_size", "\(size)"),
            ("_fetch_total", "1"),
            ("_fetch_sub_dirs", retry ? "1" : "0"),
            ("_sort", "file_type:asc,file_name:asc")
        ]
        if retry { query.append(("fetch_all_file", "1")) }
        return query
    }

    /// `/file/download` 专用 UA：仅该接口用 PC 客户端身份，列表/探活列表/封面继续用移动 UA。
    static let downloadUserAgent = TingShuHTTP.quarkDownloadUserAgent

    /// `/file/download` 返回的直链请求头（探活与代理 Range 都复用这份），UA 必须与取链 UA 一致。
    static func downloadHeaders(cookie: String) -> [String: String] {
        [
            "User-Agent": downloadUserAgent,
            "Referer": TingShuHTTP.quarkReferer,
            "Cookie": cookie
        ]
    }

    /// 空列表补拉结果合并（纯逻辑）：首次非空直接用；首次为空用补拉结果（补拉 total 无效时沿用首次）；都为空保留首次 total。
    static func mergeEmptyRetry(
        initial: (items: [MediaItem], total: Int),
        retry: (items: [MediaItem], total: Int)
    ) -> (items: [MediaItem], total: Int) {
        if !initial.items.isEmpty { return initial }
        if !retry.items.isEmpty {
            return (retry.items, retry.total > 0 ? retry.total : initial.total)
        }
        return (initial.items, initial.total > 0 ? initial.total : retry.total)
    }

    func list(fid: String, cookie: String, page: Int = 1, size: Int = 200) async throws -> (items: [MediaItem], total: Int) {
        let safePage = max(1, page)
        let safeSize = max(1, min(200, size))
        var parsed = try await listOnce(fid: fid, cookie: cookie, page: safePage, size: safeSize, retry: false)
        let wasEmpty = parsed.items.isEmpty
        if wasEmpty {
            log?.append("quark.list retry_empty fid=\(fid) page=\(safePage) total=\(parsed.total)")
            do {
                let retried = try await listOnce(fid: fid, cookie: cookie, page: safePage, size: safeSize, retry: true)
                parsed = Self.mergeEmptyRetry(initial: parsed, retry: retried)
            } catch let error as QuarkError where error == .invalidCookie {
                throw error
            } catch {
                // 补拉失败不覆盖首次成功结果，保留空列表继续走上层提示
            }
        }
        let sorted = MediaSorter.browseSort(parsed.items)
        log?.append("quark.list fid=\(fid) page=\(safePage) items=\(sorted.count) dirs=\(sorted.filter { $0.dir }.count) total=\(parsed.total) retry=\(wasEmpty ? 1 : 0)")
        return (sorted, parsed.total)
    }

    /// 单次 `/file/sort` 请求（4 host 轮询）；空列表补拉由 `list` 负责。
    private func listOnce(fid: String, cookie: String, page: Int, size: Int, retry: Bool) async throws -> (items: [MediaItem], total: Int) {
        let query = Self.listQuery(fid: fid, page: page, size: size, retry: retry)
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
    /// 阶段 E：第一页拿到 `total > 200` 后 4 路并发拉取其余页并按页序合并；`total <= 0` 保留原串行翻页。
    /// 返回前统一按文件名自然顺序（目录在前）排序，避免服务端「综合排序」透传到展示。
    func listAll(fid: String, cookie: String) async throws -> [MediaItem] {
        let pageSize = 200
        let first = try await list(fid: fid, cookie: cookie, page: 1, size: pageSize)
        let raw: [MediaItem]
        switch QuarkPagePlanner.plan(total: first.total, pageSize: pageSize, firstCount: first.items.count) {
        case .none:
            raw = first.items
        case .concurrent(let pages):
            if let totalPages = pages.last {
                let results = try await listPagesConcurrently(fid: fid, cookie: cookie, pages: pages, size: pageSize)
                raw = QuarkPagePlanner.merge(pageSize: pageSize, first: first.items, pages: results, totalPages: totalPages)
            } else {
                raw = first.items
            }
        case .serial:
            var all = first.items
            for page in 2...QuarkPagePlanner.maxPages {
                let result = try await list(fid: fid, cookie: cookie, page: page, size: pageSize)
                if result.items.isEmpty { break }
                all.append(contentsOf: result.items)
                if result.items.count < pageSize { break }
            }
            raw = all
        }
        return MediaSorter.browseSort(raw)
    }

    /// 并发拉取指定页（最多 4 路）；结果按页码返回，由 `QuarkPagePlanner.merge` 还原页序。
    private func listPagesConcurrently(fid: String, cookie: String, pages: [Int], size: Int) async throws -> [Int: [MediaItem]] {
        try await withThrowingTaskGroup(of: (Int, [MediaItem]).self) { group in
            var results: [Int: [MediaItem]] = [:]
            var next = 0
            var inFlight = 0
            let limit = QuarkPagePlanner.defaultConcurrency
            while next < pages.count && inFlight < limit {
                let page = pages[next]
                next += 1
                inFlight += 1
                group.addTask { [self] in
                    let result = try await self.list(fid: fid, cookie: cookie, page: page, size: size)
                    return (page, result.items)
                }
            }
            while let (page, items) = try await group.next() {
                results[page] = items
                if next < pages.count {
                    let page = pages[next]
                    next += 1
                    group.addTask { [self] in
                        let result = try await self.list(fid: fid, cookie: cookie, page: page, size: size)
                        return (page, result.items)
                    }
                }
            }
            return results
        }
    }

    // MARK: - 解析直链

    /// 清除某个 fid 的解析缓存（401/403 重解析前调用，避免命中旧失效直链）。
    func invalidate(fid: String) {
        cacheLock.lock()
        resolveCache.removeValue(forKey: fid)
        cacheLock.unlock()
    }

    private func lookupResolvedCache(fid: String, cookieTag: String) -> QuarkResolved? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let cached = resolveCache[fid], cached.cookieTag == cookieTag,
           Date().timeIntervalSince(cached.at) < Self.resolveCacheTTL {
            return cached.resolved
        }
        return nil
    }

    func resolve(fid: String, cookie: String) async throws -> QuarkResolved {
        let outcome = try await resolveWithProbe(fid: fid, cookie: cookie, lenientProbe: false)
        return outcome.resolved
    }

    /// `lenientProbe` 仅测活（`check`）使用：下载探活非 ok 不抛错，只回一条备注。
    private func resolveWithProbe(fid: String, cookie: String, lenientProbe: Bool) async throws -> (resolved: QuarkResolved, probeNote: String?) {
        let cookieTag = String(MD5.hex(cookie).prefix(8))
        if let cached = lookupResolvedCache(fid: fid, cookieTag: cookieTag) {
            return (cached, nil)
        }

        let body: [String: Any] = ["fids": [fid]]
        var lastError: QuarkError = .network("无法连接")
        for host in Self.hosts {
            guard let url = makeURL(host: host, path: "/file/download", query: [("pr", "ucpro"), ("fr", "pc")]) else { continue }
            var request = baseRequest(url: url, cookie: cookie, method: "POST", userAgent: Self.downloadUserAgent)
            request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
            do {
                let (data, http) = try await sendChecked(request)
                guard let downloadURL = QuarkParsing.parseDownloadURL(data) else {
                    lastError = .http("未取到下载地址")
                    continue
                }
                let effectiveCookie = Self.mergedCookie(base: cookie, response: http)
                let headers = Self.downloadHeaders(cookie: effectiveCookie)
                let note = try await probeIfNeeded(cookieTag: cookieTag, urlString: downloadURL, headers: headers, lenient: lenientProbe)
                let resolved = QuarkResolved(url: downloadURL, headers: headers)
                storeResolvedCache(fid: fid, resolved: resolved, cookieTag: cookieTag)
                return (resolved, note)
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

    private func shouldProbe(_ cookieTag: String) -> Bool {
        probeLock.lock()
        defer { probeLock.unlock() }
        if let last = lastProbeAt[cookieTag], Date().timeIntervalSince(last) < Self.probeInterval {
            return false
        }
        return true
    }

    /// 探活判定（纯逻辑，可单测）：401/403 → Cookie 失效；200/206 但非音频（如 200+JSON 失效体）→ notAudio。
    enum ProbeVerdict: Equatable {
        case ok
        case invalidCookie
        case notAudio
        case failed(Int)
    }

    /// `/file/download` 会刷新 `__puus` 等 Cookie：合并 Set-Cookie 后再发给 CDN 直链，避免 412/403。
    static func mergedCookie(base: String, response: HTTPURLResponse) -> String {
        var headers: [String] = []
        for (key, value) in response.allHeaderFields {
            if let k = key as? String, k.lowercased() == "set-cookie", let s = value as? String {
                headers.append(s)
            }
        }
        if headers.isEmpty, let combined = response.value(forHTTPHeaderField: "Set-Cookie"), !combined.isEmpty {
            headers.append(combined)
        }
        guard !headers.isEmpty else { return base }
        return QuarkParsing.mergeSetCookie(baseCookie: base, setCookieHeaders: headers)
    }

    static func probeVerdict(status: Int, contentType: String?, head: Data) -> ProbeVerdict {
        // CDN 403 不证明 Cookie 失效（Cookie 有效性只由 API 的 401/403/require_login 判定）
        if status == 401 { return .invalidCookie }
        // 阶段 C：CDN 412（预条件失败，常见于 Cookie/直链不同步）按告警失败返回，由缓存/代理层重解析。
        if status == 412 { return .failed(412) }
        guard status == 200 || status == 206 else { return .failed(status) }
        guard AudioResponsePolicy.isAcceptableContentType(contentType) else { return .notAudio }
        // 阶段 A：<4 字节无法判定容器（CDN 截断的探针响应），放行交给播放期缓存泵校验，
        // 避免把正常音频误判成非音频。
        if head.count >= 4 && !AudioMagic.isLikelyAudio(head) { return .notAudio }
        return .ok
    }

    /// 测活（`check`）里的下载探活备注：非 ok 只作提示，不阻断保存。
    static func probeNote(for verdict: ProbeVerdict, status: Int) -> String? {
        switch verdict {
        case .ok: return nil
        case .invalidCookie, .failed: return "下载探活 status=\(status)"
        case .notAudio: return "直链返回非音频内容"
        }
    }

    /// 直链探活：`Range: bytes=0-63`（≥4 字节才够魔数判定），按 Cookie 指纹 5 分钟节流一次（直链每次签名不同，不按 URL 节流）。
    /// 仅 200/206 且载荷是音频写时间戳；401/403 → Cookie 失效并清零；网络抖动不写时间戳也不阻断播放。
    /// 阶段 A：最多读 64 字节（防上游忽略 Range 回 200 整文件读入内存）+ 拒收 200+JSON 失效体。
    private func probeIfNeeded(cookieTag: String, urlString: String, headers: [String: String], lenient: Bool = false) async throws -> String? {
        if !shouldProbe(cookieTag) { return nil }
        guard let url = URL(string: urlString) else {
            if lenient { return "下载地址无效" }
            throw QuarkError.network("下载地址无效")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 4
        request.setValue("bytes=0-63", forHTTPHeaderField: "Range")
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        do {
            var status = 0
            var ctype: String?
            var head = Data()
#if canImport(Darwin)
            let (bytes, response) = try await probeSession.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            status = http.statusCode
            ctype = http.value(forHTTPHeaderField: "Content-Type")
            if status == 200 || status == 206 {
                for try await byte in bytes {
                    head.append(byte)
                    if head.count >= 64 { break }
                }
            }
            bytes.task.cancel()
#else
            // Linux（单测/编译环境）无 URLSession.bytes(for:)
            let (data, response) = try await probeSession.data(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            status = http.statusCode
            ctype = http.value(forHTTPHeaderField: "Content-Type")
            head = Data(data.prefix(64))
#endif
            let verdict = Self.probeVerdict(status: status, contentType: ctype, head: head)
            switch verdict {
            case .ok:
                recordProbe(cookieTag)
                return nil
            case .invalidCookie:
                clearProbe(cookieTag)
                if lenient { return Self.probeNote(for: verdict, status: status) }
                throw QuarkError.invalidCookie
            case .notAudio:
                clearProbe(cookieTag)
                if lenient { return Self.probeNote(for: verdict, status: status) }
                throw QuarkError.http("直链返回非音频内容")
            case .failed(let failedStatus):
                if failedStatus == 412 {
                    clearProbe(cookieTag)
                    log?.append("quark.probe warn status=412 precondition_failed → 下次重新探活")
                } else {
                    log?.append("quark.probe warn status=\(failedStatus)")
                }
                if lenient { return Self.probeNote(for: verdict, status: status) }
                return nil
            }
        } catch let error as QuarkError {
            if lenient { return error.localizedDescription }
            throw error
        } catch {
            // 探活网络抖动不阻断播放，不写时间戳（下次仍可再探）
            if lenient { return "下载探活网络错误" }
            return nil
        }
    }

    // MARK: - 测活（添来源前先测）

    // MARK: - 分页规划（纯逻辑，可 Linux 单测）

    enum QuarkPagePlanner {
        enum Plan: Equatable {
            case none
            case concurrent(pages: [Int])
            case serial
        }

        static let maxPages = 100
        static let defaultConcurrency = 4

        /// 第一页返回后决定后续页策略：
        /// - `total > pageSize`：并发拉取 `2...totalPages`（按页序合并）；
        /// - `total <= 0`：总数未知，第一页满页才保留原串行翻页；
        /// - `0 < total <= pageSize`：已拿全，不再翻页。
        static func plan(total: Int, pageSize: Int = 200, firstCount: Int) -> Plan {
            let size = max(1, pageSize)
            if total > size {
                let totalPages = min(maxPages, (total + size - 1) / size)
                if totalPages > 1 {
                    return .concurrent(pages: Array(2...totalPages))
                }
                return .none
            }
            if total <= 0 {
                return firstCount >= size ? .serial : .none
            }
            return .none
        }

        /// 按页序合并第一页与并发结果（缺页由调用方兜底）。
        static func merge(pageSize: Int = 200, first: [MediaItem], pages: [Int: [MediaItem]], totalPages: Int) -> [MediaItem] {
            var out = first
            guard totalPages >= 2 else { return out }
            for page in 2...totalPages {
                if let items = pages[page] {
                    out.append(contentsOf: items)
                }
            }
            return out
        }
    }

    /// 音频扩展名（`ext` 为空时回退文件名后缀），与 `AudioExt.all` 同一口径。
    private static func probeExt(_ item: MediaItem) -> String {
        let raw = item.ext.isEmpty ? (item.name as NSString).pathExtension : item.ext
        return raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// 探活候选（纯逻辑，可单测）：目录内非目录、size > 0 的音频文件，按体积升序取前 `limit` 个。
    /// 实测 `download file size limit` 只卡大文件，所以从最小的试起，避免一次被拒就误判 Cookie 失效。
    static func probeCandidates(from items: [MediaItem], limit: Int = 3) -> [MediaItem] {
        let maxCount = max(0, limit)
        guard maxCount > 0 else { return [] }
        let audio = items.filter { !$0.dir && $0.size > 0 && AudioExt.isAudio(probeExt($0)) }
        let sorted = audio.sorted { lhs, rhs in
            if lhs.size != rhs.size { return lhs.size < rhs.size }
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.id < rhs.id
        }
        return Array(sorted.prefix(maxCount))
    }

    func check(cookie: String) async throws -> String {
        let names = Source.cookieKeyNames(cookie)
        let preview = names.prefix(8).joined(separator: ",") + (names.count > 8 ? ",…" : "")
        log?.append("cookie.parse keys=\(names.count) names=\(preview)")
        do {
            let root = try await list(fid: "0", cookie: cookie, page: 1, size: 50)
            var files = root.items.filter { !$0.dir }
            if files.isEmpty {
                // Api.java:111-135：根目录只有「来自：分享」等目录时，进首个普通目录找测活文件
                if let dir = root.items.first(where: { $0.dir && !$0.name.contains("来自：分享") }) {
                    let sub = try await list(fid: dir.id, cookie: cookie, page: 1, size: 50)
                    files = sub.items.filter { !$0.dir }
                }
            }
            // 列表成功即 Cookie 有效；下载探活只作备注，不阻断保存。
            // 挑最小的音频（最多试 3 个）逐一试：`/file/download` 对大文件会回 `download file size limit`。
            let candidates = Self.probeCandidates(from: files, limit: 3)
            log?.append("quark.check probe_candidates count=\(candidates.count) names=\(candidates.map { $0.name }.joined(separator: ","))")
            guard !candidates.isEmpty else {
                if files.isEmpty {
                    return "已连接夸克网盘（根目录暂无可测试文件）"
                }
                return "已连接夸克（Cookie 有效，\(names.count) 个字段；目录内没有可探活的音频文件）"
            }
            var lastReason: String?
            for (index, file) in candidates.enumerated() {
                do {
                    let outcome = try await resolveWithProbe(fid: file.id, cookie: cookie, lenientProbe: true)
                    if let note = outcome.probeNote, !note.isEmpty {
                        log?.append("quark.check probe_soft_note=\(note) file=\(file.name) keys=\(names.count)")
                        lastReason = note
                        continue
                    }
                    if index > 0 {
                        log?.append("quark.check probe_ok_on_candidate=\(index + 1) file=\(file.name)")
                    }
                    return "已能正常下载：\(file.name)"
                } catch let error as QuarkError where error == .invalidCookie {
                    throw error
                } catch {
                    let reason = (error as? QuarkError ?? .network(error.localizedDescription)).errorDescription ?? error.localizedDescription
                    log?.append("quark.check resolve_soft_fail=\(reason) keys=\(names.count) file=\(file.name)")
                    lastReason = reason
                    continue
                }
            }
            let reason = lastReason ?? "下载探活未通过"
            let message = "已连接夸克（Cookie 有效，\(names.count) 个字段；直链探活未通过：\(reason)）"
            log?.append("quark.check lenient_final=\(message)")
            return message
        } catch {
            throw QuarkError.http(error.localizedDescription + Source.cookieFieldHint(names))
        }
    }
}
