import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Network

struct ProxyEntry: Equatable {
    var token: String
    var url: String
    var headers: [String: String]
    var title: String
    var sub: String
    var ref: ResolveRef
    var ext: String
}

struct ProxyRegistration: Equatable {
    var url: String
    var token: String
}

enum ProxyError: LocalizedError {
    case startFailed

    var errorDescription: String? {
        switch self {
        case .startFailed: return "本地代理启动失败"
        }
    }
}

/// 本地 HTTP 代理（替代 Android `ProxyServer`）：
/// 绑 `127.0.0.1:<随机端口>`，`/s/<token>` 注入 Cookie/Referer/Authorization 并透传 Range/206，
/// 上游 401/403/404 时重新 resolve 直链重试一次；数据从 `AudioCacheSession` 的磁盘缓存流式读出。
///
/// 阶段 A 加固：
/// - 响应发完用 `finalMessage` 发 TCP FIN 优雅收尾（直接 `cancel()` 会发 RST，AVPlayer 易判资源失败）；
/// - `streamFallback` 透传客户端 Range 并原样回 206/Content-Range，401/403/404 先 reresolve 一次；
/// - `directFetch` 校验 206 `Content-Range` 起点与 Content-Type；
/// - 注入脱敏诊断日志（注册 host/ext、请求 method/range、上游 status/ctype/len/cr、分流路径）。
final class LocalCacheProxy {

    private let cache: AudioCacheManager
    private let quark: QuarkClient
    private let log: DiagnosticLog?
    private let listenerQueue = DispatchQueue(label: "ts.proxy.listener")
    private let workerQueue = DispatchQueue(label: "ts.proxy.worker")
    private let lock = NSLock()
    private let netSession: URLSession

    private var listener: NWListener?
    private(set) var port: UInt16 = 0
    private var entries: [String: ProxyEntry] = [:]
    private var order: [String] = []
    private var sessions: [String: AudioCacheSession] = [:]
    private let maxEntries = 500

    init(cache: AudioCacheManager, quark: QuarkClient, log: DiagnosticLog? = nil) {
        self.cache = cache
        self.quark = quark
        self.log = log
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        // 与 AudioCacheSession 一致的专用无 Cookie 会话：防 iOS 自动改写手填 Cookie 头
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        self.netSession = URLSession(configuration: config, delegate: HTTPRedirectDelegate.shared, delegateQueue: nil)
    }

    // MARK: - 生命周期

    func start() throws {
        lock.lock()
        if listener != nil {
            lock.unlock()
            return
        }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        // 只设 requiredLocalEndpoint（127.0.0.1:any），不能再传 on: .any，否则部分 iOS 版本抛 EINVAL
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let created: NWListener
        do {
            created = try NWListener(using: params)
        } catch {
            lock.unlock()
            throw ProxyError.startFailed
        }
        let ready = DispatchSemaphore(value: 0)
        created.stateUpdateHandler = { [weak self, weak created] state in
            guard let self, let created else {
                ready.signal()
                return
            }
            switch state {
            case .ready:
                if let raw = created.port?.rawValue {
                    self.lock.lock()
                    if self.listener === created {
                        self.port = raw
                    }
                    self.lock.unlock()
                }
                ready.signal()
            case .failed, .cancelled:
                // 后台端口被系统回收 / 监听失效：清掉死监听与端口，下一次 register() 的 start() 会自动重建
                self.lock.lock()
                if self.listener === created {
                    self.listener = nil
                    self.port = 0
                }
                self.lock.unlock()
                ready.signal()
            default:
                break
            }
        }
        created.newConnectionHandler = { [weak self] connection in
            guard let self else {
                connection.cancel()
                return
            }
            Task { await self.accept(connection) }
        }
        created.start(queue: listenerQueue)
        listener = created
        lock.unlock()

        _ = ready.wait(timeout: .now() + 3)
        lock.lock()
        let started = port != 0
        lock.unlock()
        if !started { throw ProxyError.startFailed }
    }

