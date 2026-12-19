import Foundation

/// 时间节流判定（纯逻辑）：间隔达到 `interval` 才返回 true。
struct PublishThrottle {
    let interval: TimeInterval
    private var last: TimeInterval?

    init(interval: TimeInterval = 0.5) {
        self.interval = max(0, interval)
    }

    mutating func shouldPublish(now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        guard let last else {
            self.last = now
            return true
        }
        guard now >= last else { return false }
        guard now - last >= interval else { return false }
        self.last = now
        return true
    }

    mutating func reset() {
        last = nil
    }
}
