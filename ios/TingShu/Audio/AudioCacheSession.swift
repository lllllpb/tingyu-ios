import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 本地代理重新解析直链所需的引用信息（夸克 / WebDAV）。
enum ResolveRef: Equatable {
    case none
    case quark(fid: String, cookie: String)
    case webdav(base: String, user: String, pass: String, path: String)

    var canResolve: Bool {
        if case .none = self { return false }
        return true
    }

    var kind: String {
        switch self {
        case .none: return "none"
        case .quark: return "quark"
        case .webdav: return "webdav"
        }
    }
}

enum CacheSessionError: LocalizedError {
    case upstream(String)
    case timeout
    case noData
    /// 阶段 A：上游返回非音频载荷（如 200 + JSON/HTML 错误体），缓存泵已拒绝写入。
    case invalidPayload(String)

    var errorDescription: String? {
        switch self {
        case .upstream(let message): return message
        case .timeout: return "等待缓存超时"
        case .noData: return "没有可用数据"
        case .invalidPayload(let message): return message
        }
    }
}

/// 合并 Android `NetSource`（Range 顺序泵缓存 + 随机读）与直链刷新职责：
/// 缓存文件 `Caches/TingShu/audio/<md5(title|sub)[:16]>.dat` + `.size`；
/// 上游 401/403/404 时用 `ResolveRef` 重新 resolve 后重试一次。
///
/// 阶段 A 加固：
/// - 专用 URLSession 禁自动 Cookie 托管；302 跨跳保留 Cookie/Referer/UA（Authorization 仅同 host）；
/// - Content-Type 预筛 + 首 64 字节音频魔数校验，非音频绝不写 `.dat`/`.size`，触发 reresolve；
/// - 206 必须比对 `Content-Range.start == expectedRangeStart`，错位回零重拉；
/// - 所有 delegate 回调核对 `session === urlSession && task === dataTask`；
/// - 全链路注入脱敏诊断日志（host/method/status/ctype/len/cr/magic/reresolve）。
final class AudioCacheSession: NSObject, URLSessionDataDelegate {

    let key: String
    let fileURL: URL
    let sizeURL: URL

    private let cache: AudioCacheManager
    private let quark: QuarkClient
    private let log: DiagnosticLog?
    private let stateLock = NSLock()

    private var totalSize: Int64 = -1
    private var pendingTotalSize: Int64 = -1
    private var cacheEnd: Int64 = 0
    private var pumping = false
    private var finished = false
    private var failure: String?
    private var invalidPayload = false
    private var fileHandle: FileHandle?
    private var dataTask: URLSessionDataTask?
    private var urlSession: URLSession?
    private var activeURL = ""
    private var activeHeaders: [String: String] = [:]
    private var activeRef: ResolveRef = .none
    private var reresolved = false
    private var pumpRetries = 0
    private var requestStartedAt: Date?

    /// 阶段 A：魔数缓冲 / 期望 Range 起点 / 错位重试计数
    private var magicChecked = true
    private var headBuffer = Data()
    private var expectedRangeStart: Int64 = 0
    private var rangeMismatchResets = 0
    private var totalProbeRequested = false
    /// A1 约束：必须等首块数据累计到 64 字节（或 EOF）并通过魔数校验后，才把 `totalSize` 置有效、
    /// 写 `.size` 并放行 `waitForTotal`，避免「200 + JSON/HTML 错误体」在未校验前就被当成音频总长。
    private static let magicProbeBytes = 64

