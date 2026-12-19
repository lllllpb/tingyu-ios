import Foundation
import Combine

/// 播放时钟（高频数据）：pos/dur/buf 从 `AudioPlayerController.state` 拆出，
/// 发布节流到 ≤2Hz，只有进度条 / 迷你条等小视图订阅，避免整页失效。
@MainActor
final class PlaybackClock: ObservableObject {
    @Published private(set) var pos: Double = 0
    @Published private(set) var dur: Double = 0
    @Published private(set) var bufMs: Int64 = 0

    /// 实时值（内部逻辑用，不受发布节流影响）。
    private(set) var livePos: Double = 0
    private(set) var liveDur: Double = 0
    private(set) var liveBufMs: Int64 = 0

    private var throttle = PublishThrottle(interval: 0.5)

    /// 更新实时值；`force == false` 时发布受 0.5s 节流（≤2Hz）。
    func update(
        pos: Double? = nil,
        dur: Double? = nil,
        bufMs: Int64? = nil,
        force: Bool = false,
        now: TimeInterval = Date().timeIntervalSince1970
    ) {
        if let pos { livePos = max(0, pos) }
        if let dur { liveDur = max(0, dur) }
        if let bufMs { liveBufMs = max(0, bufMs) }
        if force {
            throttle.reset()
            _ = throttle.shouldPublish(now: now)
        } else if !throttle.shouldPublish(now: now) {
            return
        }
        publish()
    }

    func reset(pos: Double, dur: Double, bufMs: Int64 = 0, now: TimeInterval = Date().timeIntervalSince1970) {
        livePos = max(0, pos)
        liveDur = max(0, dur)
        liveBufMs = max(0, bufMs)
        throttle.reset()
        _ = throttle.shouldPublish(now: now)
        publish()
    }

    private func publish() {
        if pos != livePos { pos = livePos }
        if dur != liveDur { dur = liveDur }
        if bufMs != liveBufMs { bufMs = liveBufMs }
    }
}
