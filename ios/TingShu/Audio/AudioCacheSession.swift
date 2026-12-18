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
}

enum CacheSessionError: LocalizedError {
    case upstream(String)
    case timeout
    case noData

    var errorDescription: String? {
        switch self {
        case .upstream(let message): return message
        case .timeout: return "等待缓存超时"
        case .noData: return "没有可用数据"
        }
    }
}

/// 合并 Android `NetSource`（Range 顺序泵缓存 + 随机读）与直链刷新职责：
/// 缓存文件 `Caches/TingShu/audio/<md5(title|sub)[:16]>.dat` + `.size`；
/// 上游 401/403/404 时用 `ResolveRef` 重新 resolve 后重试一次。
final class AudioCacheSession: NSObject, URLSessionDataDelegate {

    let key: String
    let fileURL: URL
    let sizeURL: URL

    private let cache: AudioCacheManager
    private let quark: QuarkClient
    private let stateLock = NSLock()

    private var totalSize: Int64 = -1
    private var cacheEnd: Int64 = 0
    private var pumping = false
    private var finished = false
    private var failure: String?
    private var fileHandle: FileHandle?
    private var dataTask: URLSessionDataTask?
    private var urlSession: URLSession?
    private var activeURL = ""
    private var activeHeaders: [String: String] = [:]
    private var activeRef: ResolveRef = .none
    private var reresolved = false
    private var pumpRetries = 0

    struct Snapshot {
        var cacheEnd: Int64
        var totalSize: Int64
        var pumping: Bool
        var finished: Bool
        var failure: String?
    }

    init(key: String, cache: AudioCacheManager, quark: QuarkClient) {
        self.key = key
        self.cache = cache
        self.quark = quark
        self.fileURL = cache.audioFile(key: key)
        self.sizeURL = cache.sizeFile(key: key)
        super.init()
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
        return Snapshot(cacheEnd: cacheEnd, totalSize: totalSize, pumping: pumping, finished: finished, failure: failure)
    }

    // MARK: - 泵

    /// 启动（或续传）顺序缓存泵。可重复调用，幂等。
    /// M1.1：上一次失败（网络闪断 / 上游 401 / 被 reset）后再次调用必须能重新拉泵，
    /// 不能再被 `finished` 永久锁死在旧错误上。
    func start(url: String, headers: [String: String], ref: ResolveRef) {
        stateLock.lock()
        if pumping { stateLock.unlock(); return }
        if totalSize >= 0 && cacheEnd >= totalSize {
            finished = true
            failure = nil
            pumping = false
            stateLock.unlock()
            return
        }
        pumping = true
        finished = false
        failure = nil
        activeURL = url
        activeHeaders = headers
        activeRef = ref
        reresolved = false
        pumpRetries = 0
        let fm = FileManager.default
        if !fm.fileExists(atPath: fileURL.path) {
            fm.createFile(atPath: fileURL.path, contents: nil)
        }
        if fileHandle == nil {
            fileHandle = try? FileHandle(forWritingTo: fileURL)
        }
        let offset = cacheEnd
        stateLock.unlock()
        launchPump(offset: offset)
    }

    private func launchPump(offset: Int64) {
        stateLock.lock()
        if finished || !pumping {
            stateLock.unlock()
            return
        }
        let urlString = activeURL
        let headers = activeHeaders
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
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: request)
        stateLock.lock()
        let superseded = urlSession
        urlSession = session
        dataTask = task
        stateLock.unlock()
        superseded?.invalidateAndCancel()
        task.resume()
    }

    private func retryOrFinish(reason: String) {
        stateLock.lock()
        let retries = pumpRetries
        let shouldRetry = retries < 5
        if shouldRetry { pumpRetries += 1 }
        let offset = cacheEnd
        let oldSession = urlSession
        urlSession = nil
        dataTask = nil
        stateLock.unlock()
        oldSession?.invalidateAndCancel()
        if shouldRetry {
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.launchPump(offset: offset)
            }
        } else {
            finish(error: reason)
        }
    }

    private func resetToZeroAndRestart() {
        stateLock.lock()
        if finished {
            stateLock.unlock()
            return
        }
        let handle = fileHandle
        try? handle?.truncate(atOffset: 0)
        try? handle?.seek(toOffset: 0)
        cacheEnd = 0
        let oldSession = urlSession
        urlSession = nil
        dataTask = nil
        stateLock.unlock()
        oldSession?.invalidateAndCancel()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.launchPump(offset: 0)
        }
    }

    private func reresolveAndRestart(offset: Int64) async {
        // URLSession 强持有 delegate(self)：换新泵前必须显式取消旧会话，否则每次 401/403/404 泄漏一个 URLSession
        stateLock.lock()
        let staleSession = urlSession
        urlSession = nil
        dataTask = nil
        stateLock.unlock()
        staleSession?.invalidateAndCancel()
        stateLock.lock()
        let ref = activeRef
        stateLock.unlock()
        switch ref {
        case .quark(let fid, let cookie):
            quark.invalidate(fid: fid)
            if let resolved = try? await quark.resolve(fid: fid, cookie: cookie) {
                stateLock.lock()
                activeURL = resolved.url
                activeHeaders = resolved.headers
                stateLock.unlock()
                launchPump(offset: offset)
            } else {
                finish(error: "重新获取播放地址失败")
            }
        case .webdav(let base, let user, let pass, let path):
            let resolved = WebDAVClient.resolveStatic(base: base, user: user, pass: pass, path: path)
            stateLock.lock()
            activeURL = resolved.url
            activeHeaders = resolved.headers
            stateLock.unlock()
            launchPump(offset: offset)
        case .none:
            finish(error: "上游拒绝访问")
        }
    }

    private func finish(error: String?) {
        stateLock.lock()
        if finished { stateLock.unlock(); return }
        finished = true
        pumping = false
        failure = error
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

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish(error: "无效响应")
            return
        }
        let status = http.statusCode
        if status == 401 || status == 403 || status == 404 {
            stateLock.lock()
            let canRetry = !reresolved && activeRef.canResolve
            if canRetry { reresolved = true }
            let offset = cacheEnd
            stateLock.unlock()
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
            stateLock.lock()
            let end = cacheEnd
            if end > 0 {
                stateLock.unlock()
                completionHandler(.cancel)
                resetToZeroAndRestart()
                return
            }
            let expected = http.expectedContentLength
            if expected > 0 && totalSize < 0 {
                totalSize = expected
                cache.storeSize(expected, key: key)
            }
            stateLock.unlock()
            completionHandler(.allow)
            return
        }
        // 206 Partial Content
        stateLock.lock()
        if let cr = http.value(forHTTPHeaderField: "Content-Range"),
           let total = HTTPRangeParser.totalFromContentRange(cr) {
            totalSize = total
            cache.storeSize(total, key: key)
        } else if http.expectedContentLength > 0 && totalSize < 0 {
            totalSize = cacheEnd + http.expectedContentLength
        }
        stateLock.unlock()
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !data.isEmpty else { return }
        // 写入与 resetToZeroAndRestart / finish 共用同一把锁，避免 seek/truncate/close 竞态
        stateLock.lock()
        guard !finished, let handle = fileHandle else {
            stateLock.unlock()
            return
        }
        do {
            _ = try handle.seekToEnd()
            try handle.write(contentsOf: data)
            cacheEnd += Int64(data.count)
            stateLock.unlock()
        } catch {
            stateLock.unlock()
            finish(error: "写入缓存失败")
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        stateLock.lock()
        let end = cacheEnd
        let total = totalSize
        stateLock.unlock()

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
