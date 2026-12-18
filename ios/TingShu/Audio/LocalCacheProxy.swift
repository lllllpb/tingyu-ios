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
final class LocalCacheProxy {

    private let cache: AudioCacheManager
    private let quark: QuarkClient
    private let listenerQueue = DispatchQueue(label: "ts.proxy.listener")
    private let workerQueue = DispatchQueue(label: "ts.proxy.worker")
    private let lock = NSLock()

    private var listener: NWListener?
    private(set) var port: UInt16 = 0
    private var entries: [String: ProxyEntry] = [:]
    private var order: [String] = []
    private var sessions: [String: AudioCacheSession] = [:]
    private let maxEntries = 500

    init(cache: AudioCacheManager, quark: QuarkClient) {
        self.cache = cache
        self.quark = quark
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
        entries[token] = entry
        order.append(token)
        while order.count > maxEntries {
            let oldest = order.removeFirst()
            entries.removeValue(forKey: oldest)
        }
        let currentPort = port
        lock.unlock()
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
        let session = AudioCacheSession(key: key, cache: cache, quark: quark)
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
        _ = try? await URLSession.shared.data(for: request)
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

    // MARK: - 连接处理

    private func accept(_ connection: NWConnection) async {
        connection.start(queue: workerQueue)
        defer { connection.cancel() }
        do {
            guard let head = try await readRequestHead(connection) else { return }
            guard let request = Self.parseRequest(head) else {
                try? await respondText(connection, status: "400 Bad Request", body: "bad request")
                return
            }
            try await handle(request: request, connection: connection)
        } catch {
            // 连接中断：静默关闭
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

    // MARK: - 请求解析

    struct ParsedRequest: Equatable {
        var method: String
        var path: String
        var headers: [String: String]
        var rangeStart: Int64?
        var rangeEnd: Int64?
    }

    static func parseRequest(_ head: String) -> ParsedRequest? {
        let lines = head.components(separatedBy: "\r\n")
        guard let first = lines.first else { return nil }
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        var rangeStart: Int64?
        var rangeEnd: Int64?
        if let rangeHeader = headers["range"] {
            let parsed = HTTPRangeParser.parseRangeHeader(rangeHeader)
            rangeStart = parsed.start
            rangeEnd = parsed.end
        }
        return ParsedRequest(method: String(parts[0]).uppercased(), path: String(parts[1]), headers: headers, rangeStart: rangeStart, rangeEnd: rangeEnd)
    }

    // MARK: - 响应

    func headerText(status: String, headers: [(String, String)]) -> String {
        var out = "HTTP/1.1 \(status)\r\n"
        for (k, v) in headers {
            out += "\(k): \(v)\r\n"
        }
        out += "Connection: close\r\n\r\n"
        return out
    }

    static func contentType(for ext: String) -> String {
        switch ext.lowercased() {
        case "mp3": return "audio/mpeg"
        case "aac": return "audio/aac"
        case "m4a", "m4b", "mp4": return "audio/mp4"
        case "flac": return "audio/flac"
        case "wav": return "audio/wav"
        case "ogg", "opus": return "audio/ogg"
        default: return "application/octet-stream"
        }
    }

    private func respondText(_ connection: NWConnection, status: String, body: String) async throws {
        let data = Data(body.utf8)
        let header = headerText(status: status, headers: [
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
            try await respondText(connection, status: "404 Not Found", body: "代理条目不存在")
            return
        }
        let raw = String(request.path.dropFirst(3))
        let pathOnly = raw.split(separator: "?").first.map(String.init) ?? ""
        // /s/<token>.<ext> → 取 "." 之前的 token（token 为十六进制，不含 "."）
        let token = pathOnly.split(separator: ".").first.map(String.init) ?? ""
        guard !token.isEmpty, let entry = entry(forToken: token) else {
            try await respondText(connection, status: "404 Not Found", body: "代理条目不存在")
            return
        }

        let session = sessionFor(entry: entry)
        session.start(url: entry.url, headers: entry.headers, ref: entry.ref)

        let total: Int64
        do {
            total = try await session.waitForTotal(timeout: 30)
        } catch {
            try await streamFallback(entry: entry, request: request, connection: connection)
            return
        }
        guard total > 0 else {
            try await respondText(connection, status: "502 Bad Gateway", body: "无法获取文件长度")
            return
        }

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
            let header = headerText(status: "416 Range Not Satisfiable", headers: [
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
        try await sendAll(connection, Data(headerText(status: statusLine, headers: headers).utf8))

        if request.method == "HEAD" { return }

        var cursor = start
        let chunkSize: Int64 = 64 * 1024
        while cursor <= end {
            let want = Int(min(chunkSize, end - cursor + 1))
            var served = false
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
            break
        }
    }

    /// 未知总长时的退化路径：流式转发 200（不把整集读进内存，避免后台 Jetsam）。
    private func streamFallback(entry: ProxyEntry, request: ParsedRequest, connection: NWConnection) async throws {
        guard let url = URL(string: entry.url) else {
            try await respondText(connection, status: "502 Bad Gateway", body: "无效地址")
            return
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.timeoutInterval = 25
        for (k, v) in entry.headers where k.lowercased() != "range" { urlRequest.setValue(v, forHTTPHeaderField: k) }
        urlRequest.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        var sentHeader = false
        do {
#if canImport(Darwin)
            let (bytes, response) = try await URLSession.shared.bytes(for: urlRequest)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 502
            guard status == 200 else {
                bytes.task.cancel()
                try await respondText(connection, status: "502 Bad Gateway", body: "上游返回 \(status)")
                return
            }
            let expected = response.expectedContentLength
            var headers: [(String, String)] = [
                ("Content-Type", Self.contentType(for: entry.ext)),
                ("Accept-Ranges", "bytes")
            ]
            if expected >= 0 { headers.append(("Content-Length", "\(expected)")) }
            try await sendAll(connection, Data(headerText(status: "200 OK", headers: headers).utf8))
            sentHeader = true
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
            let (data, response) = try await URLSession.shared.data(for: urlRequest)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 502
            guard status == 200 else {
                try await respondText(connection, status: "502 Bad Gateway", body: "上游返回 \(status)")
                return
            }
            var headers: [(String, String)] = [
                ("Content-Type", Self.contentType(for: entry.ext)),
                ("Accept-Ranges", "bytes")
            ]
            headers.append(("Content-Length", "\(data.count)"))
            try await sendAll(connection, Data(headerText(status: "200 OK", headers: headers).utf8))
            sentHeader = true
            if request.method == "HEAD" { return }
            if !data.isEmpty { try await sendAll(connection, data) }
#endif
        } catch {
            if !sentHeader {
                try? await respondText(connection, status: "502 Bad Gateway", body: "上游请求失败")
            }
        }
    }

    /// 带 Range 直连上游；401/403/404 时重新 resolve 重试一次。
    private func directFetch(entry: ProxyEntry, offset: Int64, length: Int) async -> Data? {
        var urlString = entry.url
        var headers = entry.headers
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
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse else { return nil }
                if http.statusCode == 206 || http.statusCode == 200 {
                    guard !data.isEmpty else { return nil }
                    if http.statusCode == 200 {
                        // 上游忽略 Range 回整文件：从 offset 裁掉前缀并截到本次请求长度
                        let start = Int(min(max(0, offset), Int64(data.count)))
                        let endIndex = min(data.count, start + max(0, length))
                        guard start < endIndex else { return nil }
                        return data.subdata(in: start..<endIndex)
                    }
                    return data
                }
                if attempt == 0 && (http.statusCode == 401 || http.statusCode == 403 || http.statusCode == 404) {
                    if let resolved = await reresolve(entry: entry) {
                        urlString = resolved.url
                        headers = resolved.headers
                        // 写回条目：后续 64KB 分块直接用新直链，不再每块重复 403 + resolve
                        storeResolvedURL(token: entry.token, url: resolved.url, headers: resolved.headers)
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
