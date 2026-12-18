import Foundation
import AVFoundation

/// 播放后端协议：一期 `AVPlayerBackend`，二期 `SFBAudioEngine` 接入点（扩展格式）。
protocol AudioBackend: AnyObject {
    var onReady: (() -> Void)? { get set }
    var onEnded: (() -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }
    var onTimeUpdate: ((Double, Double) -> Void)? { get set }
    /// 阶段 A：脱敏诊断信息（错误 domain/code/underlying/errorLog），仅进日志不占 UI 文案。
    var onDiagnostic: ((String) -> Void)? { get set }
    /// 当前 item 是否已进入失败态（`.failed` / 播放中断）；失败后必须重建 AVPlayerItem。
    var hasFailed: Bool { get }

    var currentTime: Double { get }
    var duration: Double { get }
    var isPlaying: Bool { get }
    var bufferedSeconds: Double { get }
    var rate: Float { get }

    func load(url: URL, startAt: Double, speed: Float, autoPlay: Bool)
    func play()
    func pause()
    func seek(to seconds: Double)
    func stop()
    func setSpeed(_ speed: Float)
    func setVolume(_ volume: Float)
}

/// 扩展格式占位后端：一期不静默从列表剔除，而是给出明确提示。
final class UnsupportedFormatBackend: AudioBackend {
    let ext: String
    var onReady: (() -> Void)?
    var onEnded: (() -> Void)?
    var onError: ((String) -> Void)?
    var onTimeUpdate: ((Double, Double) -> Void)?
    var onDiagnostic: ((String) -> Void)?
    var hasFailed: Bool { false }

    var currentTime: Double { 0 }
    var duration: Double { 0 }
    var isPlaying: Bool { false }
    var bufferedSeconds: Double { 0 }
    var rate: Float { 1 }

    init(ext: String) {
        self.ext = ext
    }

    var message: String {
        ".\(ext) 为非 iOS 原生格式，已识别入库，播放需后续扩展解码器（可先转码为 m4b/mp3）。"
    }

    func load(url: URL, startAt: Double, speed: Float, autoPlay: Bool) {
        onError?(message)
    }

    func play() {}
    func pause() {}
    func seek(to seconds: Double) {}
    func stop() {}
    func setSpeed(_ speed: Float) {}
    func setVolume(_ volume: Float) {}
}

enum AudioBackendFactory {
    #if canImport(MobileVLCKit)
    /// 阶段 E 修复：扩展格式全应用共享 1 个 VLC 后端实例。
    /// libvlc 的 stop 是异步的，换集/重试时每次新建 `VLCMediaPlayer` 会在上一实例未停完时立刻 error
    ///（真机：首集能播，之后全部 opening→buffering→error 且无代理请求）。
    private static let sharedVLC = VLCPlayerBackend()
    #endif

    /// 阶段 E：原生格式 → AVPlayer；扩展格式 → 按需 VLCKit 兜底（未链接 VLCKit 时退回明确报错占位）。
    static func make(ext: String) -> AudioBackend {
        if AudioExt.isNativelyPlayable(ext) {
            return AVPlayerBackend()
        }
        #if canImport(MobileVLCKit)
        return sharedVLC
        #else
        return UnsupportedFormatBackend(ext: ext)
        #endif
    }
}

/// AVPlayer 后端：`AVPlayerItemDidPlayToEndTime` 是后台连播兜底的触发源。
final class AVPlayerBackend: NSObject, AudioBackend {
    var onReady: (() -> Void)?
    var onEnded: (() -> Void)?
    var onError: ((String) -> Void)?
    var onTimeUpdate: ((Double, Double) -> Void)?
    var onDiagnostic: ((String) -> Void)?
    private(set) var hasFailed = false

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?

    private var pendingStartAt: Double = 0
    private var pendingAutoPlay = false
    private var pendingSpeed: Float = 1
    private(set) var duration: Double = 0
    private(set) var bufferedSeconds: Double = 0
    private var readyFired = false
    /// M1.1：由 `timeControlStatus` KVO 维护——`.playing` 或 `.waitingToPlayAtSpecifiedRate` 都算「播放意图中」，
    /// 只有 `.paused` 才是真正暂停，避免刚 play() 或缓冲瞬间 UI 按钮闪烁、锁屏 rate 归 0。
    private var playingFlag = false

