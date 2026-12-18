import Foundation

#if canImport(MobileVLCKit)
import MobileVLCKit

/// 阶段 E：扩展格式按需兜底后端（MobileVLCKit，经 VLCKit SPM 引入）。
/// 只有 Apple 原生解码不了的格式（wma/asf/ogg/opus/ape/mkv/rm 及非 AAC/MP3 的 FLV）才实例化；
/// 原生格式与可解包的 FLV 继续走 `AVPlayerBackend`（硬解、人声倍速、AirPlay、零额外开销）。
/// 所有 delegate 回调统一派发主线程。
final class VLCPlayerBackend: NSObject, AudioBackend, VLCMediaPlayerDelegate {

    var onReady: (() -> Void)?
    var onEnded: (() -> Void)?
    var onError: ((String) -> Void)?
    var onTimeUpdate: ((Double, Double) -> Void)?
    var onDiagnostic: ((String) -> Void)?
    private(set) var hasFailed = false

    /// 回调线程读到的 `player.state` 先同步归类成枚举再派发主线程，
    /// 避免此前在 main.async 里二次读取 `player.state` 已变成 buffering/esAdded 而永远进不了 .playing。
    private enum StateKind {
        case playing, paused, buffering, opening, ended, error, stopped, other

        var label: String {
            switch self {
            case .playing: return "playing"
            case .paused: return "paused"
            case .buffering: return "buffering"
            case .opening: return "opening"
            case .ended: return "ended"
            case .error: return "error"
            case .stopped: return "stopped"
            case .other: return "other"
            }
        }
    }

    private let player = VLCMediaPlayer()
    private var pendingStartAt: Double = 0
    private var pendingAutoPlay = false
    private var pendingSpeed: Float = 1
    private(set) var duration: Double = 0
    private var currentTimeValue: Double = 0
    private var playingFlag = false
    private var volume: Float = 1
    private var readyFired = false
    private var endedFired = false
    private var startApplied = false
    /// 主动 stop()/deinit 后置 true：忽略随后迟到的 .stopped/.ended，避免误报错误或误触发自动下一集。
    private var userStopped = false
    private var startWatchdog: DispatchWorkItem?
    /// 起播看门狗：VLC 打开/缓冲阶段卡死（网络抖动、解码器初始化失败却无状态回调）时兜底报错，避免 UI 永远转圈。
    private static let startTimeout: TimeInterval = 20

    override init() {
        super.init()
        player.delegate = self
    }

    deinit {
        userStopped = true
        startWatchdog?.cancel()
        player.delegate = nil
        player.stop()
    }

    // MARK: - 状态

    var currentTime: Double { currentTimeValue }
    var isPlaying: Bool { playingFlag }
    var bufferedSeconds: Double { 0 }
    var rate: Float { pendingSpeed }

    private func mediaDurationSeconds() -> Double {
        guard let media = player.media else { return 0 }
        // VLCKit 的 VLCMedia.length 为 VLCTime（毫秒）
        let ms = Int64(media.length.intValue)
        return ms > 0 ? Double(ms) / 1000.0 : 0
    }

    private func applyVolume() {
        player.audio?.volume = Int32(max(0, min(1, volume)) * 100)
    }

    private func applySpeed() {
        player.rate = max(0.5, min(3.0, pendingSpeed))
    }

    // MARK: - AudioBackend

    func load(url: URL, startAt: Double, speed: Float, autoPlay: Bool) {
        userStopped = false
        hasFailed = false
        readyFired = false
        endedFired = false
        startApplied = false
        duration = 0
        currentTimeValue = max(0, startAt)
        pendingStartAt = max(0, startAt)
        pendingSpeed = max(0.5, min(3.0, speed))
        pendingAutoPlay = autoPlay
        playingFlag = false

        let media = VLCMedia(url: url)
        media.addOption(":no-video")
        // 阶段 E 提速：起播/缓冲缓存从 1500ms 降到 350ms，并关闭时钟抖动/同步等待
        media.addOption(":network-caching=350")
        media.addOption(":http-reconnect")
        media.addOption(":clock-jitter=0")
        media.addOption(":clock-synchro=0")
        if url.isFileURL {
            media.addOption(":file-caching=350")
        }
        armStartWatchdog()
        player.media = media
        applyVolume()
        player.play()
        applySpeed()
        onDiagnostic?("vlc.load source=\(url.isFileURL ? "local" : "remote") start=\(Int(pendingStartAt))s autoPlay=\(autoPlay)")
    }

    func play() {
        player.play()
        applySpeed()
    }

