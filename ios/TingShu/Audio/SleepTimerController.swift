import Foundation
import Combine

/// 睡眠定时：`不开启 / 10 / 20 / 30 / 45 / 60 分钟 / 播完本集停止`；
/// 最后 `min(20, total > 40 ? 20 : 0)` 秒逐秒淡出音量，支持一键「+10 分钟」延长。
@MainActor
final class SleepTimerController: ObservableObject {

    @Published private(set) var remaining: TimeInterval = 0
    @Published private(set) var total: TimeInterval = 0
    @Published private(set) var stopAfterEpisode = false
    @Published private(set) var isActive = false

    /// (remaining, fadeSeconds) — 每 0.5s 回调一次，用于音量淡出。
    var onTick: ((TimeInterval, Double) -> Void)?
    var onExpire: (() -> Void)?

    private var timer: Timer?
    private var generation = 0
    /// M1.1：绝对到期时间。锁屏/后台 Timer 降频时剩余时间仍以墙钟为准，不会越跑越慢。
    private var expireAt: Date?

    func schedule(minutes: Double) {
        cancel()
        isActive = true
        stopAfterEpisode = false
        total = max(0, minutes) * 60
        remaining = total
        generation += 1
        let gen = generation
        guard total > 0 else {
            expire()
            return
        }
        expireAt = Date().addingTimeInterval(total)
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick(generation: gen)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func scheduleStopAfterEpisode() {
        cancel()
        isActive = true
        stopAfterEpisode = true
        total = 0
        remaining = 0
    }

    /// 「+10 分钟」：延长当前倒计时；若处于播完本集模式则切回 10 分钟。
    func extend(minutes: Double = 10) {
        if stopAfterEpisode || !isActive {
            schedule(minutes: minutes)
            return
        }
        let added = minutes * 60
        total += added
        expireAt = (expireAt ?? Date().addingTimeInterval(remaining)).addingTimeInterval(added)
        remaining = max(0, expireAt?.timeIntervalSinceNow ?? (remaining + added))
        onTick?(remaining, PlaybackPolicy.sleepFadeSeconds(totalSeconds: total))
    }

    /// 播完本集模式由播放器在 ended/outro 时调用。
    func episodeFinished() {
        guard stopAfterEpisode else { return }
        expire()
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        generation += 1
        expireAt = nil
        remaining = 0
        total = 0
        stopAfterEpisode = false
        isActive = false
        onTick?(0, 0)
    }

    private func tick(generation gen: Int) {
        guard gen == generation, !stopAfterEpisode else { return }
        if let expireAt {
            remaining = max(0, expireAt.timeIntervalSinceNow)
        } else {
            remaining = max(0, remaining - 0.5)
        }
        let fade = PlaybackPolicy.sleepFadeSeconds(totalSeconds: total)
        onTick?(remaining, fade)
        if remaining <= 0 {
            expire()
        }
    }

    private func expire() {
        timer?.invalidate()
        timer = nil
        generation += 1
        expireAt = nil
        isActive = false
        remaining = 0
        stopAfterEpisode = false
        onExpire?()
    }
}