    override init() {
        super.init()
        player.automaticallyWaitsToMinimizeStalling = true
        player.allowsExternalPlayback = true
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self else { return }
            let seconds = time.seconds.isFinite ? time.seconds : 0
            self.refreshBuffered()
            self.onTimeUpdate?(seconds, self.duration)
        }
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new, .initial]) { [weak self] observed, _ in
            let active = observed.timeControlStatus == .playing || observed.timeControlStatus == .waitingToPlayAtSpecifiedRate
            DispatchQueue.main.async { self?.playingFlag = active }
        }
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeControlObservation?.invalidate()
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
    }

    // MARK: - 状态

    var currentTime: Double {
        let t = player.currentTime().seconds
        return t.isFinite ? t : 0
    }

    var isPlaying: Bool {
        playingFlag
    }

    var rate: Float {
        player.defaultRate
    }

    private func refreshBuffered() {
        guard let item = player.currentItem else { bufferedSeconds = 0; return }
        var end: Double = 0
        for value in item.loadedTimeRanges {
            let range = value.timeRangeValue
            let rangeEnd = (range.start.seconds + range.duration.seconds)
            if rangeEnd.isFinite && rangeEnd > end { end = rangeEnd }
        }
        bufferedSeconds = end
    }

    // MARK: - AudioBackend

    func load(url: URL, startAt: Double, speed: Float, autoPlay: Bool) {
        teardownObservers()
        pendingStartAt = max(0, startAt)
        pendingAutoPlay = autoPlay
        pendingSpeed = speed
        readyFired = false
        hasFailed = false
        duration = 0
        bufferedSeconds = 0

        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        // ADR-001 一期必做：人声倍速保护（0.8x–3.0x 不尖锐不发闷）
        item.audioTimePitchAlgorithm = .timeDomain
        statusObservation = item.observe(\.status, options: [.new, .initial]) { [weak self] item, _ in
            guard let self else { return }
            DispatchQueue.main.async {
                switch item.status {
                case .readyToPlay:
                    let d = item.duration.seconds
                    self.duration = d.isFinite ? d : 0
                    self.handleReady()
                case .failed:
                    self.hasFailed = true
                    let diag = DiagnosticFormat.describe(item.error)
                    let logLine = Self.errorLogSummary(item)
                    self.onDiagnostic?("item.failed \(diag) errorLog=\(logLine)")
                    self.onError?(item.error?.localizedDescription ?? "播放失败")
                default:
                    break
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            self?.onEnded?()
        }
        failObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            self?.hasFailed = true
            self?.onDiagnostic?("item.failedToPlayToEnd \(DiagnosticFormat.describe(error))")
            self?.onError?(error?.localizedDescription ?? "播放中断")
        }
        player.replaceCurrentItem(with: item)
    }

    private func handleReady() {
        if readyFired { return }
        readyFired = true
        if pendingStartAt > 0 {
            let target = CMTime(seconds: pendingStartAt, preferredTimescale: 600)
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                // seek 完成回调不保证主线程：切回主线程再改播放状态/回调上层
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.applySpeed()
                    if self.pendingAutoPlay { self.player.play() }
                    self.onReady?()
                }
            }
        } else {
            applySpeed()
            if pendingAutoPlay { player.play() }
            onReady?()
        }
    }

    private func applySpeed() {
        let speed = max(0.5, min(3.0, pendingSpeed))
        player.defaultRate = speed
        if player.timeControlStatus == .playing {
            player.rate = speed
        }
    }

    func play() {
        if player.timeControlStatus == .paused {
            applySpeed()
            player.play()
        }
    }

    func pause() {
        player.pause()
    }

    func seek(to seconds: Double) {
        let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        teardownObservers()
    }

    func setSpeed(_ speed: Float) {
        pendingSpeed = speed
        applySpeed()
    }

    func setVolume(_ volume: Float) {
        player.volume = max(0, min(1, volume))
    }

    /// AVPlayerItem.errorLog 末条事件摘要（statusCode / 域名 / 注释），不含敏感信息。
    static func errorLogSummary(_ item: AVPlayerItem) -> String {
        guard let last = item.errorLog()?.events.last else { return "none" }
        let domain = last.errorDomain ?? "-"
        let comment = (last.errorComment ?? "").replacingOccurrences(of: "\n", with: " ")
        return "\(domain):\(last.errorStatusCode) \(comment)"
    }

    private func teardownObservers() {
        statusObservation?.invalidate()
        statusObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        if let failObserver {
            NotificationCenter.default.removeObserver(failObserver)
            self.failObserver = nil
        }
    }
}