    /// 只用于 chunked（无 Content-Length）时的 `Range: bytes=0-0` 总长探测，独立无 Cookie 会话。
    private lazy var probeSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        return URLSession(configuration: config, delegate: HTTPRedirectDelegate.shared, delegateQueue: nil)
    }()

    struct Snapshot {
        var cacheEnd: Int64
        var totalSize: Int64
        var pumping: Bool
        var finished: Bool
        var failure: String?
        var invalidPayload: Bool
    }

    init(key: String, cache: AudioCacheManager, quark: QuarkClient, log: DiagnosticLog? = nil) {
        self.key = key
        self.cache = cache
        self.quark = quark
        self.log = log
        self.fileURL = cache.audioFile(key: key)
        self.sizeURL = cache.sizeFile(key: key)
        super.init()
        // 冷启动先自检旧缓存：< 1KB 或魔数不符的坏体（曾被当成音频缓存的 JSON/HTML）必须清掉
        if cache.sanitizeAudioCache(key: key) {
            log?.append("cache.sanitize removed corrupt dat key=\(key.prefix(8))")
        }
        let saved = cache.savedSize(key: key)
        self.totalSize = saved > 0 ? saved : -1
        if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
           let size = attrs[.size] as? NSNumber {
            self.cacheEnd = size.int64Value
        }
    }

    func snapshot() -> Snapshot {
        stateLock.lock()
        defer { stateLock.unlock() }
        return Snapshot(cacheEnd: cacheEnd, totalSize: totalSize, pumping: pumping, finished: finished, failure: failure, invalidPayload: invalidPayload)
    }

    /// 同步锁包装：async 函数里不能直接调用 NSLock.lock（Swift 6 警告）。
    private func withState<T>(_ body: () -> T) -> T {
        stateLock.lock()
        defer { stateLock.unlock() }
        return body()
    }

    // MARK: - 泵

    /// 启动（或续传）顺序缓存泵。可重复调用，幂等。
    /// M1.1：上一次失败（网络闪断 / 上游 401 / 被 reset）后再次调用必须能重新拉泵，
    /// 不能再被 `finished` 永久锁死在旧错误上。
    func start(url: String, headers: [String: String], ref: ResolveRef) {
        stateLock.lock()
        if pumping { stateLock.unlock(); return }
        if totalSize >= 0 && cacheEnd >= totalSize && !invalidPayload {
            finished = true
            failure = nil
            pumping = false
            stateLock.unlock()
            return
        }
        pumping = true
        finished = false
        failure = nil
        invalidPayload = false
        rangeMismatchResets = 0
        activeURL = url
        activeHeaders = headers
        activeRef = ref
        reresolved = false
        pumpRetries = 0
        openHandleIfNeededLocked()
        let offset = cacheEnd
        stateLock.unlock()
        launchPump(offset: offset)
    }

    private func openHandleIfNeededLocked() {
        if fileHandle != nil { return }
        let fm = FileManager.default
        if !fm.fileExists(atPath: fileURL.path) {
            _ = fm.createFile(atPath: fileURL.path, contents: nil)
        }
        fileHandle = try? FileHandle(forWritingTo: fileURL)
    }

    private func launchPump(offset: Int64) {
        stateLock.lock()
        if finished || !pumping {
            stateLock.unlock()
            return
        }
        // 新一趟泵重新开始：上一轮 invalidPayload 标记不能带到新 URL 的普通网络错误上
        invalidPayload = false
        openHandleIfNeededLocked()
        let urlString = activeURL
        let headers = activeHeaders
        expectedRangeStart = offset
        // 从 0 起泵必须做魔数校验；从已自检过的断点续传则跳过
        magicChecked = offset > 0
        totalProbeRequested = false
        headBuffer.removeAll(keepingCapacity: false)
        requestStartedAt = Date()
        stateLock.unlock()

        guard let url = URL(string: urlString) else {
            finish(error: "无效地址")
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        for (k, v) in headers {
            let lower = k.lowercased()
            if lower == "range" || lower == "content-length" || lower == "host" { continue }
            request.setValue(v, forHTTPHeaderField: k)
        }
        if offset > 0 {
            request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range")
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 7200
        config.httpMaximumConnectionsPerHost = 1
        // 阶段 A：禁自动 Cookie 托管（iOS 默认会注入/改写 Cookie 头，破坏夸克 / WebDAV 鉴权）
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: request)
        stateLock.lock()
        let superseded = urlSession
        urlSession = session
        dataTask = task
        stateLock.unlock()
        superseded?.invalidateAndCancel()
        log?.append("cache.pump host=\(DiagnosticFormat.host(url)) offset=\(offset)")
        task.resume()
    }

    private func retryOrFinish(reason: String) {
        let (shouldRetry, offset): (Bool, Int64) = withState {
            let retries = pumpRetries
            let canRetry = retries < 5
            if canRetry { pumpRetries += 1 }
            let off = cacheEnd
            let oldSession = urlSession
            urlSession = nil
            dataTask = nil
            pendingTotalSize = -1
            oldSession?.invalidateAndCancel()
            return (canRetry, off)
        }
        if shouldRetry {
            log?.append("cache.retry offset=\(offset) reason=\(reason)")
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.launchPump(offset: offset)
            }
        } else {
            finish(error: reason)
        }
    }

    private func resetToZeroAndRestart() {
        let oldSession: URLSession? = withState {
            if finished { return nil }
            let handle = fileHandle
            try? handle?.truncate(atOffset: 0)
            try? handle?.seek(toOffset: 0)
            cacheEnd = 0
            totalSize = -1
            pendingTotalSize = -1
            magicChecked = false
            headBuffer.removeAll(keepingCapacity: false)
            let old = urlSession
            urlSession = nil
            dataTask = nil
            return old
        }
        guard let oldSession else { return }
        oldSession.invalidateAndCancel()
        log?.append("cache.reset offset=0")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.launchPump(offset: 0)
        }
    }

    private func reresolveAndRestart(offset: Int64) async {
        // URLSession 强持有 delegate(self)：换新泵前必须显式取消旧会话，否则每次 401/403/404 泄漏一个 URLSession
        let (staleSession, ref): (URLSession?, ResolveRef) = withState {
            let s = urlSession
            urlSession = nil
            dataTask = nil
            return (s, activeRef)
        }
        staleSession?.invalidateAndCancel()
        log?.append("cache.reresolve ref=\(ref.kind) offset=\(offset)")
        switch ref {
        case .quark(let fid, let cookie):
            quark.invalidate(fid: fid)
            if let resolved = try? await quark.resolve(fid: fid, cookie: cookie) {
                withState {
                    activeURL = resolved.url
                    activeHeaders = resolved.headers
                }
                launchPump(offset: offset)
            } else {
                finish(error: "重新获取播放地址失败")
            }
        case .webdav(let base, let user, let pass, let path):
            let resolved = WebDAVClient.resolveStatic(base: base, user: user, pass: pass, path: path)
            withState {
                activeURL = resolved.url
                activeHeaders = resolved.headers
            }
            launchPump(offset: offset)
        case .none:
            finish(error: "上游拒绝访问")
        }
    }

    /// expectedContentLength < 0（chunked）时，用 `Range: bytes=0-0` 探测总长（取 Content-Range 的 total）。
    private func maybeProbeTotalIfNeeded() {
        let shouldProbe: Bool = withState {
            if totalProbeRequested { return false }
            totalProbeRequested = true
            return true
        }
        guard shouldProbe else { return }
        Task { [weak self] in
            guard let self else { return }
            guard let total = await self.probeTotal() else { return }
            self.withState {
                self.pendingTotalSize = total
                if self.magicChecked && self.totalSize < 0 {
                    self.totalSize = total
                    self.cache.storeSize(total, key: self.key)
                }
            }
            self.log?.append("cache.total_probe total=\(total)")
        }
    }

    private func probeTotal() async -> Int64? {
        let (urlString, headers): (String, [String: String]) = withState { (activeURL, activeHeaders) }
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        for (k, v) in headers {
            let lower = k.lowercased()
            if lower == "range" || lower == "content-length" || lower == "host" { continue }
            request.setValue(v, forHTTPHeaderField: k)
        }
        do {
#if canImport(Darwin)
            let (bytes, response) = try await probeSession.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse else { return nil }
            let cr = http.value(forHTTPHeaderField: "Content-Range")
            log?.append("cache.total_probe_resp status=\(http.statusCode) cr=\(cr ?? "-")")
            guard http.statusCode == 200 || http.statusCode == 206,
                  let cr, let total = HTTPRangeParser.totalFromContentRange(cr), total > 0 else { return nil }
            return total
#else
            let (_, response) = try await probeSession.data(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            let cr = http.value(forHTTPHeaderField: "Content-Range")
            guard http.statusCode == 200 || http.statusCode == 206,
                  let cr, let total = HTTPRangeParser.totalFromContentRange(cr), total > 0 else { return nil }
            return total
#endif
        } catch {
            return nil
        }
    }

    /// 收到非音频载荷（200+JSON / 非音频 Content-Type）：删除坏 `.dat`/`.size`，能重解析就重解析一次。
    private func failInvalidPayload(_ reason: String) {
        let (canRetry, oldSession): (Bool, URLSession?) = withState {
            invalidPayload = true
            let can = !reresolved && activeRef.canResolve
            if can { reresolved = true }
            let old = urlSession
            urlSession = nil
            dataTask = nil
            totalSize = -1
            pendingTotalSize = -1
            cacheEnd = 0
            magicChecked = false
            headBuffer.removeAll(keepingCapacity: false)
            // 先在锁内关闭句柄再删盘文件，避免删文件时句柄仍在写
            try? fileHandle?.close()
            fileHandle = nil
            cache.removeAudioCache(key: key)
            return (can, old)
        }
        oldSession?.invalidateAndCancel()
        if canRetry {
            log?.append("cache.not_audio reason=\(reason) → reresolve")
            Task { [weak self] in await self?.reresolveAndRestart(offset: 0) }
        } else {
            log?.append("cache.not_audio reason=\(reason) → finish")
            finish(error: reason)
        }
    }

    private func finish(error: String?) {
        stateLock.lock()
        if finished { stateLock.unlock(); return }
        finished = true
        pumping = false
        failure = error
        if error == nil { invalidPayload = false }
        headBuffer.removeAll(keepingCapacity: false)
        let handle = fileHandle
        fileHandle = nil
        let session = urlSession
        let task = dataTask
        urlSession = nil
        dataTask = nil
        let total = totalSize
        let end = cacheEnd
        stateLock.unlock()
        task?.cancel()
        try? handle?.close()
        session?.finishTasksAndInvalidate()
        if total >= 0 && end >= total {
            cache.pruneAudio()
        }
    }

    /// 供代理侧重试阶梯清理死会话：取消在途连接并允许下次 start 重新拉泵。
    func reset() {
        finish(error: "缓存会话已重置")
    }

    // MARK: - URLSessionDataDelegate

    /// 302 跨跳保头：夸克 CDN 跳转保留 Cookie/Referer/UA；WebDAV 跨 host 剥离 Authorization。
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let originalURL = task.originalRequest?.url
        let targetURL = request.url
        let merged = AudioResponsePolicy.redirectHeaders(
            from: task.originalRequest?.allHTTPHeaderFields ?? [:],
            fromHost: originalURL?.host,
            toHost: targetURL?.host
        )
        var next = request
        for (k, v) in merged {
            next.setValue(v, forHTTPHeaderField: k)
        }
        let cross = (originalURL?.host ?? "").lowercased() != (targetURL?.host ?? "").lowercased()
        if cross {
            next.setValue(nil, forHTTPHeaderField: "Authorization")
            log?.append("cache.redirect cross_host \(DiagnosticFormat.host(originalURL)) → \(DiagnosticFormat.host(targetURL)) status=\(response.statusCode)")
        } else {
            log?.append("cache.redirect same_host \(DiagnosticFormat.host(targetURL)) status=\(response.statusCode)")
        }
        completionHandler(next)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let isCurrent = withState { session === urlSession && dataTask === self.dataTask }
        guard isCurrent else {
            completionHandler(.cancel)
            return
        }
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish(error: "无效响应")
            return
        }
        let status = http.statusCode
        let ctype = http.value(forHTTPHeaderField: "Content-Type")
        let contentLength = http.expectedContentLength
        let crHeader = http.value(forHTTPHeaderField: "Content-Range")
        let elapsedMs: Int = withState {
            guard let started = requestStartedAt else { return -1 }
            return Int(Date().timeIntervalSince(started) * 1000)
        }
        log?.append("cache.resp status=\(status) ctype=\(ctype ?? "-") len=\(contentLength) cr=\(crHeader ?? "-") elapsed=\(elapsedMs)ms")

        if AudioResponsePolicy.shouldReresolve(status: status) {
            let canRetry: Bool = withState {
                let can = !reresolved && activeRef.canResolve
                if can { reresolved = true }
                return can
            }
            let offset = withState { cacheEnd }
            completionHandler(.cancel)
            if canRetry {
                Task { [weak self] in
                    await self?.reresolveAndRestart(offset: offset)
                }
            } else {
                finish(error: "上游返回 \(status)")
            }
            return
        }
        if status >= 400 {
            completionHandler(.cancel)
            finish(error: "上游返回 \(status)")
            return
        }
        if status == 200 {
            let end = withState { cacheEnd }
            if end > 0 {
                completionHandler(.cancel)
                resetToZeroAndRestart()
                return
            }
            if !AudioResponsePolicy.isAcceptableContentType(ctype) {
                completionHandler(.cancel)
                log?.append("cache.reject content_type=\(ctype ?? "-")")
                failInvalidPayload("响应类型非音频: \(ctype ?? "unknown")")
                return
            }
            withState {
                pendingTotalSize = contentLength > 0 ? contentLength : -1
                if magicChecked && pendingTotalSize > 0 && totalSize < 0 {
                    totalSize = pendingTotalSize
                    cache.storeSize(totalSize, key: key)
                }
            }
            if contentLength <= 0 { maybeProbeTotalIfNeeded() }
            completionHandler(.allow)
            return
        }
        // 206 Partial Content
        if !AudioResponsePolicy.isAcceptableContentType(ctype) {
            completionHandler(.cancel)
            log?.append("cache.reject content_type=\(ctype ?? "-")")
            failInvalidPayload("响应类型非音频: \(ctype ?? "unknown")")
            return
        }
        var crTotal: Int64?
        if let cr = crHeader, let parsed = HTTPRangeParser.parseContentRange(cr), parsed.total > 0 {
            crTotal = parsed.total
        }
        let expectedStart = withState { expectedRangeStart }
        if AudioResponsePolicy.contentRangeStartMismatch(contentRange: crHeader, expectedStart: expectedStart) {
            completionHandler(.cancel)
            log?.append("cache.range_mismatch cr=\(crHeader ?? "-") expected=\(expectedStart)")
            let resets = withState { () -> Int in
                rangeMismatchResets += 1
                return rangeMismatchResets
            }
            if resets <= 2 {
                resetToZeroAndRestart()
            } else {
                finish(error: "Content-Range 起点不一致")
            }
            return
        }
        withState {
            let knownTotal: Int64
            if let crTotal {
                knownTotal = crTotal
            } else if contentLength > 0 {
                knownTotal = expectedStart + contentLength
            } else {
                knownTotal = -1
            }
            pendingTotalSize = knownTotal
            if knownTotal > 0 && magicChecked {
                totalSize = knownTotal
                cache.storeSize(knownTotal, key: key)
            }
        }
        if crTotal == nil && contentLength <= 0 { maybeProbeTotalIfNeeded() }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !data.isEmpty else { return }
        // 写入与 resetToZeroAndRestart / finish 共用同一把锁，避免 seek/truncate/close 竞态
        stateLock.lock()
        guard session === urlSession, dataTask === self.dataTask, !finished, let handle = fileHandle else {
            stateLock.unlock()
            return
        }
        var payload: Data
        if !magicChecked {
            headBuffer.append(data)
            if headBuffer.count < Self.magicProbeBytes {
                stateLock.unlock()
                return
            }
            let container = AudioMagic.sniff(headBuffer)
            magicChecked = true
            payload = headBuffer
            headBuffer.removeAll(keepingCapacity: false)
            if let container {
                log?.append("cache.magic ok container=\(container.rawValue)")
            } else if AudioMagic.looksLikeTextError(payload) {
                invalidPayload = true
                let bytes = payload.count
                stateLock.unlock()
                log?.append("cache.magic reject bytes=\(bytes)")
                failInvalidPayload("上游返回非音频内容")
                return
            } else {
                // 魔数未命中但不是文本错误体：放行冷门音频二进制，避免被误杀（真正非音频由文本错误体识别）
                log?.append("cache.magic unknown_binary bytes=\(payload.count)")
            }
            if totalSize < 0 && pendingTotalSize > 0 {
                totalSize = pendingTotalSize
                cache.storeSize(totalSize, key: key)
            }
            log?.append("cache.magic total=\(totalSize)")
        } else {
            payload = data
        }
        do {
            _ = try handle.seekToEnd()
            try handle.write(contentsOf: payload)
            cacheEnd += Int64(payload.count)
            stateLock.unlock()
        } catch {
            stateLock.unlock()
            finish(error: "写入缓存失败")
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let isCurrent = withState { session === urlSession && task === dataTask }
        guard isCurrent else { return }
        let (end, total): (Int64, Int64) = withState { (cacheEnd, totalSize) }

        if let error {
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
            if total >= 0 && end >= total {
                finish(error: nil)
            } else {
                retryOrFinish(reason: error.localizedDescription)
            }
            return
        }
        // 流已结束却从未通过魔数校验（< 64 字节的 JSON/HTML 等）→ 不能当成成功
        if !withState({ magicChecked }) {
            failInvalidPayload("上游返回非音频内容")
            return
        }
        if total >= 0 && end < total {
            retryOrFinish(reason: "连接中断")
        } else {
            finish(error: nil)
        }
    }

    // MARK: - 读取接口（供代理使用）

    func waitForTotal(timeout: TimeInterval) async throws -> Int64 {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let snap = snapshot()
            if snap.totalSize >= 0 { return snap.totalSize }
            if snap.finished {
                if snap.invalidPayload { throw CacheSessionError.invalidPayload(snap.failure ?? "上游返回非音频内容") }
                if let failure = snap.failure { throw CacheSessionError.upstream(failure) }
                if snap.cacheEnd > 0 { return snap.cacheEnd }
                throw CacheSessionError.noData
            }
            if Date() > deadline { throw CacheSessionError.timeout }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
    }

    /// 等待 `offset` 处有数据、到达 EOF 或失败。
    func waitForData(offset: Int64, timeout: TimeInterval) async throws -> Snapshot {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let snap = snapshot()
            if snap.cacheEnd > offset { return snap }
            if snap.totalSize >= 0 && offset >= snap.totalSize { return snap }
            if snap.finished {
                if snap.invalidPayload { throw CacheSessionError.invalidPayload(snap.failure ?? "上游返回非音频内容") }
                if let failure = snap.failure { throw CacheSessionError.upstream(failure) }
                return snap
            }
            if Date() > deadline { throw CacheSessionError.timeout }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
    }

    func readCached(offset: Int64, maxLength: Int) -> Data {
        guard maxLength > 0, offset >= 0, let fh = try? FileHandle(forReadingFrom: fileURL) else { return Data() }
        defer { try? fh.close() }
        do {
            try fh.seek(toOffset: UInt64(offset))
            return try fh.read(upToCount: maxLength) ?? Data()
        } catch {
            return Data()
        }
    }
}
