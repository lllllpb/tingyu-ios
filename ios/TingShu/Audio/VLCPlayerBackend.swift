import Foundation

#if canImport(MobileVLCKit)
import MobileVLCKit

/// 阶段 E：扩展格式按需兜底后端（MobileVLCKit，经 VLCKit SPM 引入）。
/// 只有 Apple 原生解码不了的格式（wma/asf/ogg/opus/ape/mkv/rm 及非 AAC/MP3 的 FLV）才使用；
/// 原生格式与可解包的 FLV 继续走 `AVPlayerBackend`（硬解、人声倍速、AirPlay、零额外开销）。
/// 所有 delegate 回调统一派发主线程。
///
/// 稳定性修复（真机日志：首集能播、换集/重试全部 opening→buffering→error 且无 proxy.req）：
/// - 全应用共享 1 个 `VLCMediaPlayer`（由 `AudioBackendFactory` 持有），不再每次换集 new 实例；
/// - libvlc 的 `stop()` 是异步的，同一瞬间 stop 旧媒体再挂新 media 会直接 error；
///   换集时 `stop()` 后轮询 `player.state == .stopped`（40ms 间隔，上限 1.5s）再挂新 media 并 play；
/// - 等待/挂着新媒体但尚未收到首个非 stopped 状态期间置 `attaching`，状态/时间回调只记日志；
/// - 起播看门狗从真正 attach 完开始计时；`stop()` 不置 `media = nil`，deinit 不销毁播放器。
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

    /// 首次 load 才创建（共享实例在未播放扩展格式前不建 VLC 内核）。
    private var player: VLCMediaPlayer?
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
    /// 主动 stop() 后置 true：忽略随后迟到的 .stopped/.ended，避免误报错误或误触发自动下一集。
    private var userStopped = false
    private var startWatchdog: DispatchWorkItem?
    /// 起播看门狗：VLC 打开/缓冲阶段卡死（网络抖动、解码器初始化失败却无状态回调）时兜底报错，避免 UI 永远转圈。
    private static let startTimeout: TimeInterval = 20

    /// 停止等待上限（libvlc stop 异步；超过上限按已停止处理继续挂新媒体，避免永久卡死）。
    private static let stopWaitTimeout: TimeInterval = 1.5
    private static let stopPollInterval: TimeInterval = 0.04

    /// 正在 stop→attach 等待，或刚 attach 尚未收到新媒体的首个非 stopped 状态。
    private var attaching = false
    /// 新一轮 media 已挂上（用于区分「等待 stop 完成」与「已 attach 等首个状态」）。
    private var mediaAttached = false
    /// 每轮 load/stop 递增；回调在到达时捕获，主线程处理时比对，旧媒体的迟到回调直接丢弃。
    private var attachGeneration = 0
    private let generationLock = NSLock()

    override init() {
        super.init()
    }

    deinit {
        // 共享实例随进程存活：deinit 不 stop、不销毁播放器实例（仅清理看门狗）
        startWatchdog?.cancel()
    }

    // MARK: - 状态

    var currentTime: Double { currentTimeValue }
    var isPlaying: Bool { playingFlag }
    var bufferedSeconds: Double { 0 }
    var rate: Float { pendingSpeed }

    private func currentGeneration() -> Int {
        generationLock.lock()
        defer { generationLock.unlock() }
        return attachGeneration
    }

    @discardableResult
    private func bumpGeneration() -> Int {
        generationLock.lock()
        defer { generationLock.unlock() }
        attachGeneration += 1
        return attachGeneration
    }

    private func ensurePlayer() -> VLCMediaPlayer {
        if let player { return player }
        let created = VLCMediaPlayer()
        created.delegate = self
        player = created
        return created
    }

    private func mediaDurationSeconds(_ player: VLCMediaPlayer) -> Double {
        guard let media = player.media else { return 0 }
        // VLCKit 的 VLCMedia.length 为 VLCTime（毫秒）
        let ms = Int64(media.length.intValue)
        return ms > 0 ? Double(ms) / 1000.0 : 0
    }

    private func applyVolume(_ player: VLCMediaPlayer) {
        player.audio?.volume = Int32(max(0, min(1, volume)) * 100)
    }

    private func applySpeed(_ player: VLCMediaPlayer) {
        player.rate = max(0.5, min(3.0, pendingSpeed))
    }

    private func stateLabel(_ state: VLCMediaPlayerState) -> String {
        switch state {
        case .playing: return "playing"
        case .paused: return "paused"
        case .buffering: return "buffering"
        case .opening: return "opening"
        case .ended: return "ended"
        case .error: return "error"
        case .stopped: return "stopped"
        default: return "other"
        }
    }

    /// 日志用地址摘要：本地只标 local；远程只留 host:port 与 `/s/<token 前 6 位>`（不含完整 token / 查询串）。
    private func urlLabel(_ url: URL) -> String {
        if url.isFileURL { return "local" }
        let host = url.host.map { "\($0):\(url.port ?? 0)" } ?? "-"
        let parts = url.path.split(separator: "/")
        if parts.count >= 2, parts[0] == "s" {
            return "\(host)/s/\(String(parts[1].prefix(6)))"
        }
        return host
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
        startWatchdog?.cancel()
        startWatchdog = nil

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

        let p = ensurePlayer()
        let gen = bumpGeneration()
        attaching = true
        mediaAttached = false
        onDiagnostic?("vlc.load source=\(url.isFileURL ? "local" : "remote") url=\(urlLabel(url)) start=\(Int(pendingStartAt))s autoPlay=\(autoPlay) state=\(stateLabel(p.state))")

        if p.state == .stopped {
            attach(media: media, player: p, gen: gen)
        } else {
            p.stop()
            waitUntilStopped(player: p, media: media, gen: gen, deadline: Date().addingTimeInterval(Self.stopWaitTimeout))
        }
    }

    private func waitUntilStopped(player p: VLCMediaPlayer, media: VLCMedia, gen: Int, deadline: Date) {
        guard gen == currentGeneration(), !userStopped else {
            if gen == currentGeneration() { attaching = false }
            return
        }
        if p.state == .stopped || Date() >= deadline {
            if p.state != .stopped {
                onDiagnostic?("vlc.stop_wait_timeout state=\(stateLabel(p.state)) → 继续 attach")
            }
            attach(media: media, player: p, gen: gen)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.stopPollInterval) { [weak self] in
            self?.waitUntilStopped(player: p, media: media, gen: gen, deadline: deadline)
        }
    }

    /// 真正挂新媒体并起播；看门狗从这里才开始计时。
    private func attach(media: VLCMedia, player p: VLCMediaPlayer, gen: Int) {
        guard gen == currentGeneration(), !userStopped else { return }
        mediaAttached = true
        p.media = media
        applyVolume(p)
        armStartWatchdog()
        p.play()
        applySpeed(p)
        onDiagnostic?("vlc.attach state=\(stateLabel(p.state))")
    }

    func play() {
        player?.play()
        if let player { applySpeed(player) }
    }

    func pause() {
        player?.pause()
    }

    func seek(to seconds: Double) {
        let target = max(0, seconds)
        currentTimeValue = target
        player?.time = VLCTime(int: Int32(target * 1000))
    }

    func stop() {
        userStopped = true
        startWatchdog?.cancel()
        startWatchdog = nil
        attaching = false
        mediaAttached = false
        bumpGeneration()
        // 不置 media = nil：保持同一 VLCMediaPlayer，下一次 load 轮询到 .stopped 后再挂新媒体
        player?.stop()
        playingFlag = false
    }

    func setSpeed(_ speed: Float) {
        pendingSpeed = max(0.5, min(3.0, speed))
        if let player { applySpeed(player) }
    }

    func setVolume(_ volume: Float) {
        self.volume = max(0, min(1, volume))
        if let player { applyVolume(player) }
    }

    // MARK: - 就绪 / 失败

    private func markReadyIfNeeded() {
        guard !readyFired, !hasFailed, !userStopped, !attaching, let player else { return }
        readyFired = true
        startWatchdog?.cancel()
        startWatchdog = nil
        if duration <= 0 { duration = mediaDurationSeconds(player) }
        if pendingStartAt > 0 && !startApplied {
            startApplied = true
            player.time = VLCTime(int: Int32(pendingStartAt * 1000))
        }
        applySpeed(player)
        if !pendingAutoPlay { player.pause() }
        onDiagnostic?("vlc.ready dur=\(String(format: "%.1f", duration))s")
        onReady?()
    }

    private func fail(_ message: String, diag: String) {
        guard !hasFailed else { return }
        hasFailed = true
        playingFlag = false
        attaching = false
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
            self.attaching = false
            self.player?.stop()
            self.fail("扩展格式起播超时", diag: "vlc.start_timeout after=\(Int(Self.startTimeout))s")
        }
        startWatchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.startTimeout, execute: work)
    }

    // MARK: - VLCMediaPlayerDelegate

    func mediaPlayerStateChanged(_ aNotification: Notification) {
        guard let player else { return }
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
        let gen = currentGeneration()
        if Thread.isMainThread {
            handleState(kind, playingNow: playingNow, timeMs: timeMs, gen: gen)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.handleState(kind, playingNow: playingNow, timeMs: timeMs, gen: gen)
            }
        }
    }

    private func handleState(_ kind: StateKind, playingNow: Bool, timeMs: Int64, gen: Int) {
        guard gen == currentGeneration() else { return }
        onDiagnostic?("vlc.state=\(kind.label) isPlaying=\(playingNow) t=\(timeMs)ms ready=\(readyFired)\(attaching ? " attaching" : "")")
        if attaching {
            // 等待 stop 完成期间（以及刚挂新媒体尚未起状态时）只记日志：不判错、不置态。
            guard mediaAttached, kind != .stopped else { return }
            attaching = false
        }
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
        guard let player else { return }
        let ms = Int64(player.time.intValue)
        let playingNow = player.isPlaying
        let gen = currentGeneration()
        if Thread.isMainThread {
            handleTime(ms: ms, playingNow: playingNow, gen: gen)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.handleTime(ms: ms, playingNow: playingNow, gen: gen)
            }
        }
    }

    private func handleTime(ms: Int64, playingNow: Bool, gen: Int) {
        guard gen == currentGeneration() else { return }
        if attaching {
            onDiagnostic?("vlc.time attaching isPlaying=\(playingNow) t=\(ms)ms")
            return
        }
        guard !userStopped, !hasFailed, let player else { return }
        if !readyFired && playingNow && ms > 0 {
            markReadyIfNeeded()
        }
        let seconds = max(0, Double(ms) / 1000.0)
        currentTimeValue = seconds
        if duration <= 0 { duration = mediaDurationSeconds(player) }
        playingFlag = playingNow
        onTimeUpdate?(seconds, duration)
    }
}
#endif
