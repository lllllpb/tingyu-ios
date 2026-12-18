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
}

enum RetryPolicy {
    static let observeDelay: TimeInterval = 1.6
    static let maxAttempts = 6
    static let maxFastRetries = 2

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
