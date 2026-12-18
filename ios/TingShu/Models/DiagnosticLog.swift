import Foundation

enum AppInfo {
    static let version: String = {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "4.0.0"
    }()

    static let build: String = {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
    }()

    /// 升级判定用（Android 用 packageInfo.lastUpdateTime）。
    static var versionKey: String { "\(version)+\(build)" }

    static var versionLine: String { "听书 iOS v\(version) (\(build))" }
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
