import Foundation
import AVFoundation
import MediaPlayer
import UIKit
import Combine

/// 播放控制器：AVPlayer 后端 + 本地代理 + 队列/进度/片头片尾/重试/睡眠/锁屏 全部行为不变量。
@MainActor
final class AudioPlayerController: NSObject, ObservableObject {

    @Published private(set) var state = PlayerState()
    /// 高频播放时钟（pos/dur/buf）：单独发布、≤2Hz，避免整页失效。
    let clock: PlaybackClock
    /// 冷启动续听恢复后尚未真正起播：flushProgress 跳过，避免把恢复值当播放进度回写。
    private var restoredOnly = false
    @Published private(set) var isBuffering = false
    @Published private(set) var currentSource: Source?
    @Published private(set) var queue: [MediaItem] = []
    @Published private(set) var queueIndex: Int = -1
    /// 播放列表排序模式（综合=原队列）；切换只重排队列，不打断当前播放。
    @Published private(set) var queueSortMode: PlaylistSortMode = .original
    /// 原始队列备份（综合排序与重排基准）。
    private var originalQueue: [MediaItem] = []
    @Published private(set) var folderName: String = ""
    @Published private(set) var currentDirId: String = ""
    @Published private(set) var currentDirPath: String = ""
    @Published private(set) var lastErrorMessage: String?

    /// 事件流（供 UI 弹出 toast / 刷新）：started / ended / outro / track / slept / error / needresume
    var onEvent: ((String, [String: Any]) -> Void)?

    private let store: AppStore
    private let resolver: MediaResolver
    private let proxy: LocalCacheProxy
    private let cache: AudioCacheManager
    private let log: DiagnosticLog
    let sleepTimer: SleepTimerController

    private var backend: AudioBackend?
    private var backendToken = UUID()
    private var currentItem: MediaItem?
    private var currentResolved: ResolvedMedia?
    private var currentLocalURL: URL?
    /// 阶段 E：当前播放是否来自 FLV 解包后的 AVPlayer；失败时直接回落 VLC（原始代理/本地文件），不进重试阶梯
    private var remuxFallbackURL: URL?
    private var remuxFallbackKey: String?

    private var retryState = RetryState()
    private var retryTask: Task<Void, Never>?
    /// 起播即预取下一集：同 generation 只触发一次，避免重复预取
    private var preloadGeneration = -1
    private var outroArmed = false
    private var userPaused = false
    private var pausedBySystem = false
    private var pauseStartedAt: Date?
    private var playGeneration = 0
    private var lastErrorAt: Date = .distantPast
    private var lastErrorGeneration: Int = -1
    private var lastProgressWrite: Date = .distantPast
    private var speed: Float = 1
    private var sleepFadeActive = false
    private var remoteConfigured = false
    private var audioSessionConfigured = false
    private var audioObservers: [NSObjectProtocol] = []
    /// 本地文件夹 security-scoped 访问：播放期间持有，切歌 / stop 时释放（M1.1）
    private var localScopedURL: URL?
    private var localScopedActive = false
    /// 锁屏切集 / 重试时「解析 + 起播准备」的后台任务保活（M2.3）
    private var resolveBgTask: UIBackgroundTaskIdentifier = .invalid
    private var resolveBgGeneration = 0
    /// 播放时自动补封面已尝试的专辑（srcId|dirId 去重，M2.3）
    private var coverScrapeAttempted: Set<String> = []
    /// 静默刮削得到封面后通知封面加载器缓存（由 AppEnvironment 注入）
    var onCoverScraped: (@MainActor (String) -> Void)?

    init(store: AppStore, resolver: MediaResolver, proxy: LocalCacheProxy, cache: AudioCacheManager, log: DiagnosticLog, sleepTimer: SleepTimerController) {
        self.store = store
        self.resolver = resolver
        self.proxy = proxy
        self.cache = cache
        self.log = log
        self.sleepTimer = sleepTimer
        self.clock = PlaybackClock()
        super.init()
        self.speed = Float(max(0.5, min(3.0, store.settings.speed)))
        self.state.speed = Double(self.speed)
        sleepTimer.onTick = { [weak self] remaining, fadeSeconds in
            Task { @MainActor in
                self?.applySleepFade(remaining: remaining, fadeSeconds: fadeSeconds)
            }
        }
        sleepTimer.onExpire = { [weak self] in
            Task { @MainActor in
                self?.handleSleepExpired()
            }
        }
    }

    deinit {
        for observer in audioObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        // 兜底释放本地文件夹 security-scoped 访问（正常路径在 stop()/playIndex() 释放）
        if localScopedActive { localScopedURL?.stopAccessingSecurityScopedResource() }
    }

    // MARK: - 音频会话 / 远程控制

