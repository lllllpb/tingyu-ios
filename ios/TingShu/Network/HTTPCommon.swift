import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum TingShuHTTP {
    /// 与 Android `Api.UA` 完全一致（夸克接口做 UA 校验）。
    static let userAgent = "Mozilla/5.0 (Linux; Android 14; PJZ110 Build/UKQ1) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36 Quark/7.5.0"
    static let quarkReferer = "https://pan.quark.cn/"
    static let quarkOrigin = "https://pan.quark.cn"

    static func base64(_ text: String) -> String {
        Data(text.utf8).base64EncodedString()
    }

    static func toString(_ any: Any?) -> String {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    static func toInt(_ any: Any?) -> Int {
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String, let v = Int(s) { return v }
        return 0
    }

    static func toInt64(_ any: Any?) -> Int64 {
        if let n = any as? NSNumber { return n.int64Value }
        if let s = any as? String, let v = Int64(s) { return v }
        return 0
    }

    static func toBool(_ any: Any?) -> Bool {
        if let n = any as? NSNumber { return n.boolValue }
        if let b = any as? Bool { return b }
        if let s = any as? String { return s == "1" || s.lowercased() == "true" }
        return false
    }
}

/// 无状态重定向代理：把原始请求头（Cookie/Referer/UA 始终保留，Authorization 仅同 host）重放到 302 目标。
/// 阶段 A：AudioCacheSession 与 LocalCacheProxy 的专用无 Cookie URLSession 共用。
final class HTTPRedirectDelegate: NSObject, URLSessionTaskDelegate {
    static let shared = HTTPRedirectDelegate()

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
        if (originalURL?.host ?? "").lowercased() != (targetURL?.host ?? "").lowercased() {
            next.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        completionHandler(next)
    }
}