    func stop() {
        lock.lock()
        listener?.cancel()
        listener = nil
        port = 0
        entries.removeAll()
        order.removeAll()
        let oldSessions = Array(sessions.values)
        sessions.removeAll()
        lock.unlock()
        // 取消在途 URLSession，避免 URLSession 强引用 delegate 导致后台泄漏
        for session in oldSessions { session.reset() }
    }

    // MARK: - 注册

    func register(url: String, headers: [String: String], title: String, sub: String, ext: String, ref: ResolveRef) throws -> ProxyRegistration {
        try start()
        let token = Self.makeToken(url: url, title: title, sub: sub)
        let entry = ProxyEntry(token: token, url: url, headers: headers, title: title, sub: sub, ref: ref, ext: ext)
        lock.lock()
        // 同锁内确认端口非 0：background 端口回收后返回 `127.0.0.1:0` 会让 VLC/AVPlayer 永久失败
        let currentPort = port
        guard currentPort != 0 else {
            lock.unlock()
            log?.append("proxy.register failed reason=port_zero host=\(DiagnosticFormat.host(url)) ext=\(ext)")
            throw ProxyError.startFailed
        }
        entries[token] = entry
        order.append(token)
        while order.count > maxEntries {
            let oldest = order.removeFirst()
            entries.removeValue(forKey: oldest)
        }
        lock.unlock()
        log?.append("proxy.register host=\(DiagnosticFormat.host(url)) ext=\(ext) port=\(currentPort) token=\(token.prefix(6))")
        // 带扩展名：AVURLAsset 对无扩展名 URL 的 m4b/flac/aac 容易拒播
        let extSuffix = ext.isEmpty ? "" : ".\(ext.lowercased())"
        return ProxyRegistration(url: "http://127.0.0.1:\(currentPort)/s/\(token)\(extSuffix)", token: token)
    }

    static func makeToken(url: String, title: String, sub: String) -> String {
        let now = String(Int(Date().timeIntervalSince1970 * 1000), radix: 16)
        let hash = String(MD5.hex("\(title)|\(sub)").prefix(8))
        return now + hash
    }

    func entry(forToken token: String) -> ProxyEntry? {
        lock.lock()
        defer { lock.unlock() }
        return entries[token]
    }

    /// 清掉某集的缓存会话（重试阶梯「强制代理重拉」前调用），下一次请求会新建会话并从断点续传。
    func resetSession(title: String, sub: String) {
        let key = AudioCacheManager.cacheKey(title: title, sub: sub)
        lock.lock()
        let old = sessions.removeValue(forKey: key)
        lock.unlock()
        old?.reset()
    }

    private func sessionFor(entry: ProxyEntry) -> AudioCacheSession {
        let key = AudioCacheManager.cacheKey(title: entry.title, sub: entry.sub)
        lock.lock()
        defer { lock.unlock() }
        if let existing = sessions[key] { return existing }
        let session = AudioCacheSession(key: key, cache: cache, quark: quark, log: log)
        sessions[key] = session
        return session
    }

    // MARK: - 预取 / 整章缓存