    func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback || session.mode != .spokenAudio {
            do {
                try session.setCategory(.playback, mode: .spokenAudio, options: [])
            } catch {
                log.append("音频会话配置失败: \(error.localizedDescription)")
            }
        }
        // 通知只注册一次（切多次专辑不会叠加回调），且统一投递到主队列（M1.1）
        if !audioSessionConfigured {
            audioSessionConfigured = true
            let center = NotificationCenter.default
            audioObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                Task { @MainActor in self?.handleInterruption(note) }
            })
            audioObservers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
                Task { @MainActor in self?.handleRouteChange(note) }
            })
        }
        do {
            try session.setActive(true)
        } catch {
            log.append("音频会话激活失败: \(error.localizedDescription)")
        }
    }

    // MARK: - 本地文件夹 security-scoped 访问（M1.1）

    private func beginLocalAccess(source: Source) {
        guard let bookmark = source.bookmark, let resolved = LocalFolderClient.resolveBookmark(bookmark) else { return }
        let url = resolved.url
        let started = url.startAccessingSecurityScopedResource()
        endLocalAccess()
        localScopedURL = url
        localScopedActive = started
        if resolved.stale, let fresh = LocalFolderClient.makeBookmark(for: url) {
            var updated = source
            updated.bookmark = fresh
            store.updateSource(updated)
        }
    }

    private func endLocalAccess() {
        if localScopedActive { localScopedURL?.stopAccessingSecurityScopedResource() }
        localScopedURL = nil
        localScopedActive = false
    }

    func setupRemoteCommands() {
        guard !remoteConfigured else { return }
        remoteConfigured = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.skipForwardCommand.isEnabled = true
        center.skipBackwardCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: store.settings.stepForward)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: store.settings.stepBack)]
        center.skipForwardCommand.addTarget { [weak self] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 30
            Task { @MainActor in self?.skip(by: interval) }
            return .success
        }
        center.skipBackwardCommand.addTarget { [weak self] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 15
            Task { @MainActor in self?.skip(by: -interval) }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: positionEvent.positionTime) }
            return .success
        }
    }

    func refreshRemoteSkipIntervals() {
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: store.settings.stepForward)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: store.settings.stepBack)]
    }

    // MARK: - 播放队列

    /// 开始播放某个目录内的音频队列（队列 = 当前目录全部音频，与搜索无关）。
    /// 下标以传入的 `items` 为准；`startItemId` 存在时优先按 id 定位（乱序/混杂目录/封面图也播不错集）。
    func startQueue(items: [MediaItem], index: Int, startItemId: String? = nil, source: Source, folder: String, dirId: String, dirPath: String) {
        guard let resolved = MediaSorter.queueStart(items: items, index: index, startItemId: startItemId) else { return }
        let playable = resolved.queue
        let startIndex = resolved.start
        configureAudioSession()
        setupRemoteCommands()
        queue = playable
        originalQueue = playable
        queueSortMode = .original
        currentSource = source
        folderName = folder
        currentDirId = dirId.isEmpty ? source.id : dirId
        currentDirPath = dirPath
        playIndex(startIndex)
        persistQueueSnapshot()
    }

    /// 切换播放列表排序：只重排队列、按 id+name 重定位当前条目并同步快照，
    /// 不调用 playIndex，当前集/进度/播放状态保持不变。
    func setQueueSortMode(_ mode: PlaylistSortMode) {
        guard mode != queueSortMode else { return }
        if originalQueue.count != queue.count { originalQueue = queue }
        let current = (queueIndex >= 0 && queueIndex < queue.count) ? queue[queueIndex] : nil
        let reordered = MediaSorter.sortPlaylist(originalQueue, mode: mode)
        queueSortMode = mode
        queue = reordered
        if let current, let idx = MediaSorter.indexOfCurrent(reordered, current: current) {
            queueIndex = idx
        }
        log.append("queue.sort mode=\(mode.rawValue) idx=\(queueIndex + 1)/\(queue.count)")
        persistQueueSnapshot()
    }

    /// `seekTo`：书签回跳等场景直接指定起播位置（跳过续听判定）。
    func playIndex(_ index: Int, forceIntro: Bool = false, seekTo: Double? = nil) {
        guard index >= 0, index < queue.count, let source = currentSource else { return }
        // 冷启动 restoreLastSession 后从迷你条 / 全屏播放器 / 当前书详情主按钮直接起播不经过 startQueue，
        // 必须在 playIndex 入口保证 .playback 会话激活与锁屏远程控制注册，否则退后台会被系统静音挂起。
        configureAudioSession()
        setupRemoteCommands()
        flushProgress()
        restoredOnly = false
        endLocalAccess()
        queueIndex = index
        let item = queue[index]
        currentItem = item
        remuxFallbackURL = nil
        remuxFallbackKey = nil

        retryTask?.cancel()
        retryTask = nil
        retryState = RetryState()
        lastErrorAt = .distantPast
        playGeneration += 1
        let generation = playGeneration

        let ab = store.abConfig(srcId: source.id, folder: folderName)
        let saved = store.progress(srcId: source.id, itemId: item.id)
        var startPos = PlaybackPolicy.startPosition(
            forceIntro: forceIntro,
            savedT: saved?.t ?? 0,
            savedD: saved?.d ?? 0,
            finished: saved?.finished ?? false,
            intro: ab.intro
        )
        if let seekTo { startPos = max(0, seekTo) }

        state.title = item.name
        state.sub = folderName
        state.speed = Double(speed)
        state.outro = ab.outro
        state.err = ""
        state.ready = false
        state.playing = false
        state.prep = true
        clock.reset(pos: startPos, dur: 0, bufMs: 0)
        isBuffering = true
        lastErrorMessage = nil
        outroArmed = false
        userPaused = false
        pauseStartedAt = nil

        log.append("playIndex \(index + 1)/\(queue.count): \(item.name) start=\(String(format: "%.1f", startPos))s")

        persistQueueSnapshot()
        store.addRecent(item: item, srcId: source.id, srcName: source.name, folder: folderName, dirId: currentDirId, dirPath: currentDirPath)
        updateNowPlaying()
        // APK ensureCover：未刮过的专辑在播放时静默补一次封面，不阻塞起播
        ensureCoverIfNeeded(source: source)

        Task { [weak self] in
            await self?.resolveAndPlay(item: item, source: source, startPos: startPos, generation: generation)
        }
        // 阶段 E 提速：不等 ready，起播即后台预取/预解包下一集（同 generation 去重）
        preloadNext()
    }

    /// 阶段 E 三层播放路径：
    /// ① 原生格式 → 直接 `AVPlayerBackend`（本地文件 / 代理 URL）；
    /// ② `flv/f4a/f4v` → 缓存到磁盘 + `FLVAudioRemuxer` 解包成 `.remux.aac|mp3` 再走原生 `AVPlayerBackend`；
    /// ③ 其它扩展格式 / 解包失败 / 缓存超时 → `VLCPlayerBackend` 兜底（播代理 URL 或本地文件）。
    private func resolveAndPlay(item: MediaItem, source: Source, startPos: Double, generation: Int) async {
        beginResolveBackgroundTask(generation: generation)
        defer { endResolveBackgroundTask(for: generation) }
        let ext = item.ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let key = AudioCacheManager.cacheKey(title: item.name, sub: folderName)
        do {
            let resolved = try await resolver.resolve(source: source, item: item)
            guard generation == playGeneration else { return }
            currentResolved = resolved

            if resolved.isLocal {
                // 真机：iCloud Drive / 外部目录必须先开启 security-scoped 访问，并持有到切歌 / stop()
                if source.type == .local {
                    beginLocalAccess(source: source)
                }
                let localURL = URL(fileURLWithPath: item.path)
                guard generation == playGeneration else { return }
                currentLocalURL = localURL
                if AudioExt.isFLVRemuxable(ext) {
                    if let remuxed = await remuxLocalFLV(localURL: localURL, key: key, generation: generation) {
                        currentLocalURL = remuxed
                        loadBackend(item: item, url: remuxed, startPos: startPos, generation: generation, backend: AVPlayerBackend(), remuxFallbackURL: localURL, remuxFallbackKey: key)
                        return
                    }
                    guard generation == playGeneration else { return }
                    log.append("flv.remux fallback → VLC local ext=\(ext)")
                }
                loadBackend(item: item, url: localURL, startPos: startPos, generation: generation)
                return
            }

            let ref = makeResolveRef(source: source, item: item)
            let registration = try proxy.register(
                url: resolved.url,
                headers: resolved.headers,
                title: item.name,
                sub: folderName,
                ext: item.ext,
                ref: ref
            )
            guard let proxyURL = URL(string: registration.url) else {
                throw CacheSessionError.noData
            }
            guard generation == playGeneration else { return }
            currentLocalURL = proxyURL

            if AudioExt.isFLVRemuxable(ext) {
                if let remuxed = await remuxRemoteFLV(item: item, resolved: resolved, ref: ref, key: key, generation: generation) {
                    guard generation == playGeneration else { return }
                    currentLocalURL = remuxed
                    loadBackend(item: item, url: remuxed, startPos: startPos, generation: generation, backend: AVPlayerBackend(), remuxFallbackURL: proxyURL, remuxFallbackKey: key)
                    return
                }
                guard generation == playGeneration else { return }
                log.append("flv.remux fallback → VLC proxy ext=\(ext)")
            }
            loadBackend(item: item, url: proxyURL, startPos: startPos, generation: generation)
        } catch {
            guard generation == playGeneration else { return }
            let message = error.localizedDescription
            state.prep = false
            log.append("resolve 失败: \(message)")
            // 切集时上一集的 backend 仍挂着：不摘掉的话 replay() 会当作「原地重播」继续播旧集，
            // 重试阶梯永远不会重新 resolve（日志里只有 pause pos=… 与「重试：原地重播」，无第二次 resolve）。
            if backend != nil {
                backendToken = UUID()
                backend?.stop()
                backend = nil
            }
            // 阶段 A：解析失败同样进入重试阶梯（不能只写 UI 状态后卡死）
            handleFailure(message, generation: generation)
        }
    }

    // MARK: - FLV 解包（阶段 E）

    /// 阶段 E 提速：当前集 FLV 解包只快速等 1.2 秒，超时立即回落 VLC 边下边播（不再傻等整集转圈）
    private static let remuxFastWaitTimeout: TimeInterval = 1.2
    /// 预取下一集不着急，允许后台下完并预解包，连播切集 0ms
    private static let remuxPreloadTimeout: TimeInterval = 45

    /// 本地 FLV 直接解包成 `.remux.aac|mp3`（写缓存目录，供原生 AVPlayer 播放）。
    private func remuxLocalFLV(localURL: URL, key: String, generation: Int) async -> URL? {
        let outputDir = cache.audioDir
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try FLVAudioRemuxer.remuxFile(input: localURL, outputDir: outputDir, baseName: key)
            }.value
            guard generation == playGeneration else { return nil }
            log.append("flv.remux ok key=\(key.prefix(8)) ext=\(result.ext) → AVPlayer")
            return result.url
        } catch {
            log.append("flv.remux local failed key=\(key.prefix(8)) reason=\(error)")
            return nil
        }
    }

    /// 已完成缓存的 `.dat` + `.size` → 解包伴随文件；未缓存完整返回 nil。
    private func remuxFromCache(key: String, generation: Int) async -> URL? {
        let input = cache.audioFile(key: key)
        let expected = cache.savedSize(key: key)
        let actual = cache.cachedAudioSize(key: key)
        guard expected > 0, actual >= expected else { return nil }
        if let existing = existingRemuxFile(key: key) {
            return existing
        }
        let outputDir = cache.audioDir
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try FLVAudioRemuxer.remuxFile(input: input, outputDir: outputDir, baseName: key)
            }.value
            guard generation == playGeneration else { return nil }
            log.append("flv.remux ok key=\(key.prefix(8)) ext=\(result.ext) → AVPlayer")
            return result.url
        } catch {
            log.append("flv.remux failed key=\(key.prefix(8)) reason=\(error)")
            return nil
        }
    }

    /// 已有解包伴随文件（上次播放 / preload 预解包）直接复用，避免重复解析。
    private func existingRemuxFile(key: String) -> URL? {
        for ext in ["aac", "mp3"] {
            let url = cache.remuxFile(key: key, ext: ext)
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? NSNumber, size.int64Value > 0 {
                return url
            }
        }
        return nil
    }

    private func remuxRemoteFLV(
        item: MediaItem,
        resolved: ResolvedMedia,
        ref: ResolveRef,
        key: String,
        generation: Int
    ) async -> URL? {
        if let cached = await remuxFromCache(key: key, generation: generation) {
            return cached
        }
        let done = await proxy.warmAndWait(
            title: item.name,
            sub: folderName,
            url: resolved.url,
            headers: resolved.headers,
            ext: item.ext,
            ref: ref,
            timeout: Self.remuxFastWaitTimeout
        )
        guard generation == playGeneration else { return nil }
        guard done else {
            log.append("flv.remux cache_timeout key=\(key.prefix(8)) → VLC")
            return nil
        }
        return await remuxFromCache(key: key, generation: generation)
    }

    // MARK: - 后台解析保活 / 静默补封面（M2.3）

    /// 锁屏下自动切集 / 重试时用后台任务护航网络解析与起播准备；正常结束、异常/取消或系统过期回调都成对收尾。
    private func beginResolveBackgroundTask(generation: Int) {
        endResolveBackgroundTask()
        resolveBgGeneration = generation
        resolveBgTask = UIApplication.shared.beginBackgroundTask(withName: "tingshu.resolve") { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.resolveBgGeneration == generation else { return }
                self.endResolveBackgroundTask()
            }
        }
    }

    private func endResolveBackgroundTask(for generation: Int? = nil) {
        if let generation, resolveBgGeneration != generation { return }
        guard resolveBgTask != .invalid else { return }
        let id = resolveBgTask
        resolveBgTask = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }

    /// 对应 APK `ensureCover`：当前专辑无刮削记录且标题非空时静默刮一次；拿到封面才写记录（不覆盖已有记录）。
    /// 直接播放分卷子目录且未命中已有 volumeBook 时，使用解析后的父书名（如 我的26岁女房客）而非 1-400。
    private func ensureCoverIfNeeded(source: Source) {
        guard !folderName.isEmpty else { return }
        let folderKey = currentDirId.isEmpty ? source.id : currentDirId
        guard store.albumMeta(srcId: source.id, folderId: folderKey) == nil else { return }
        let attemptKey = "\(source.id)|\(folderKey)"
        guard !coverScrapeAttempted.contains(attemptKey) else { return }
        coverScrapeAttempted.insert(attemptKey)
        let rawFolder = folderName
        let path = currentDirPath
        let folder = LibraryScanner.isVolumeOrContainerName(rawFolder)
            ? LibraryScanner.effectiveBookName(folderName: rawFolder, dirPath: path)
            : rawFolder
        let srcName = source.name
        let srcId = source.id
        let cleaned = ScrapeNaming.cleanBookTitle(folder)
        let synthetic = Book(
            sourceId: srcId,
            dirId: folderKey == srcId ? "" : folderKey,
            dirPath: path,
            folderName: folder,
            title: cleaned
        )
        Task { [weak self] in
            guard let self else { return }
            let scraper = CoverScraper()
            let outcome = await scraper.scrape(book: synthetic)
            let cover = outcome.coverURL
            guard !cover.isEmpty else { return }
            // 异步期间可能已被手动刮削 / 批量刮削写入：已有记录则不覆盖
            guard self.store.albumMeta(srcId: srcId, folderId: folderKey) == nil else { return }
            var record = AlbumMeta(srcId: srcId, srcName: srcName, id: folderKey, path: path, name: folder)
            record.title = ScrapeNaming.cleanBookTitle(outcome.title?.isEmpty == false ? (outcome.title ?? cleaned) : cleaned)
            if let a = outcome.author, !a.isEmpty { record.author = a }
            if let n = outcome.narrator, !n.isEmpty { record.narrator = n }
            if let d = outcome.desc, !d.isEmpty { record.desc = d }
            if let c = outcome.category, !c.isEmpty { record.category = c }
            if let m = outcome.metaSource, !m.isEmpty { record.metaSource = m }
            if let tags = outcome.tags, !tags.isEmpty { record.tags = tags }
            if let finished = outcome.isFinished { record.isFinished = finished }
            if let u = outcome.url, !u.isEmpty { record.url = u }
            record.cover = cover
            record.coverFrom = outcome.coverSource.rawValue
            record.failed = false
            record.at = Date().timeIntervalSince1970 * 1000
            self.store.setAlbumMeta(record, srcId: srcId, folderId: folderKey)
            self.onCoverScraped?(cover)
            self.updateNowPlaying()
        }
    }

    private func makeResolveRef(source: Source, item: MediaItem) -> ResolveRef {
        switch source.type {
        case .quark:
            return .quark(fid: item.id, cookie: source.cookie ?? "")
        case .webdav:
            let base = Source.normalizeWebDAVBase(source.base ?? "")
            return .webdav(base: base, user: source.user ?? "", pass: source.pass ?? "", path: item.path.isEmpty ? item.id : item.path)
        case .local:
            return ResolveRef.none
        }
    }

    private func loadBackend(item: MediaItem, url: URL, startPos: Double, generation: Int, backend backendOverride: AudioBackend? = nil, remuxFallbackURL: URL? = nil, remuxFallbackKey: String? = nil) {
        let token = UUID()
        backendToken = token
        backend?.stop()
        self.remuxFallbackURL = remuxFallbackURL
        self.remuxFallbackKey = remuxFallbackKey

        let b = backendOverride ?? AudioBackendFactory.make(ext: item.ext)
        b.onReady = { [weak self] in
            Task { @MainActor in self?.handleReady(token: token, generation: generation) }
        }
        b.onEnded = { [weak self] in
            Task { @MainActor in self?.handleEnded(token: token, generation: generation) }
        }
        b.onError = { [weak self] message in
            Task { @MainActor in self?.handleError(message, token: token, generation: generation) }
        }
        b.onDiagnostic = { [weak self] message in
            Task { @MainActor in self?.log.append("diag \(message)") }
        }
        b.onTimeUpdate = { [weak self] pos, dur in
            Task { @MainActor in self?.handleTimeUpdate(pos: pos, dur: dur, token: token) }
        }
        if !userPaused {
            configureAudioSession()
        }
        backend = b
        b.load(url: url, startAt: startPos, speed: speed, autoPlay: !userPaused)
        state.ready = false
        state.prep = true
    }

    // MARK: - 后端回调

    private func handleReady(token: UUID, generation: Int) {
        guard token == backendToken, generation == playGeneration, let backend else { return }
        state.ready = true
        state.prep = false
        isBuffering = false
        if backend.duration > 0 {
            clock.update(dur: backend.duration, force: true)
        }
        let duration = clock.liveDur
        if duration > 0 {
            outroArmed = PlaybackPolicy.outroArmed(startPos: clock.livePos, duration: duration, outro: state.outro)
        } else {
            outroArmed = state.outro > 0
        }
        log.append("ready dur=\(String(format: "%.1f", duration))s outro=\(state.outro)s armed=\(outroArmed)")
        if !outroArmed && state.outro > 0 {
            log.append("outro 本次不启用（起播位置 \(String(format: "%.1f", clock.livePos))s 已在片尾区间内）")
        }
        state.playing = backend.isPlaying
        updateNowPlaying()
        onEvent?("started", ["dur": duration])
    }

    private func handleTimeUpdate(pos: Double, dur: Double, token: UUID) {
        guard token == backendToken else { return }
        let bufMs = backend.map { Int64($0.bufferedSeconds * 1000) } ?? clock.liveBufMs
        // VLC timeChanged / AV periodic 回调在这里节流发布到 clock（≤2Hz）；片尾与落盘仍用实时值。
        clock.update(pos: pos, dur: dur > 0 ? dur : nil, bufMs: bufMs)
        if let backend {
            let playingNow = backend.isPlaying
            if state.playing != playingNow { state.playing = playingNow }
        }
        // 片尾监测与 1s 进度落盘由 AVPlayer 的 periodic time observer 驱动（后台音频时钟继续走，不依赖主线程 Timer）
        if outroArmed, PlaybackPolicy.outroReached(pos: pos, duration: clock.liveDur, outro: state.outro) {
            handleOutro()
            return
        }
        if Date().timeIntervalSince(lastProgressWrite) >= 1.0 {
            lastProgressWrite = Date()
            persistProgress(t: pos, d: clock.liveDur)
            updateNowPlaying()
        }
    }

    private func handleEnded(token: UUID, generation: Int) {
        guard token == backendToken, generation == playGeneration else { return }
        log.append("ended: \(currentItem?.name ?? "")")
        if let item = currentItem, let source = currentSource {
            store.markFinished(srcId: source.id, itemId: item.id, duration: clock.liveDur)
        }
        state.playing = false
        if sleepTimer.stopAfterEpisode {
            sleepTimer.episodeFinished()
            return
        }
        onEvent?("ended", [:])
        next(automatic: true)
    }

    private func handleError(_ message: String, token: UUID, generation: Int) {
        guard token == backendToken else { return }
        // 阶段 E：FLV 解包后交给 AVPlayer 的路径若失败（如解包内容与声明不符），清掉坏 remux 文件并
        // 直接回落 VLC 播原始代理/本地文件，不走重试阶梯反复重试同一份 remux。
        if let fallbackURL = remuxFallbackURL, let key = remuxFallbackKey, let item = currentItem {
            remuxFallbackURL = nil
            remuxFallbackKey = nil
            log.append("flv.remux 播放失败(\(message)) → 回落 VLC")
            removeRemuxFiles(key: key)
            state.err = ""
            isBuffering = true
            loadBackend(item: item, url: fallbackURL, startPos: clock.livePos, generation: generation)
            return
        }
        handleFailure(message, generation: generation)
    }

    private func removeRemuxFiles(key: String) {
        let fm = FileManager.default
        try? fm.removeItem(at: cache.remuxFile(key: key, ext: "aac"))
        try? fm.removeItem(at: cache.remuxFile(key: key, ext: "mp3"))
    }

    /// 阶段 A：统一失败入口，不依赖 backendToken（解析失败时可能还没有后端句柄）；
    /// 同代去抖 + 进入重试阶梯由这里统一处理。
    private func handleFailure(_ message: String, generation: Int) {
        guard generation == playGeneration else { return }
        let now = Date()
        if RetryPolicy.shouldDebounceError(
            lastErrorAt: lastErrorAt,
            lastErrorGeneration: lastErrorGeneration,
            generation: generation,
            now: now
        ) {
            log.append("错误去抖忽略: \(message)")
            return
        }
        lastErrorAt = now
        lastErrorGeneration = generation
        state.err = message
        lastErrorMessage = message
        isBuffering = false
        state.prep = false
        log.append("播放错误: \(message)")
        onEvent?("error", ["msg": message])

        retryTask?.cancel()
        let isLocal = currentSource?.type == .local
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(RetryPolicy.observeDelay * 1_000_000_000))
            guard !Task.isCancelled, let self, generation == self.playGeneration else { return }
            let playing = self.backend?.isPlaying ?? false
            let decision = RetryPolicy.decide(state: &self.retryState, isPlaying: playing, isLocalSource: isLocal)
            self.applyRetryDecision(decision, isLocal: isLocal)
        }
    }

    private func applyRetryDecision(_ decision: RetryDecision, isLocal: Bool) {
        log.append("retry(decision=\(decision.logName) attempts=\(retryState.attempts))")
        switch decision {
        case .observe:
            return
        case .replay:
            log.append("重试：原地重播 (attempts=\(retryState.attempts))")
            replay()
        case .reresolve:
            log.append("重试：重新解析地址 (attempts=\(retryState.attempts))")
            clearBrokenCacheAndSession()
            restartFromResolve()
        case .useProxy:
            log.append("重试：重新解析并走本地代理 (attempts=\(retryState.attempts))")
            clearBrokenCacheAndSession()
            restartFromResolve()
        case .giveUp:
            let message = isLocal ? "这一集一直播不了，换一集或稍后再试" : "这一集一直播不了（已重试 \(retryState.attempts) 次）"
            state.err = message
            lastErrorMessage = message
            state.playing = false
            log.append("放弃重试: \(message)")
            onEvent?("error", ["msg": message])
        }
    }

    private func handleOutro() {
        outroArmed = false
        log.append("片尾触发 pos=\(String(format: "%.1f", clock.livePos))s outro=\(state.outro)s")
        if let item = currentItem, let source = currentSource {
            store.markFinished(srcId: source.id, itemId: item.id, duration: clock.liveDur)
        }
        backend?.pause()
        state.playing = false
        onEvent?("outro", ["sec": state.outro])
        if sleepTimer.stopAfterEpisode {
            sleepTimer.episodeFinished()
            return
        }
        next(automatic: true)
    }

    // MARK: - 播放控制

    func togglePlayPause() {
        // 后端已失败（VLC error / AVPlayerItem failed）时原地 resume 不起作用，直接重走当前集起播
        if backend == nil || backend?.hasFailed == true {
            playIndex(queueIndex)
            return
        }
        if backend?.isPlaying == true {
            pause()
        } else {
            resume()
        }
    }

    func pause() {
        userPaused = true
        pauseStartedAt = Date()
        backend?.pause()
        state.playing = false
        log.append("pause pos=\(String(format: "%.1f", clock.livePos))s")
        flushProgress()
        updateNowPlaying()
    }

    func resume() {
        guard let backend else { return }
        configureAudioSession()
        setupRemoteCommands()
        let pausedFor = pauseStartedAt.map { Date().timeIntervalSince($0) } ?? 0
        let target = PlaybackPolicy.resumePosition(pos: backend.currentTime, pausedFor: pausedFor)
        userPaused = false
        pauseStartedAt = nil
        if target < backend.currentTime - 0.01 {
            backend.seek(to: target)
            clock.update(pos: target, force: true)
            log.append("恢复播放回退 2s → \(String(format: "%.1f", target))s")
        }
        backend.play()
        state.playing = true
        updateNowPlaying()
    }

    func replay() {
        guard let backend else {
            // 解析阶段失败、尚未建出 backend：replay 等价于重新解析起播，避免重试阶梯空转
            restartFromResolve()
            return
        }
        // 阶段 A：已 failed 的 AVPlayerItem 不会再触发 status/error 回调，原地 seek/play 永远无效；
        // 必须重建 AVPlayerItem（重走 resolve + load），否则重试阶梯会卡死在第一级。
        if backend.hasFailed {
            log.append("retry.replay failed item → 重建 AVPlayerItem")
            clearBrokenCacheAndSession()
            restartFromResolve()
            return
        }
        configureAudioSession()
        setupRemoteCommands()
        let pos = clock.livePos
        backend.seek(to: pos)
        backend.play()
        state.playing = true
        userPaused = false
        pauseStartedAt = nil
        updateNowPlaying()
    }

    /// 阶段 A：重解析 / 重建 item 前清掉坏 `.dat`/`.size` 与死缓存会话，避免继续命中坏缓存。
    private func clearBrokenCacheAndSession() {
        guard let item = currentItem else { return }
        let key = AudioCacheManager.cacheKey(title: item.name, sub: folderName)
        cache.removeAudioCache(key: key)
        remuxFallbackURL = nil
        remuxFallbackKey = nil
        proxy.resetSession(title: item.name, sub: folderName)
        log.append("清理坏缓存与会话 key=\(key.prefix(8))")
    }

    private func restartFromResolve() {
        guard let item = currentItem, let source = currentSource else { return }
        // 重试必须绕过 8 分钟解析缓存，拿新直链
        if source.type == .quark { resolver.quark.invalidate(fid: item.id) }
        retryTask?.cancel()
        retryTask = nil
        // 阶段 A：新一代播放重置去抖窗口，否则新 item 在 4s 内快速失败会被吞掉、阶梯停在第一级
        lastErrorAt = .distantPast
        let pos = clock.livePos
        playGeneration += 1
        let generation = playGeneration
        backend?.stop()
        backend = nil
        remuxFallbackURL = nil
        remuxFallbackKey = nil
        isBuffering = true
        Task { [weak self] in
            await self?.resolveAndPlay(item: item, source: source, startPos: pos, generation: generation)
        }
    }

    func seek(to seconds: Double) {
        let liveDur = clock.liveDur
        let maxDuration = liveDur > 0 ? liveDur : seconds
        let clamped = max(0, min(seconds, max(0, maxDuration)))
        backend?.seek(to: clamped)
        clock.update(pos: clamped, force: true)
        persistProgress(t: clamped, d: liveDur)
        updateNowPlaying()
    }

    /// 药丸按钮 / 锁屏跳转：默认步长来自设置（-15s / +30s）。
    func skip(by delta: Double) {
        seek(to: clock.livePos + delta)
    }

    func skipForward() {
        skip(by: store.settings.stepForward)
    }

    func skipBackward() {
        skip(by: -store.settings.stepBack)
    }

    /// 上一集：pos > 5s 先回本集开头，否则切上一集。
    func previous() {
        let pos = backend?.currentTime ?? clock.livePos
        if PlaybackPolicy.prevPosition(pos: pos) != nil {
            seek(to: 0)
            return
        }
        if queueIndex > 0 {
            playIndex(queueIndex - 1)
        }
    }

    func next(automatic: Bool = false) {
        // 单集循环只对自动续播生效；用户手动点「下一集」正常切下一集（M1.1）
        let action = PlaybackPolicy.nextAction(queueIndex: queueIndex, queueCount: queue.count, loop: store.settings.loop, automatic: automatic)
        switch action {
        case .play(let index):
            playIndex(index)
        case .stop:
            stop()
        case .none:
            break
        }
    }

    func stop() {
        retryTask?.cancel()
        retryTask = nil
        playGeneration += 1
        lastErrorAt = .distantPast
        backend?.stop()
        backend = nil
        remuxFallbackURL = nil
        remuxFallbackKey = nil
        endLocalAccess()
        state.playing = false
        state.ready = false
        state.prep = false
        isBuffering = false
        flushProgress()
        restoredOnly = false
        log.append("stop")
    }

    func setSpeed(_ newSpeed: Double) {
        let clamped = Float(max(0.8, min(3.0, newSpeed)))
        speed = clamped
        state.speed = Double(clamped)
        backend?.setSpeed(clamped)
        store.updateSettings { $0.speed = Double(clamped) }
        updateNowPlaying()
    }

    func cycleSpeed() {
        let list = PlayerSettings.speeds
        let current = Double(speed)
        let idx = list.firstIndex(where: { abs($0 - current) < 0.01 }) ?? 0
        let next = list[(idx + 1) % list.count]
        setSpeed(next)
    }

    func toggleLoop() {
        store.updateSettings { settings in
            settings.loop = settings.loop == .one ? .list : .one
        }
        log.append("循环模式: \(store.settings.loop.rawValue)")
    }

    /// 保存片头片尾后立刻从片头重播当前集（不变量 3）。
    func updateABAndReplay(intro: Double, outro: Double) {
        guard let source = currentSource else { return }
        store.setAB(srcId: source.id, folder: folderName, config: ABConfig(intro: intro, outro: outro))
        let cfg = store.abConfig(srcId: source.id, folder: folderName)
        state.outro = cfg.outro
        log.append("片头片尾已保存 intro=\(Int(cfg.intro))s outro=\(Int(cfg.outro))s，从片头重播")
        guard currentItem != nil else { return }
        playIndex(queueIndex, forceIntro: true)
    }

    /// 便利重载：直接传 ABConfig。
    func updateABAndReplay(_ config: ABConfig) {
        updateABAndReplay(intro: config.intro, outro: config.outro)
    }

    /// 「跳到末尾 60 秒」（验证片尾检测）。
    func jumpToNearEnd() {
        guard clock.liveDur > 0 else { return }
        seek(to: max(0, clock.liveDur - 60))
    }

    // MARK: - 预取

    private func preloadNext() {
        guard preloadGeneration != playGeneration else { return }
        preloadGeneration = playGeneration
        guard let source = currentSource, source.type != .local else { return }
        let nextIndex = queueIndex + 1
        guard nextIndex < queue.count else { return }
        let nextItem = queue[nextIndex]
        // 阶段 E：扩展格式同样预取；下一集为 flv/f4a/f4v 时后台预缓存并顺手预解包，连播 0ms 切集
        Task { [weak self] in
            guard let self else { return }
            guard let resolved = try? await self.resolver.resolve(source: source, item: nextItem) else { return }
            await self.proxy.prefetch(url: resolved.url, headers: resolved.headers)
            let ref = self.makeResolveRef(source: source, item: nextItem)
            if AudioExt.isFLVRemuxable(nextItem.ext) {
                let done = await self.proxy.warmAndWait(
                    title: nextItem.name,
                    sub: self.folderName,
                    url: resolved.url,
                    headers: resolved.headers,
                    ext: nextItem.ext,
                    ref: ref,
                    timeout: Self.remuxPreloadTimeout
                )
                if done {
                    let key = AudioCacheManager.cacheKey(title: nextItem.name, sub: self.folderName)
                    _ = await self.remuxFromCache(key: key, generation: self.playGeneration)
                }
            } else {
                await self.proxy.warm(
                    title: nextItem.name,
                    sub: self.folderName,
                    url: resolved.url,
                    headers: resolved.headers,
                    ext: nextItem.ext,
                    ref: ref
                )
            }
        }
    }

    // MARK: - 睡眠

    func applySleepTimer(minutes: Double) {
        if minutes < 0 {
            sleepTimer.scheduleStopAfterEpisode()
        } else {
            sleepTimer.schedule(minutes: minutes)
        }
        log.append(minutes < 0 ? "睡眠：播完本集停止" : "睡眠：\(Int(minutes)) 分钟")
    }

    func extendSleep() {
        sleepTimer.extend(minutes: 10)
        log.append("睡眠延长 10 分钟")
    }

    func cancelSleepTimer() {
        sleepTimer.cancel()
        backend?.setVolume(1)
        sleepFadeActive = false
    }

    private func applySleepFade(remaining: TimeInterval, fadeSeconds: Double) {
        guard sleepTimer.isActive, !sleepTimer.stopAfterEpisode, fadeSeconds > 0 else {
            if sleepFadeActive {
                backend?.setVolume(1)
                sleepFadeActive = false
            }
            return
        }
        let volume = PlaybackPolicy.fadeVolume(remaining: remaining, fadeSeconds: fadeSeconds)
        backend?.setVolume(volume)
        sleepFadeActive = volume < 1
    }

    private func handleSleepExpired() {
        backend?.setVolume(1)
        sleepFadeActive = false
        backend?.pause()
        state.playing = false
        log.append("睡眠定时到期，已暂停")
        flushProgress()
        onEvent?("slept", [:])
    }

    // MARK: - 进度 / 队列快照 / 锁屏

    private func persistProgress(t: Double, d: Double) {
        guard let item = currentItem, let source = currentSource else { return }
        store.setProgress(srcId: source.id, itemId: item.id, t: t, d: max(d, clock.liveDur), title: item.name, folder: folderName)
    }

    public func flushProgress() {
        guard !restoredOnly else { return }
        guard let item = currentItem, let source = currentSource, state.ready || clock.livePos > 0 else { return }
        let pos = backend?.currentTime ?? clock.livePos
        store.setProgress(srcId: source.id, itemId: item.id, t: pos, d: clock.liveDur, title: item.name, folder: folderName)
        store.flushProgressNow()
    }

    public func persistQueueSnapshot() {
        guard let source = currentSource, !queue.isEmpty else { return }
        let snapshot = QueueSnapshot(
            srcId: source.id,
            folder: folderName,
            idx: queueIndex,
            dirId: currentDirId,
            dirPath: currentDirPath,
            items: queue
        )
        store.saveQueue(snapshot)
    }

    /// 冷启动续听：只装载上次队列/当前集/进度（不建后端、不请求网络、不自动播放）。
    /// 用户点播放时走现有 `playIndex` 续听逻辑（重新读取 store.progress）。
    func restoreLastSession() {
        guard backend == nil, queue.isEmpty else { return }
        guard let plan = QueueRestore.plan(snapshot: store.queue, pos: store.pos),
              let source = store.source(id: plan.srcId) else { return }
        queue = plan.items
        originalQueue = plan.items
        queueSortMode = .original
        queueIndex = plan.index
        currentSource = source
        folderName = plan.folder
        currentDirId = plan.dirId
        currentDirPath = plan.dirPath
        currentItem = plan.item
        restoredOnly = true
        state.title = plan.item.name
        state.sub = plan.folder
        state.speed = Double(speed)
        state.outro = store.abConfig(srcId: source.id, folder: plan.folder).outro
        state.err = ""
        state.playing = false
        state.ready = false
        state.prep = false
        clock.reset(pos: plan.pos, dur: plan.dur)
        log.append("续听恢复 \(plan.item.name) idx=\(plan.index + 1)/\(plan.items.count) pos=\(String(format: "%.1f", plan.pos))s dur=\(String(format: "%.1f", plan.dur))s")
    }

    func stateSnapshot() -> PlayerState {
        var snapshot = state
        snapshot.pos = clock.livePos
        snapshot.dur = clock.liveDur
        snapshot.buf = clock.liveBufMs
        return snapshot
    }

    /// 阶段 B：书库刮削只写 `store.books`，锁屏书名/封面优先取 Book（displayTitle/coverURL），再回退 AlbumMeta / 目录名。
    private func nowPlayingBook() -> Book? {
        guard let source = currentSource else { return nil }
        var candidates = [currentDirId]
        let trimmed = currentDirId.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "0" || trimmed == "/" || trimmed == source.id {
            candidates.append(source.id)
        }
        for candidate in candidates {
            if let book = store.book(id: Book.makeId(sourceId: source.id, dirId: candidate)) {
                return book
            }
        }
        return nil
    }

    func updateNowPlaying() {
        let book = nowPlayingBook()
        let meta = currentSource.flatMap { store.albumMeta(srcId: $0.id, folderId: currentDirId) }
        let bookTitle = book?.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let metaTitle = meta?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let displayTitle = !bookTitle.isEmpty ? bookTitle : (!metaTitle.isEmpty ? metaTitle : folderName)
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: state.title.isEmpty ? "听屿" : state.title,
            MPMediaItemPropertyArtist: displayTitle.isEmpty ? "小小书房" : displayTitle,
            MPMediaItemPropertyAlbumTitle: displayTitle.isEmpty ? "听屿" : displayTitle,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: clock.livePos,
            MPMediaItemPropertyPlaybackDuration: clock.liveDur,
            MPNowPlayingInfoPropertyPlaybackRate: state.playing ? state.speed : 0
        ]
        let bookCover = book?.coverURL.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let metaCover = meta?.cover.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let coverURL = !bookCover.isEmpty ? bookCover : metaCover
        if !coverURL.isEmpty {
            let file = cache.coverFile(coverURL: coverURL)
            var image = UIImage(contentsOfFile: file.path)
            if image == nil, let url = URL(string: coverURL), url.isFileURL {
                image = UIImage(contentsOfFile: url.path)
            }
            if let image {
                info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    // MARK: - 系统通知

    private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began {
            if state.playing && !userPaused {
                pausedBySystem = true
                backend?.pause()
                state.playing = false
                updateNowPlaying()
                log.append("系统打断，自动暂停")
            }
        } else if type == .ended {
            let optionsRaw = (info[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
            if pausedBySystem && !userPaused && options.contains(.shouldResume) {
                pausedBySystem = false
                configureAudioSession()
                backend?.play()
                state.playing = true
                updateNowPlaying()
                log.append("系统打断结束，自动恢复")
            }
        }
    }

    private func handleRouteChange(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
        if reason == .oldDeviceUnavailable {
            log.append("耳机拔出，暂停")
            pause()
        }
    }
}
