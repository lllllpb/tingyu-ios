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

    private let player = VLCMediaPlayer()
    private var pendingStartAt: Double = 0
    private var pendingAutoPlay = false
    private var pendingSpeed: Float = 1
    private var duration: Double = 0
    private var currentTimeValue: Double = 0
    private var playingFlag = false
    private var volume: Float = 1
    private var readyFired = false
    private var endedFired = false
    private var startApplied = false

    override init() {
        super.init()
        player.delegate = self
    }

    // MARK: - 状态

    var currentTime: Double { currentTimeValue }
    var isPlaying: Bool { playingFlag }
    var bufferedSeconds: Double { 0 }
    var rate: Float { pendingSpeed }

    private func mediaDurationSeconds() -> Double {
        guard let media = player.media else { return 0 }
        // VLCKit 的 VLCMedia.length 为 VLCTime（毫秒）
        let ms = Int64(media.length?.intValue ?? 0)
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
        media.addOption(":network-caching=1500")
        if url.isFileURL {
            media.addOption(":file-caching=1500")
        }
        player.media = media
        applyVolume()
        player.play()
        applySpeed()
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

    // MARK: - VLCMediaPlayerDelegate

    func mediaPlayerStateChanged(_ aNotification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch self.player.state {
            case .playing:
                self.playingFlag = true
                if !self.readyFired {
                    self.readyFired = true
                    self.duration = self.mediaDurationSeconds()
                    if self.pendingStartAt > 0 && !self.startApplied {
                        self.startApplied = true
                        self.player.time = VLCTime(int: Int32(self.pendingStartAt * 1000))
                    }
                    self.applySpeed()
                    if !self.pendingAutoPlay { self.player.pause() }
                    self.onReady?()
                }
            case .paused:
                self.playingFlag = false
            case .ended:
                self.playingFlag = false
                guard !self.endedFired else { return }
                self.endedFired = true
                self.onEnded?()
            case .error:
                self.playingFlag = false
                self.hasFailed = true
                self.onDiagnostic?("vlc.state=error")
                self.onError?("扩展格式解码失败")
            case .stopped:
                self.playingFlag = false
            default:
                break
            }
        }
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let ms = Int64(self.player.time?.intValue ?? 0)
            let seconds = max(0, Double(ms) / 1000.0)
            self.currentTimeValue = seconds
            if self.duration <= 0 {
                self.duration = self.mediaDurationSeconds()
            }
            self.playingFlag = self.player.isPlaying
            self.onTimeUpdate?(seconds, self.duration)
        }
    }
}
#endif
