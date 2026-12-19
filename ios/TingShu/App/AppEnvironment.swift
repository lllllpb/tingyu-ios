import Foundation
import Combine
import SwiftUI

/// 依赖组装入口：持久化、网络、缓存、代理、播放器、封面加载、导航与 Toast 中心。
@MainActor
final class AppEnvironment: ObservableObject {
    static let shared = AppEnvironment()

    let persistence: PersistenceStore
    let cache: AudioCacheManager
    let keychain: KeychainHelper
    let log: DiagnosticLog
    let resolver: MediaResolver
    let proxy: LocalCacheProxy
    let player: AudioPlayerController
    let store: AppStore
    let backup: BackupManager
    let covers: CoverLoader
    let chapterCache: BookChapterCache
    let library: LibraryService
    let toasts: ToastCenter
    let router: AppRouter

    private init() {
        let persistence = PersistenceStore(root: PersistenceStore.defaultRoot())
        let keychain = KeychainHelper(service: "com.minis.tingshu")
        let store = AppStore(persistence: persistence, keychain: keychain)
        let cache = AudioCacheManager(root: AudioCacheManager.defaultRoot())
        let log = DiagnosticLog()
        let quark = QuarkClient(log: log)
        let resolver = MediaResolver(quark: quark)
        let proxy = LocalCacheProxy(cache: cache, quark: quark, log: log)
        let sleepTimer = SleepTimerController()
        let player = AudioPlayerController(
            store: store,
            resolver: resolver,
            proxy: proxy,
            cache: cache,
            log: log,
            sleepTimer: sleepTimer
        )
        let backup = BackupManager(store: store)
        let covers = CoverLoader(cache: cache, log: log, supportRoot: persistence.root)
        let chapterCache = BookChapterCache(root: BookChapterCache.defaultRoot())
        let library = LibraryService(
            store: store,
            resolver: resolver,
            covers: covers,
            cache: cache,
            log: log,
            supportRoot: persistence.root,
            chapterCache: chapterCache
        )
        let toasts = ToastCenter()
        let router = AppRouter()

        self.persistence = persistence
        self.keychain = keychain
        self.store = store
        self.cache = cache
        self.log = log
        self.resolver = resolver
        self.proxy = proxy
        self.player = player
        self.backup = backup
        self.covers = covers
        self.chapterCache = chapterCache
        self.library = library
        covers.bookmarkProvider = { store.sources.compactMap { $0.type == .local ? $0.bookmark : nil } }
        // 播放时静默刮削得到封面 → 让 CoverLoader 下载并落盘缓存（M2.3）
        player.onCoverScraped = { [weak covers] coverURL in
            covers?.load(coverURL: coverURL)
        }
        self.toasts = toasts
        self.router = router

        cache.resetIfVersionChanged()
        let sanitized = cache.sanitizeCorruptAudio()
        log.append("启动 \(AppInfo.versionLine)" + (sanitized > 0 ? "（清理坏音频缓存 \(sanitized) 个）" : ""))

        // 播放器事件 → Toast（原版 window.onNativeEvent 的 toast 语义）
        player.onEvent = { [weak self] name, payload in
            guard let self else { return }
            switch name {
            case "error":
                let message = payload["msg"] as? String ?? "播放出错"
                Task { @MainActor in self.toasts.show(message) }
            case "outro":
                Task { @MainActor in self.toasts.show("已跳过片尾") }
            case "slept":
                Task { @MainActor in self.toasts.show("睡眠定时已到，已暂停") }
            default:
                break
            }
        }
        // 冷启动续听：只恢复上次队列/当前集/进度到状态与迷你条，不自动播放（点播放走现有 playIndex 续听）。
        player.restoreLastSession()
    }

    /// 清理本地代理条目（切源/退出播放时可选调用）。
    func shutdown() {
        player.stop()
        proxy.stop()
        log.append("引擎停止")
    }
}
