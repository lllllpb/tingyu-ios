import Foundation

/// 11 项行为不变量的纯规则层（无 IO、无 AVFoundation → 可单测）。
enum PlaybackPolicy {

    static let resumeMinGap: Double = 3
    static let resumeEndMargin: Double = 8
    static let resumeRewindAfterPause: Double = 10
    static let resumeRewindAmount: Double = 2
    static let resumeRewindMinPos: Double = 4
    static let prevRewindThreshold: Double = 5
    static let outroGuard: Double = 1.5
    static let outroCheckInterval: Double = 0.6
    static let progressPersistInterval: Double = 1.0
    static let maxProgressEntries: Int = 400

    /// 续听判定（app.js:756-763）：
    /// validResume = !finished && t > max(3, intro + 3) && (!d || t < d - 8)
    static func validResume(t: Double, d: Double, finished: Bool, intro: Double) -> Bool {
        if finished { return false }
        let floor = max(resumeMinGap, intro + resumeMinGap)
        guard t > floor else { return false }
        if d > 0 && t >= d - resumeEndMargin { return false }
        return true
    }

    /// 起播位置：刚改片头强制重播 → 续听 → 否则从片头开始。
    static func startPosition(forceIntro: Bool, savedT: Double, savedD: Double, finished: Bool, intro: Double) -> Double {
        if forceIntro { return intro }
        if validResume(t: savedT, d: savedD, finished: finished, intro: intro) { return savedT }
        return intro > 0 ? intro : 0
    }

    /// 本次片尾是否启用：起播点已落在片尾窗口内则禁用（PlayerService.onPrepared）。
    static func outroArmed(startPos: Double, duration: Double, outro: Double) -> Bool {
        guard outro > 0, duration > 0 else { return false }
        if startPos <= 0 { return true }
        return startPos < duration - outro - outroGuard
    }

    /// 片尾触发判定：pos >= dur - outro。
    static func outroReached(pos: Double, duration: Double, outro: Double) -> Bool {
        guard outro > 0, duration > 0 else { return false }
        return pos >= duration - outro
    }

    /// 「片尾 = 剩余时长」按钮取值：`dur` 未知返回 nil（禁用）；否则 `min(600, max(0, dur - pos))`。
    static func outroRemain(dur: Double, pos: Double) -> Double? {
        guard dur > 0 else { return nil }
        return min(600, max(0, dur - pos))
    }

    /// 暂停恢复防忘回退：暂停 >10s 且 pos > 4s → 回退 2s（PlayerService.doResume）。
    static func resumePosition(pos: Double, pausedFor: Double) -> Double {
        if pausedFor > resumeRewindAfterPause && pos > resumeRewindMinPos {
            return max(0, pos - resumeRewindAmount)
        }
        return pos
    }

    /// 上一集：pos > 5s 先回到本集开头（返回 0 表示回本集开头；返回 nil 表示切上一集）。
    static func prevPosition(pos: Double) -> Double? {
        pos > prevRewindThreshold ? 0 : nil
    }

    /// 睡眠淡出时长：总时长 > 40s 时最后 20s 渐弱，否则直接暂停（PlayerService.doSleep）。
    static func sleepFadeSeconds(totalSeconds: Double) -> Double {
        totalSeconds > 40 ? 20 : 0
    }

    /// 淡出音量：remaining 为距定时的剩余秒数。
    static func fadeVolume(remaining: Double, fadeSeconds: Double) -> Float {
        guard fadeSeconds > 0 else { return 1 }
        if remaining >= fadeSeconds { return 1 }
        return Float(max(0, min(1, remaining / fadeSeconds)))
    }

    /// 下一集决策（M1.1 修复）：单集循环只对自动续播生效；用户手动点「下一集」应正常切到下一集。
    enum NextAction: Equatable {
        case play(Int)
        case stop
        case none
    }

    static func nextAction(queueIndex: Int, queueCount: Int, loop: LoopMode, automatic: Bool) -> NextAction {
        guard queueIndex >= 0, queueIndex < queueCount else { return .none }
        if automatic && loop == .one { return .play(queueIndex) }
        if queueIndex + 1 < queueCount { return .play(queueIndex + 1) }
        if automatic { return .stop }
        return .none
    }

    /// 睡眠定时「播完本集停止」用 -1 表示；分钟数转秒。
    static func sleepSeconds(minutes: Double) -> Double {
        minutes < 0 ? -1 : minutes * 60
    }

    /// 进度 LRU 裁剪：只保留 at 最大的 400 条。
    static func pruneProgress(_ map: [String: ProgressEntry], limit: Int = PlaybackPolicy.maxProgressEntries) -> [String: ProgressEntry] {
        guard map.count > limit else { return map }
        let sorted = map.sorted { $0.value.at > $1.value.at }
        var out: [String: ProgressEntry] = [:]
        for entry in sorted.prefix(limit) {
            out[entry.key] = entry.value
        }
        return out
    }

    /// 最近播放去重后置顶，最多 20 条。
    static func addRecent(_ list: [RecentEntry], entry: RecentEntry, limit: Int = 20) -> [RecentEntry] {
        var out = list.filter { $0.key != entry.key }
        out.insert(entry, at: 0)
        if out.count > limit { out = Array(out.prefix(limit)) }
        return out
    }

    /// 进度键：srcId|itemId。
    static func progressKey(srcId: String, itemId: String) -> String { "\(srcId)|\(itemId)" }

    /// 兜底查找：先精确 srcId|id，再按 "|id" 后缀（重建过来源也能续上，app.js:136-147）。
    static func lookupProgress(_ map: [String: ProgressEntry], srcId: String, itemId: String) -> ProgressEntry? {
        if let exact = map["\(srcId)|\(itemId)"] { return exact }
        let suffix = "|\(itemId)"
        let match = map.first { $0.key.hasSuffix(suffix) }
        return match?.value
    }
}
