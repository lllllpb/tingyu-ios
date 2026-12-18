import Foundation

/// 重试阶梯状态机（app.js:1185-1217 + Q.attempts 上限 6）。
struct RetryState: Equatable {
    var attempts: Int = 0
    var fastRetries: Int = 0
    var resolveRounds: Int = 0
    var proxyEnabled: Bool = false
}

enum RetryDecision: Equatable {
    case observe(local: Bool)
    case replay(ref: Bool)
    case reresolve(ref: Bool)
    case useProxy(ref: Bool)
    case giveUp(errorMessage: Bool)

    /// 诊断日志用的短名（不含关联值，便于 grep）。
    var logName: String {
        switch self {
        case .observe: return "observe"
        case .replay: return "replay"
        case .reresolve: return "reresolve"
        case .useProxy: return "useProxy"
        case .giveUp: return "giveUp"
        }
    }
}

enum RetryPolicy {
    static let observeDelay: TimeInterval = 1.6
    static let maxAttempts = 6
    static let maxFastRetries = 2
    /// 同一代播放内，错误去抖窗口（秒）。
    static let errorDebounceWindow: TimeInterval = 4

    /// 错误去抖判定：同代 4s 内的重复错误只认第一次；跨代（新一次 playIndex / 重建解析后）
    /// 立即放行，避免新失败被上一代去抖吞掉而卡在重试阶梯第一级。
    static func shouldDebounceError(lastErrorAt: Date, lastErrorGeneration: Int, generation: Int, now: Date) -> Bool {
        guard lastErrorGeneration == generation else { return false }
        return now.timeIntervalSince(lastErrorAt) < errorDebounceWindow
    }

    /// 一次 error 事件后的决策（先等 1.6s 观察是否已恢复播放）。
    static func decide(state: inout RetryState, isPlaying: Bool, isLocalSource: Bool) -> RetryDecision {
        if isPlaying { return .observe(local: isLocalSource) }
        if state.attempts >= maxAttempts { return .giveUp(errorMessage: true) }

        if state.fastRetries < maxFastRetries {
            state.fastRetries += 1
            state.attempts += 1
            return .replay(ref: state.proxyEnabled)
        }
        if state.resolveRounds == 0 {
            state.resolveRounds = 1
            state.attempts += 1
            return .reresolve(ref: state.proxyEnabled)
        }
        if state.resolveRounds == 1 && !isLocalSource {
            state.resolveRounds = 2
            state.proxyEnabled = true
            state.attempts += 1
            return .useProxy(ref: false)
        }
        return .giveUp(errorMessage: true)
    }
}
