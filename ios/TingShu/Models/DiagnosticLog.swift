import Foundation

enum AppInfo {
    static let version: String = {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "4.2.0"
    }()

    static let build: String = {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "5"
    }()

    /// 升级判定用（Android 用 packageInfo.lastUpdateTime）。
    static var versionKey: String { "\(version)+\(build)" }

    static var versionLine: String { "听屿 iOS v\(version) (\(build))" }
}

/// 250 行环形诊断日志（对应 PlayerService 的 ArrayDeque 日志）。
final class DiagnosticLog {
    let limit = 250
    private var lines: [String] = []
    private let lock = NSLock()
    private let formatter: DateFormatter

    init() {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        self.formatter = f
    }

    func append(_ message: String) {
        lock.lock()
        // DateFormatter 非线程安全，必须在锁内使用
        let now = formatter.string(from: Date())
        let line = "[\(now)] \(message)"
        lines.append(line)
        if lines.count > limit {
            lines.removeFirst(lines.count - limit)
        }
        lock.unlock()
    }

    func dump() -> String {
        lock.lock()
        let copy = lines
        lock.unlock()
        return copy.joined(separator: "\n")
    }

    func clear() {
        lock.lock()
        lines.removeAll()
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return lines.count
    }
}

/// 错误诊断格式化（脱敏）：展开 NSError domain/code 与 NSUnderlyingError，不输出 URL query / Cookie。
enum DiagnosticFormat {
    static func describe(_ error: Error?) -> String {
        guard let error else { return "error=nil" }
        let ns = error as NSError
        var parts = ["domain=\(ns.domain)", "code=\(ns.code)"]
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            parts.append("underlying=\(underlying.domain):\(underlying.code)")
            if let deep = underlying.userInfo[NSUnderlyingErrorKey] as? NSError {
                parts.append("underlying2=\(deep.domain):\(deep.code)")
            }
        }
        let desc = ns.localizedDescription.replacingOccurrences(of: "\n", with: " ")
        parts.append("desc=\(desc)")
        return parts.joined(separator: " ")
    }

    /// 只取 host，绝不把签名 query / Cookie 写进日志。
    static func host(_ url: URL?) -> String {
        guard let url else { return "-" }
        return url.host ?? "-"
    }

    static func host(_ urlString: String) -> String {
        guard let url = URL(string: urlString) else { return "-" }
        return host(url)
    }
}