    /// `prefetch`：`Range: bytes=0-65535` 暖连接（对应 Bridge.prefetch）。
    func prefetch(url: String, headers: [String: String]) async {
        guard let u = URL(string: url) else { return }
        var request = URLRequest(url: u)
        request.timeoutInterval = 10
        request.setValue("bytes=0-65535", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        for (k, v) in headers where k.lowercased() != "range" {
            request.setValue(v, forHTTPHeaderField: k)
        }
        _ = try? await netSession.data(for: request)
    }

    /// `warm`：整章预下载到磁盘缓存（上限 180s，对应 Bridge.warm）。
    func warm(title: String, sub: String, url: String, headers: [String: String], ext: String, ref: ResolveRef) async {
        let entry = ProxyEntry(token: "", url: url, headers: headers, title: title, sub: sub, ref: ref, ext: ext)
        let session = sessionFor(entry: entry)
        session.start(url: url, headers: headers, ref: ref)
        let deadline = Date().addingTimeInterval(180)
        while Date() < deadline {
            let snap = session.snapshot()
            if snap.finished { break }
            if snap.totalSize >= 0 && snap.cacheEnd >= snap.totalSize { break }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
    }

    /// 阶段 E：整章缓存并等待完成（FLV 解包前用；复用 AudioCacheSession 的 Cookie/412 重解析/断点续传）。
    /// 返回是否拿到完整缓存；超时/校验失败返回 false，由调用方回落 VLC 播代理 URL。
    func warmAndWait(
        title: String,
        sub: String,
        url: String,
        headers: [String: String],
        ext: String,
        ref: ResolveRef,
        timeout: TimeInterval = 45
    ) async -> Bool {
        let entry = ProxyEntry(token: "", url: url, headers: headers, title: title, sub: sub, ref: ref, ext: ext)
        let session = sessionFor(entry: entry)
        session.start(url: url, headers: headers, ref: ref)
        let deadline = Date().addingTimeInterval(max(1, timeout))
        while Date() < deadline {
            if Task.isCancelled { return false }
            let snap = session.snapshot()
            if snap.invalidPayload { return false }
            if let failure = snap.failure, !failure.isEmpty { return false }
            if snap.finished && snap.failure == nil { return true }
            if snap.totalSize > 0 && snap.cacheEnd >= snap.totalSize { return true }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        return false
    }

    // MARK: - 连接处理

    private func accept(_ connection: NWConnection) async {
        connection.start(queue: workerQueue)
        do {
            if let head = try await readRequestHead(connection) {
                if let request = Self.parseRequest(head) {
                    try await handle(request: request, connection: connection)
                } else {
                    let firstLine = head.components(separatedBy: "\r\n").first ?? ""
                    log?.append("proxy.reject reason=bad_request line=\(firstLine.prefix(120))")
                    try? await respondText(connection, status: "400 Bad Request", body: "bad request")
                }
            } else {
                log?.append("proxy.reject reason=empty_request")
            }
        } catch {
            // 阶段 A：异常断连直接 cancel，不再对已断连接等 FIN 回调
            log?.append("proxy.reject reason=connection_error \(error.localizedDescription)")
            connection.cancel()
            return
        }
        await closeGracefully(connection)
    }

    /// 阶段 A：发完响应后发送 TCP FIN 优雅收尾；直接 `cancel()` 会向对端发 RST，
    /// CoreMedia/AVPlayer 在 2 字节探针响应上收到 RST 极易直接判「资源不可用」。
    /// 阶段 C：FIN 后短暂等待对端 EOF（约 200ms）再 cancel，避免 127.0.0.1 回环探针撞 RST。
    private func closeGracefully(_ connection: NWConnection) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                continuation.resume()
            })
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let once = CloseOnce()
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { _, _, isComplete, error in
                if isComplete || error != nil { once.finish(continuation) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(200)) {
                once.finish(continuation)
            }
        }
        connection.cancel()
    }

    /// 保证 `closeGracefully` 的第二次 continuation 只 resume 一次（EOF / error / 200ms 超时竞态）。
    private final class CloseOnce {
        private let lock = NSLock()
        private var done = false

        func finish(_ continuation: CheckedContinuation<Void, Never>) {
            lock.lock()
            if done {
                lock.unlock()
                return
            }
            done = true
            lock.unlock()
            continuation.resume()
        }
    }