    func pause() {
        player.pause()
    }

    func seek(to seconds: Double) {
        let target = max(0, seconds)
        currentTimeValue = target
        player.time = VLCTime(int: Int32(target * 1000))
    }

    func stop() {
        userStopped = true
        startWatchdog?.cancel()
        startWatchdog = nil
        player.stop()
        player.media = nil
        playingFlag = false
    }

    func setSpeed(_ speed: Float) {
        pendingSpeed = max(0.5, min(3.0, speed))
        applySpeed()
    }

    func setVolume(_ volume: Float) {
        self.volume = max(0, min(1, volume))
        applyVolume()
    }

    // MARK: - 就绪 / 失败

    private func markReadyIfNeeded() {
        guard !readyFired, !hasFailed, !userStopped else { return }
        readyFired = true
        startWatchdog?.cancel()
        startWatchdog = nil
        if duration <= 0 { duration = mediaDurationSeconds() }
        if pendingStartAt > 0 && !startApplied {
            startApplied = true
            player.time = VLCTime(int: Int32(pendingStartAt * 1000))
        }
        applySpeed()
        if !pendingAutoPlay { player.pause() }
        onDiagnostic?("vlc.ready dur=\(String(format: "%.1f", duration))s")
        onReady?()
    }

    private func fail(_ message: String, diag: String) {
        guard !hasFailed else { return }
        hasFailed = true
        playingFlag = false
        startWatchdog?.cancel()
        startWatchdog = nil
        onDiagnostic?("vlc.fail \(diag)")
        onError?(message)
    }

    private func armStartWatchdog() {
        startWatchdog?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.readyFired, !self.hasFailed, !self.userStopped else { return }
            self.userStopped = true
            self.player.stop()
            self.player.media = nil
            self.fail("扩展格式起播超时", diag: "vlc.start_timeout after=\(Int(Self.startTimeout))s")
        }
        startWatchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.startTimeout, execute: work)
    }

    // MARK: - VLCMediaPlayerDelegate

    func mediaPlayerStateChanged(_ aNotification: Notification) {
        let kind: StateKind
        switch player.state {
        case .playing: kind = .playing
        case .paused: kind = .paused
        case .buffering: kind = .buffering
        case .opening: kind = .opening
        case .ended: kind = .ended
        case .error: kind = .error
        case .stopped: kind = .stopped
        default: kind = .other
        }
        let playingNow = player.isPlaying
        let timeMs = Int64(player.time.intValue)
        if Thread.isMainThread {
            handleState(kind, playingNow: playingNow, timeMs: timeMs)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.handleState(kind, playingNow: playingNow, timeMs: timeMs)
            }
        }
    }

    private func handleState(_ kind: StateKind, playingNow: Bool, timeMs: Int64) {
        onDiagnostic?("vlc.state=\(kind.label) isPlaying=\(playingNow) t=\(timeMs)ms ready=\(readyFired)")
        guard !userStopped else { return }
        switch kind {
        case .playing:
            playingFlag = true
            markReadyIfNeeded()
        case .paused:
            playingFlag = false
        case .buffering, .opening:
            playingFlag = playingNow
            if playingNow && timeMs > 0 { markReadyIfNeeded() }
        case .ended:
            playingFlag = false
            if !readyFired {
                fail("扩展格式无法播放（解码未开始）", diag: "vlc.ended_before_ready")
                return
            }
            guard !endedFired else { return }
            endedFired = true
            onEnded?()
        case .error:
            playingFlag = false
            fail("扩展格式解码失败", diag: "vlc.state=error")
        case .stopped:
            playingFlag = false
            if !readyFired {
                fail("扩展格式无法播放（VLC 已停止）", diag: "vlc.stopped_before_ready")
            }
        case .other:
            playingFlag = playingNow
            if playingNow && timeMs > 0 { markReadyIfNeeded() }
        }
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification) {
        let ms = Int64(player.time.intValue)
        let playingNow = player.isPlaying
        if Thread.isMainThread {
            handleTime(ms: ms, playingNow: playingNow)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.handleTime(ms: ms, playingNow: playingNow)
            }
        }
    }

    private func handleTime(ms: Int64, playingNow: Bool) {
        guard !userStopped, !hasFailed else { return }
        if !readyFired && playingNow && ms > 0 {
            markReadyIfNeeded()
        }
        let seconds = max(0, Double(ms) / 1000.0)
        currentTimeValue = seconds
        if duration <= 0 { duration = mediaDurationSeconds() }
        playingFlag = playingNow
        onTimeUpdate?(seconds, duration)
    }
}
#endif