    private func readRequestHead(_ connection: NWConnection) async throws -> String? {
        var buffer = Data()
        while buffer.count < 65536 {
            let chunk = try await receiveChunk(connection)
            if let chunk {
                if chunk.isEmpty { continue }
                buffer.append(chunk)
            } else {
                break
            }
            if let range = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = buffer.subdata(in: 0..<range.lowerBound)
                return String(data: head, encoding: .utf8)
            }
        }
        if buffer.isEmpty { return nil }
        return String(data: buffer, encoding: .utf8)
    }

    private func receiveChunk(_ connection: NWConnection) async throws -> Data? {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data?, Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if isComplete {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
    }

    private func sendAll(_ connection: NWConnection, _ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }

    // MARK: - 请求解析 / 响应头（纯逻辑在 ProxyWire，可 Linux 单测）

    typealias ParsedRequest = ProxyWire.ParsedRequest

    static func parseRequest(_ head: String) -> ParsedRequest? {
        ProxyWire.parseRequest(head)
    }

    /// 透传给上游的 Range：客户端带什么就转发什么（含 `bytes=0-1`、`bytes=-500`）。
    static func passthroughRange(_ request: ParsedRequest) -> String? {
        ProxyWire.passthroughRange(request)
    }

    static func headerText(status: String, headers: [(String, String)]) -> String {
        ProxyWire.headerText(status: status, headers: headers)
    }

    static func contentType(for ext: String) -> String {
        ProxyWire.contentType(for: ext)
    }

    /// 上游 Content-Type 可接受就原样用（不再强行按扩展名），空值才回退本地映射。
    static func preferredContentType(upstream: String?, ext: String) -> String {
        ProxyWire.preferredContentType(upstream: upstream, ext: ext)
    }

    private func respondText(_ connection: NWConnection, status: String, body: String) async throws {
        let data = Data(body.utf8)
        let header = Self.headerText(status: status, headers: [
            ("Content-Type", "text/plain; charset=utf-8"),
            ("Content-Length", "\(data.count)")
        ])
        try await sendAll(connection, Data(header.utf8))
        if !data.isEmpty {
            try await sendAll(connection, data)
        }
    }

    private func handle(request: ParsedRequest, connection: NWConnection) async throws {
        guard request.path.hasPrefix("/s/") else {
            log?.append("proxy.reject reason=bad_path \(request.method) path=\(request.path.prefix(100))")
            try await respondText(connection, status: "404 Not Found", body: "代理条目不存在")
            return
        }
        let raw = String(request.path.dropFirst(3))
        let pathOnly = raw.split(separator: "?").first.map(String.init) ?? ""
        // /s/<token>.<ext> → 取 "." 之前的 token（token 为十六进制，不含 "."）
        let token = pathOnly.split(separator: ".").first.map(String.init) ?? ""
        guard !token.isEmpty, let entry = entry(forToken: token) else {
            log?.append("proxy.reject reason=entry_not_found token=\(token.prefix(6)) path=\(pathOnly.prefix(100))")
            try await respondText(connection, status: "404 Not Found", body: "代理条目不存在")
            return
        }
        log?.append("proxy.req \(request.method) range=\(Self.passthroughRange(request) ?? "-") token=\(token.prefix(6))")

        let session = sessionFor(entry: entry)
        session.start(url: entry.url, headers: entry.headers, ref: entry.ref)

        let total: Int64
        do {
            total = try await session.waitForTotal(timeout: 30)
        } catch CacheSessionError.invalidPayload(let why) {
            log?.append("proxy.path pump_reject reason=\(why)")
            try await respondText(connection, status: "502 Bad Gateway", body: "上游返回非音频内容")
            return
        } catch {
            log?.append("proxy.path stream_fallback reason=\(error.localizedDescription)")
            try await streamFallback(entry: entry, request: request, connection: connection)
            return
        }
        guard total > 0 else {
            log?.append("proxy.path pump_reject reason=no_total")
            try await respondText(connection, status: "502 Bad Gateway", body: "无法获取文件长度")
            return
        }
        log?.append("proxy.path pump total=\(total)")

        // 无 Range 头 → 200 全量；有 Range → 206；后缀 bytes=-N 换算为尾部区间；越界 → 416
        let resolution = HTTPRangeParser.resolveRange(
            start: request.rangeStart,
            end: request.rangeEnd,
            hasRange: request.headers["range"] != nil,
            total: total
        )
        let start: Int64
        let end: Int64
        let statusLine: String
        switch resolution {
        case .unsatisfiable:
            log?.append("proxy.reject reason=range_unsatisfiable total=\(total) range=\(Self.passthroughRange(request) ?? "-")")
            let header = Self.headerText(status: "416 Range Not Satisfiable", headers: [
                ("Content-Range", "bytes */\(total)"),
                ("Content-Length", "0")
            ])
            try await sendAll(connection, Data(header.utf8))
            return
        case .full:
            start = 0
            end = total - 1
            statusLine = "200 OK"
        case .partial(let s, let e):
            start = s
            end = e
            statusLine = "206 Partial Content"
        }

        let length = end - start + 1
        var headers: [(String, String)] = [
            ("Content-Type", Self.contentType(for: entry.ext)),
            ("Accept-Ranges", "bytes"),
            ("Content-Length", "\(length)")
        ]
        if statusLine == "206 Partial Content" {
            headers.append(("Content-Range", "bytes \(start)-\(end)/\(total)"))
        }
        try await sendAll(connection, Data(Self.headerText(status: statusLine, headers: headers).utf8))

        if request.method == "HEAD" { return }

        var cursor = start
        let chunkSize: Int64 = 64 * 1024
        while cursor <= end {
            let want = Int(min(chunkSize, end - cursor + 1))
            var served = false
            // A10：跨区随机读（如 M4B 尾部 moov）不等待顺序泵追赶到该偏移，直接带 Range 向上游秒回；
            // 顺序泵仍在后台继续缓存，下次顺序播放照常命中。
            let snapNow = session.snapshot()
            if ProxyWire.shouldDirectFetch(cursor: cursor, cacheEnd: snapNow.cacheEnd, finished: snapNow.finished) {
                log?.append("proxy.path direct_skip_wait offset=\(cursor) cacheEnd=\(snapNow.cacheEnd) finished=\(snapNow.finished)")
                if let direct = await directFetch(entry: entry, offset: cursor, length: want) {
                    try await sendAll(connection, direct)
                    cursor += Int64(direct.count)
                    continue
                }
                log?.append("proxy.path direct_fetch_failed offset=\(cursor)")
                break
            }
            do {
                let snap = try await session.waitForData(offset: cursor, timeout: 30)
                let available = snap.cacheEnd - cursor
                if available > 0 {
                    let count = Int(min(Int64(want), available))
                    let data = session.readCached(offset: cursor, maxLength: count)
                    if !data.isEmpty {
                        try await sendAll(connection, data)
                        cursor += Int64(data.count)
                        served = true
                    }
                }
            } catch {
                served = false
            }
            if served { continue }

            // 泵未覆盖（缓存失败/未到位置）：直接带 Range 向上游补这一段
            if let direct = await directFetch(entry: entry, offset: cursor, length: want) {
                try await sendAll(connection, direct)
                cursor += Int64(direct.count)
                continue
            }
            log?.append("proxy.path direct_fetch_failed offset=\(cursor)")
            break
        }
    }

    /// 未知总长 / 缓存泵失败时的退化路径：流式转发，透传客户端 Range 与上游 206/Content-Range。
    private func streamFallback(entry: ProxyEntry, request: ParsedRequest, connection: NWConnection) async throws {
        let clientRange = Self.passthroughRange(request)
        var urlString = entry.url
        var headers = entry.headers
        var didReresolve = false
        // 阶段 A：状态头一旦发出就不可再写第二段 HTTP 报头（否则会混进音频正文）
        var headersSent = false

        for attempt in 0..<2 {
            guard let url = URL(string: urlString) else {
                try await respondText(connection, status: "502 Bad Gateway", body: "无效地址")
                return
            }
            var urlRequest = URLRequest(url: url)
            urlRequest.timeoutInterval = 25
            for (k, v) in headers where k.lowercased() != "range" && k.lowercased() != "content-length" && k.lowercased() != "host" {
                urlRequest.setValue(v, forHTTPHeaderField: k)
            }
            urlRequest.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            if let clientRange { urlRequest.setValue(clientRange, forHTTPHeaderField: "Range") }
            do {
#if canImport(Darwin)
                let (bytes, response) = try await netSession.bytes(for: urlRequest)
                guard let http = response as? HTTPURLResponse else {
                    bytes.task.cancel()
                    try await respondText(connection, status: "502 Bad Gateway", body: "上游响应无效")
                    return
                }
                let status = http.statusCode
                if AudioResponsePolicy.shouldReresolve(status: status), attempt == 0, !didReresolve,
                   let resolved = await reresolve(entry: entry) {
                    didReresolve = true
                    bytes.task.cancel()
                    urlString = resolved.url
                    headers = resolved.headers
                    storeResolvedURL(token: entry.token, url: resolved.url, headers: resolved.headers)
                    log?.append("proxy.path fallback_reresolve status=\(status)")
                    continue
                }
                let ctype = http.value(forHTTPHeaderField: "Content-Type")
                guard status == 200 || status == 206, AudioResponsePolicy.isAcceptableContentType(ctype) else {
                    bytes.task.cancel()
                    log?.append("proxy.path fallback_reject upstream=\(status) ctype=\(ctype ?? "-")")
                    try await respondText(connection, status: "502 Bad Gateway", body: "上游返回 \(status)")
                    return
                }
                let expected = http.expectedContentLength
                var outHeaders: [(String, String)] = [
                    ("Content-Type", Self.preferredContentType(upstream: ctype, ext: entry.ext)),
                    ("Accept-Ranges", "bytes")
                ]
                if expected >= 0 { outHeaders.append(("Content-Length", "\(expected)")) }
                if status == 206, let cr = http.value(forHTTPHeaderField: "Content-Range") {
                    outHeaders.append(("Content-Range", cr))
                }
                let statusLine = status == 206 ? "206 Partial Content" : "200 OK"
                try await sendAll(connection, Data(Self.headerText(status: statusLine, headers: outHeaders).utf8))
                headersSent = true
                log?.append("proxy.path fallback upstream=\(status) range=\(clientRange ?? "-") ctype=\(ctype ?? "-")")
                if request.method == "HEAD" {
                    bytes.task.cancel()
                    return
                }
                var buffer = Data()
                buffer.reserveCapacity(64 * 1024)
                for try await byte in bytes {
                    buffer.append(byte)
                    if buffer.count >= 64 * 1024 {
                        try await sendAll(connection, buffer)
                        buffer.removeAll(keepingCapacity: true)
                    }
                }
                if !buffer.isEmpty {
                    try await sendAll(connection, buffer)
                }
#else
                // Linux（单测环境）无 URLSession.bytes(for:)，走一次性读取
                let (data, response) = try await netSession.data(for: urlRequest)
                guard let http = response as? HTTPURLResponse else {
                    try await respondText(connection, status: "502 Bad Gateway", body: "上游响应无效")
                    return
                }
                let status = http.statusCode
                if AudioResponsePolicy.shouldReresolve(status: status), attempt == 0, !didReresolve,
                   let resolved = await reresolve(entry: entry) {
                    didReresolve = true
                    urlString = resolved.url
                    headers = resolved.headers
                    storeResolvedURL(token: entry.token, url: resolved.url, headers: resolved.headers)
                    log?.append("proxy.path fallback_reresolve status=\(status)")
                    continue
                }
                let ctype = http.value(forHTTPHeaderField: "Content-Type")
                guard status == 200 || status == 206, AudioResponsePolicy.isAcceptableContentType(ctype) else {
                    log?.append("proxy.path fallback_reject upstream=\(status) ctype=\(ctype ?? "-")")
                    try await respondText(connection, status: "502 Bad Gateway", body: "上游返回 \(status)")
                    return
                }
                var outHeaders: [(String, String)] = [
                    ("Content-Type", Self.preferredContentType(upstream: ctype, ext: entry.ext)),
                    ("Accept-Ranges", "bytes")
                ]
                if data.count >= 0 { outHeaders.append(("Content-Length", "\(data.count)")) }
                if status == 206, let cr = http.value(forHTTPHeaderField: "Content-Range") {
                    outHeaders.append(("Content-Range", cr))
                }
                let statusLine = status == 206 ? "206 Partial Content" : "200 OK"
                try await sendAll(connection, Data(Self.headerText(status: statusLine, headers: outHeaders).utf8))
                headersSent = true
                log?.append("proxy.path fallback upstream=\(status) range=\(clientRange ?? "-") ctype=\(ctype ?? "-")")
                if request.method == "HEAD" { return }
                if !data.isEmpty { try await sendAll(connection, data) }
#endif
            } catch {
                log?.append("proxy.path fallback_error headersSent=\(headersSent) \(error.localizedDescription)")
                if !headersSent {
                    try? await respondText(connection, status: "502 Bad Gateway", body: "上游请求失败")
                }
                return
            }
            return
        }
        try await respondText(connection, status: "502 Bad Gateway", body: "上游拒绝访问")
    }

    /// 带 Range 直连上游；401/403/404 时重新 resolve 重试一次。
    private func directFetch(entry: ProxyEntry, offset: Int64, length: Int) async -> Data? {
        // 阶段 A：调用方持有的是 ProxyEntry 值拷贝，前一阵块 reresolve 已写回 entries，这里重读最新直链
        let latest = self.entry(forToken: entry.token) ?? entry
        var urlString = latest.url
        var headers = latest.headers
        let end = offset + Int64(max(0, length - 1))
        for attempt in 0..<2 {
            guard let url = URL(string: urlString) else { return nil }
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            request.setValue("bytes=\(offset)-\(end)", forHTTPHeaderField: "Range")
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            for (k, v) in headers where k.lowercased() != "range" {
                request.setValue(v, forHTTPHeaderField: k)
            }
            do {
                let (data, response) = try await netSession.data(for: request)
                guard let http = response as? HTTPURLResponse else { return nil }
                if http.statusCode == 206 || http.statusCode == 200 {
                    let ctype = http.value(forHTTPHeaderField: "Content-Type")
                    guard AudioResponsePolicy.isAcceptableContentType(ctype) else {
                        log?.append("proxy.direct_reject status=\(http.statusCode) ctype=\(ctype ?? "-")")
                        return nil
                    }
                    guard !data.isEmpty else { return nil }
                    if http.statusCode == 206 {
                        // 阶段 A：206 必须核对 Content-Range 起点，错位数据直接丢弃
                        let crHeader = http.value(forHTTPHeaderField: "Content-Range")
                        if AudioResponsePolicy.contentRangeStartMismatch(contentRange: crHeader, expectedStart: offset) {
                            log?.append("proxy.direct_bad_range expected=\(offset)")
                            return nil
                        }
                        return data
                    }
                    // 上游忽略 Range 回整文件：从 offset 裁掉前缀并截到本次请求长度
                    if offset == 0, !AudioMagic.isLikelyAudio(Data(data.prefix(64))) {
                        log?.append("proxy.direct_reject status=200 magic=bad")
                        return nil
                    }
                    let start = Int(min(max(0, offset), Int64(data.count)))
                    let endIndex = min(data.count, start + max(0, length))
                    guard start < endIndex else { return nil }
                    return data.subdata(in: start..<endIndex)
                }
                if attempt == 0 && AudioResponsePolicy.shouldReresolve(status: http.statusCode) {
                    if let resolved = await reresolve(entry: entry) {
                        urlString = resolved.url
                        headers = resolved.headers
                        // 写回条目：后续 64KB 分块直接用新直链，不再每块重复 403 + resolve
                        storeResolvedURL(token: entry.token, url: resolved.url, headers: resolved.headers)
                        log?.append("proxy.path direct_reresolve status=\(http.statusCode)")
                        continue
                    }
                }
                return nil
            } catch {
                return nil
            }
        }
        return nil
    }

    private func storeResolvedURL(token: String, url: String, headers: [String: String]) {
        guard !token.isEmpty else { return }
        lock.lock()
        if var current = entries[token] {
            current.url = url
            current.headers = headers
            entries[token] = current
        }
        lock.unlock()
    }

    private func reresolve(entry: ProxyEntry) async -> (url: String, headers: [String: String])? {
        switch entry.ref {
        case .quark(let fid, let cookie):
            quark.invalidate(fid: fid)
            if let resolved = try? await quark.resolve(fid: fid, cookie: cookie) {
                return (resolved.url, resolved.headers)
            }
            return nil
        case .webdav(let base, let user, let pass, let path):
            let resolved = WebDAVClient.resolveStatic(base: base, user: user, pass: pass, path: path)
            return (resolved.url, resolved.headers)
        case .none:
            return nil
        }
    }
}
