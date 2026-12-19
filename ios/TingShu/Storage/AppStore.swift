import Foundation
import Combine

/// 全局状态层：负责 Application Support 原子 JSON 持久化 + UserDefaults 进度镜像。
/// 所有业务写入都在 MainActor 上完成（SwiftUI 直接绑定），保证「进度双写」。
@MainActor
final class AppStore: ObservableObject {

    private let persistence: PersistenceStore
    private let keychain: KeychainHelper

    @Published private(set) var sources: [Source] = []
    /// 发布用进度快照（节流发布；播放中每秒写入不触发首页/书架整页刷新）。
    @Published private(set) var posSnapshot: [String: ProgressEntry] = [:]
    /// 实时进度表（不发布）。`pos` 兼容读取始终返回最新值。
    private var livePos: [String: ProgressEntry] = [:]
    var pos: [String: ProgressEntry] { livePos }

    private let progressQueue = DispatchQueue(label: "com.minis.tingshu.progress-persist", qos: .utility)
    private var progressPersistWork: DispatchWorkItem?
    private var lastProgressPublish: TimeInterval = 0
    private var lastProgressPersist: TimeInterval = 0
    private let progressPublishInterval: TimeInterval = 8
    private let progressPersistDebounce: TimeInterval = 2
    private let progressPersistMaxAge: TimeInterval = 5
    @Published private(set) var recent: [RecentEntry] = []
    @Published private(set) var settings: PlayerSettings = PlayerSettings()
    @Published private(set) var ab: [String: ABConfig] = [:]
    @Published private(set) var meta: [String: AlbumMeta] = [:]
    @Published private(set) var queue: QueueSnapshot?
    @Published private(set) var bookmarks: [Bookmark] = []
    @Published private(set) var libraryRoots: [LibraryRoot] = []
    @Published private(set) var books: [Book] = []
    @Published private(set) var manualMerges: [ManualBookMerge] = []

    init(persistence: PersistenceStore, keychain: KeychainHelper) {
        self.persistence = persistence
        self.keychain = keychain
        reload()
    }

    func reload() {
        sources = persistence.load([Source].self, from: PersistenceStore.Name.sources) ?? []
        livePos = persistence.load([String: ProgressEntry].self, from: PersistenceStore.Name.pos) ?? [:]
        posSnapshot = livePos
        recent = persistence.load([RecentEntry].self, from: PersistenceStore.Name.recent) ?? []
        settings = persistence.load(PlayerSettings.self, from: PersistenceStore.Name.settings) ?? PlayerSettings()
        ab = persistence.load([String: ABConfig].self, from: PersistenceStore.Name.ab) ?? [:]
        meta = persistence.load([String: AlbumMeta].self, from: PersistenceStore.Name.meta) ?? [:]
        queue = persistence.load(QueueSnapshot.self, from: PersistenceStore.Name.queue)
        bookmarks = persistence.load([Bookmark].self, from: PersistenceStore.Name.bookmarks) ?? []
        libraryRoots = persistence.load([LibraryRoot].self, from: PersistenceStore.Name.libraryRoots) ?? []
        let hadBooksFile = persistence.exists(PersistenceStore.Name.books)
        books = persistence.load([Book].self, from: PersistenceStore.Name.books) ?? []
        manualMerges = persistence.load([ManualBookMerge].self, from: PersistenceStore.Name.manualMerges) ?? []
        if !hadBooksFile {
            // 首次引入书库：从已有非 failed 的 meta.json 平滑迁入初始书架
            books = LibraryMigration.booksFromMeta(meta, sources: sources)
            persistence.save(books, to: PersistenceStore.Name.books)
        }
        // Cookie 双写兜底：JSON 缺字段时从 Keychain 读回
        for i in sources.indices where sources[i].type == .quark && (sources[i].cookie ?? "").isEmpty {
            if let c = keychain.quarkCookie(sourceId: sources[i].id) {
                sources[i].cookie = c
            }
        }
    }

    private func persistSources() { persistence.save(sources, to: PersistenceStore.Name.sources) }

    // MARK: - 来源

    func source(id: String) -> Source? {
        sources.first { $0.id == id }
    }

    func addSource(_ source: Source) {
        var s = source
        if s.id.isEmpty { s.id = Source.newId() }
        sources.removeAll { $0.id == s.id }
        sources.append(s)
        if s.type == .quark, let c = s.cookie, !c.isEmpty {
            _ = keychain.setQuarkCookie(c, sourceId: s.id)
        }
        persistSources()
    }

    func updateSource(_ source: Source) {
        guard let idx = sources.firstIndex(where: { $0.id == source.id }) else { return }
        sources[idx] = source
        if source.type == .quark, let c = source.cookie, !c.isEmpty {
            _ = keychain.setQuarkCookie(c, sourceId: source.id)
        }
        persistSources()
    }

    /// 删除来源时连带清理该来源的刮削记录（app.js:565）、书库绑定与书架条目。
    func removeSource(id: String) {
        sources.removeAll { $0.id == id }
        meta = meta.filter { $0.value.srcId != id }
        libraryRoots.removeAll { $0.sourceId == id }
        books.removeAll { $0.sourceId == id }
        manualMerges.removeAll { $0.sourceId == id }
        _ = keychain.remove("quark_cookie_\(id)")
        persistSources()
        persistence.save(meta, to: PersistenceStore.Name.meta)
        persistence.save(libraryRoots, to: PersistenceStore.Name.libraryRoots)
        persistence.save(books, to: PersistenceStore.Name.books)
        persistManualMerges()
    }

    // MARK: - 进度

    func setProgress(srcId: String, itemId: String, t: Double, d: Double, finished: Bool? = nil, title: String? = nil, folder: String? = nil) {
        let key = PlaybackPolicy.progressKey(srcId: srcId, itemId: itemId)
        var entry = pos[key] ?? ProgressEntry(t: 0, d: 0, at: 0, finished: nil)
        entry.t = max(0, t)
        entry.d = max(0, d)
        entry.at = Date().timeIntervalSince1970 * 1000
        // 常规进度写入清掉 finished（重听已听完的集数时恢复续听）；显式传 finished 时以其为准
        if let finished { entry.finished = finished } else { entry.finished = false }
        livePos[key] = entry
        livePos = PlaybackPolicy.pruneProgress(livePos)
        mirrorProgress(key: key, t: entry.t, d: entry.d, at: entry.at, title: title ?? "", folder: folder ?? "")
        let now = Date().timeIntervalSince1970
        if finished != nil || now - lastProgressPublish >= progressPublishInterval {
            lastProgressPublish = now
            posSnapshot = livePos
        }
        scheduleProgressPersist(now: now, force: finished != nil)
    }

    /// 立即发布进度快照并同步落盘（暂停 / 切集 / 退后台 / 播完）。
    func flushProgressNow() {
        progressPersistWork?.cancel()
        progressPersistWork = nil
        let now = Date().timeIntervalSince1970
        lastProgressPublish = now
        lastProgressPersist = now
        let snapshot = livePos
        let persistence = self.persistence
        posSnapshot = livePos
        // 串行队列同步落盘：先等此前在途的后台写入结束，再写最新快照，避免旧快照后写覆盖新进度。
        progressQueue.sync {
            _ = persistence.save(snapshot, to: PersistenceStore.Name.pos)
        }
    }

    private func scheduleProgressPersist(now: TimeInterval, force: Bool) {
        if force {
            flushProgressNow()
            return
        }
        if now - lastProgressPersist >= progressPersistMaxAge {
            lastProgressPersist = now
            persistProgressAsync()
            return
        }
        progressPersistWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lastProgressPersist = Date().timeIntervalSince1970
                self.lastProgressPublish = self.lastProgressPersist
                self.posSnapshot = self.livePos
                self.persistProgressAsync()
            }
        }
        progressPersistWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + progressPersistDebounce, execute: work)
    }

    private func persistProgressAsync() {
        let snapshot = livePos
        let persistence = self.persistence
        progressQueue.async {
            _ = persistence.save(snapshot, to: PersistenceStore.Name.pos)
        }
    }

    func progress(srcId: String, itemId: String) -> ProgressEntry? {
        PlaybackPolicy.lookupProgress(pos, srcId: srcId, itemId: itemId)
    }

    func markFinished(srcId: String, itemId: String, duration: Double) {
        let key = PlaybackPolicy.progressKey(srcId: srcId, itemId: itemId)
        let old = pos[key]
        let d = duration > 0 ? duration : (old?.d ?? 0)
        livePos[key] = ProgressEntry(t: d, d: d, at: Date().timeIntervalSince1970 * 1000, finished: true)
        livePos = PlaybackPolicy.pruneProgress(livePos)
        flushProgressNow()
    }

    /// 原生 1s 落盘的进度镜像（UserDefaults，键 `p_<cacheKey>`，与 Android SharedPreferences 同构）。
    private func mirrorProgress(key: String, t: Double, d: Double, at: Double, title: String, folder: String) {
        let cacheKey = AudioCacheManager.cacheKey(title: title, sub: folder)
        let value = "\(Int(t * 1000)),\(Int(d * 1000)),\(title)\u{0001}\(folder)\u{0001}\(Int(at))"
        UserDefaults.standard.set(value, forKey: "p_\(cacheKey)")
    }

    /// 读取原生镜像进度（网页 localStorage 丢失时的兜底）。
    func nativeProgress(title: String, folder: String) -> (t: Double, d: Double, at: Double)? {
        let cacheKey = AudioCacheManager.cacheKey(title: title, sub: folder)
        guard let value = UserDefaults.standard.string(forKey: "p_\(cacheKey)"), !value.isEmpty else { return nil }
        let parts = value.components(separatedBy: ",")
        guard parts.count >= 2, let tMs = Double(parts[0]), let dMs = Double(parts[1]), tMs >= 3000 else { return nil }
        let tail = value.components(separatedBy: "\u{0001}")
        let at = Double(tail.last ?? "") ?? 0
        return (tMs / 1000, dMs / 1000, at)
    }

    // MARK: - 最近播放

    func addRecent(item: MediaItem, srcId: String, srcName: String, folder: String, dirId: String, dirPath: String) {
        let entry = RecentEntry(
            key: "\(srcId)|\(item.id)",
            name: item.name,
            id: item.id,
            path: item.path,
            srcId: srcId,
            srcName: srcName,
            folder: folder,
            dirId: dirId,
            dirPath: dirPath,
            at: Date().timeIntervalSince1970 * 1000
        )
        recent = PlaybackPolicy.addRecent(recent, entry: entry)
        persistence.save(recent, to: PersistenceStore.Name.recent)
    }

    // MARK: - 片头片尾

    func abConfig(srcId: String, folder: String) -> ABConfig {
        let key = "\(srcId)|\(folder)"
        if let cfg = ab[key] { return cfg }
        if !folder.isEmpty, let match = ab.first(where: { $0.key.hasSuffix("|\(folder)") }) {
            return match.value
        }
        return ABConfig()
    }

    func setAB(srcId: String, folder: String, config: ABConfig) {
        let key = "\(srcId)|\(folder)"
        let clamped = config.clamped()
        if clamped.isEmpty {
            ab.removeValue(forKey: key)
        } else {
            ab[key] = clamped
        }
        persistence.save(ab, to: PersistenceStore.Name.ab)
    }

    // MARK: - 刮削 / 专辑

    func albumMeta(srcId: String, folderId: String) -> AlbumMeta? {
        meta["\(srcId)|\(folderId)"]
    }

    func setAlbumMeta(_ record: AlbumMeta, srcId: String, folderId: String) {
        var r = record
        r.at = r.at > 0 ? r.at : Date().timeIntervalSince1970 * 1000
        meta["\(srcId)|\(folderId)"] = r
        persistence.save(meta, to: PersistenceStore.Name.meta)
    }

    func removeAlbumMeta(srcId: String, folderId: String) {
        meta.removeValue(forKey: "\(srcId)|\(folderId)")
        persistence.save(meta, to: PersistenceStore.Name.meta)
    }

    func clearAlbumMeta(srcId: String) {
        meta = meta.filter { $0.value.srcId != srcId }
        persistence.save(meta, to: PersistenceStore.Name.meta)
    }

    /// 目录自带图优先，且不覆盖已由目录图设置的记录（app.js:990）。
    func setFolderCover(srcId: String, srcName: String, dirId: String, dirName: String, dirPath: String, coverURL: String) {
        let key = "\(srcId)|\(dirId)"
        if let cur = meta[key], cur.coverFrom == "folder" { return }
        var record = meta[key] ?? AlbumMeta(srcId: srcId, srcName: srcName, id: dirId, path: dirPath, name: dirName)
        record.cover = coverURL
        record.coverFrom = "folder"
        record.at = record.at > 0 ? record.at : Date().timeIntervalSince1970 * 1000
        meta[key] = record
        persistence.save(meta, to: PersistenceStore.Name.meta)
    }

    // MARK: - 书库 / 书架

    private func persistLibraryRoots() { persistence.save(libraryRoots, to: PersistenceStore.Name.libraryRoots) }
    private func persistBooks() { persistence.save(books, to: PersistenceStore.Name.books) }
    private func persistManualMerges() { persistence.save(manualMerges, to: PersistenceStore.Name.manualMerges) }

    func libraryRoot(id: String) -> LibraryRoot? { libraryRoots.first { $0.id == id } }
    func book(id: String) -> Book? { books.first { $0.id == id } }

    /// 绑定书库目录；同一来源同一目录已绑定则复用原记录（不重复创建）。
    @discardableResult
    func bindLibraryRoot(sourceId: String, dirId: String, dirPath: String, displayName: String, maxDepth: Int = LibraryScanner.defaultMaxDepth) -> LibraryRoot {
        var canonical = LibraryRoot.normalizedDirId(dirId)
        if canonical == sourceId { canonical = "" }
        if let idx = libraryRoots.firstIndex(where: { $0.sourceId == sourceId && LibraryRoot.normalizedDirId($0.dirId) == canonical }) {
            libraryRoots[idx].dirPath = dirPath
            if !displayName.isEmpty { libraryRoots[idx].displayName = displayName }
            persistLibraryRoots()
            return libraryRoots[idx]
        }
        let root = LibraryRoot(
            id: LibraryRoot.makeId(sourceId: sourceId, dirId: canonical),
            sourceId: sourceId,
            dirId: canonical,
            dirPath: dirPath,
            displayName: displayName,
            maxDepth: max(1, maxDepth),
            lastScannedAt: 0
        )
        libraryRoots.append(root)
        persistLibraryRoots()
        return root
    }

    /// 删除书库目录：连带移出该书库下的书架条目（不改动网盘文件）。
    func removeLibraryRoot(id: String) {
        libraryRoots.removeAll { $0.id == id }
        books.removeAll { $0.rootId == id }
        persistLibraryRoots()
        persistBooks()
    }

    /// 应用一次扫描结果：按 Book.id 增量合并（保留已刮削字段 / coverLocked 严格不动），更新 lastScannedAt。
    /// 已被手动合并吸收的独立目录（或其旧条目）从扫描结果里过滤，避免重扫后与合并书重复。
    func applyScan(rootId: String, scanned: [Book], scannedAt: Double) {
        let mergedIds = Set(manualMerges.map { $0.mergedBookId })
        var hidden = Set<String>()
        var hiddenParentPaths = Set<String>()
        for m in manualMerges {
            for p in m.previousBooks { hidden.insert(p.id) }
            for v in m.volumeDirIds {
                hidden.insert(Book.makeId(sourceId: m.sourceId, dirId: v))
                let normalized = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(v, sourceId: m.sourceId))
                hidden.insert(Book.makeId(sourceId: m.sourceId, dirId: normalized))
            }
            for pid in ManualFolderMerge.hiddenParentIds(record: m) {
                hidden.insert(Book.makeId(sourceId: m.sourceId, dirId: pid))
            }
            if let mergedBook = books.first(where: { $0.id == m.mergedBookId }), !mergedBook.dirPath.isEmpty {
                hiddenParentPaths.insert("\(m.sourceId)|\(mergedBook.dirPath)")
            }
        }
        let filtered = scanned.filter {
            !mergedIds.contains($0.id) && !hidden.contains($0.id)
                && !hiddenParentPaths.contains("\($0.sourceId)|\($0.dirPath)")
        }
        var merged = LibraryScanner.merge(scanned: filtered, existing: books, rootId: rootId)
        merged.removeAll {
            !mergedIds.contains($0.id)
                && (hidden.contains($0.id) || hiddenParentPaths.contains("\($0.sourceId)|\($0.dirPath)"))
        }
        books = merged
        if let idx = libraryRoots.firstIndex(where: { $0.id == rootId }) {
            libraryRoots[idx].lastScannedAt = scannedAt
        }
        persistBooks()
        persistLibraryRoots()
    }

    /// 手动合并成书：移除被吸收的独立书（保留快照），写入合并书与撤销记录。
    func addManualMerge(book: Book, record: ManualBookMerge) {
        var hidden = Set(record.previousBooks.map { $0.id })
        for v in record.volumeDirIds {
            hidden.insert(Book.makeId(sourceId: record.sourceId, dirId: v))
            let normalized = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(v, sourceId: record.sourceId))
            hidden.insert(Book.makeId(sourceId: record.sourceId, dirId: normalized))
        }
        for pid in ManualFolderMerge.hiddenParentIds(record: record) {
            hidden.insert(Book.makeId(sourceId: record.sourceId, dirId: pid))
        }
        if !book.dirPath.isEmpty {
            for b in books where b.sourceId == record.sourceId && b.dirPath == book.dirPath {
                hidden.insert(b.id)
            }
        }
        hidden.remove(book.id)
        books.removeAll { hidden.contains($0.id) }
        if let idx = books.firstIndex(where: { $0.id == book.id }) {
            books[idx] = book
        } else {
            books.append(book)
        }
        manualMerges.removeAll { $0.mergedBookId == record.mergedBookId }
        manualMerges.append(record)
        persistManualMerges()
        persistBooks()
    }

    func manualMerge(bookId: String) -> ManualBookMerge? {
        manualMerges.first { $0.mergedBookId == bookId || $0.id == bookId }
    }

    /// 撤销手动合并：移除合并书与记录，恢复合并前的独立书快照。
    @discardableResult
    func removeManualMerge(bookId: String) -> ManualBookMerge? {
        guard let record = manualMerges.first(where: { $0.mergedBookId == bookId || $0.id == bookId }) else { return nil }
        manualMerges.removeAll { $0.mergedBookId == record.mergedBookId }
        books.removeAll { $0.id == record.mergedBookId || $0.id == record.id }
        for prev in record.previousBooks {
            if let idx = books.firstIndex(where: { $0.id == prev.id }) {
                books[idx] = prev
            } else {
                books.append(prev)
            }
        }
        persistManualMerges()
        persistBooks()
        return record
    }

    func updateBook(_ book: Book) {
        if let idx = books.firstIndex(where: { $0.id == book.id }) {
            books[idx] = book
        } else {
            books.append(book)
        }
        persistBooks()
    }

    func removeBook(id: String) {
        books.removeAll { $0.id == id }
        manualMerges.removeAll { $0.mergedBookId == id || $0.id == id }
        persistManualMerges()
        persistBooks()
    }

    // MARK: - 队列快照

    func saveQueue(_ snapshot: QueueSnapshot) {
        let merged = QueueSnapshot.merge(previous: queue, incoming: snapshot)
        queue = merged
        persistence.save(merged, to: PersistenceStore.Name.queue)
    }

    // MARK: - 设置 / 书签

    func updateSettings(_ change: (inout PlayerSettings) -> Void) {
        var copy = settings
        change(&copy)
        settings = copy
        persistence.save(copy, to: PersistenceStore.Name.settings)
    }

    func addBookmark(_ bookmark: Bookmark) {
        bookmarks.insert(bookmark, at: 0)
        persistence.save(bookmarks, to: PersistenceStore.Name.bookmarks)
    }

    func removeBookmark(id: String) {
        bookmarks.removeAll { $0.id == id }
        persistence.save(bookmarks, to: PersistenceStore.Name.bookmarks)
    }

    func bookmarks(srcId: String, folder: String) -> [Bookmark] {
        bookmarks.filter { $0.srcId == srcId && $0.folder == folder }
    }

    // MARK: - 备份

    func makeBackupPayload(includeSecrets: Bool) -> BackupPayload {
        let outSources = includeSecrets ? sources : sources.map { $0.redactingSecrets() }
        return BackupPayload(
            format: BackupPayload.formatName,
            schema: 1,
            exportedAt: Date().timeIntervalSince1970 * 1000,
            appVersion: AppInfo.versionLine,
            includeSecrets: includeSecrets,
            sources: outSources,
            pos: pos,
            recent: recent,
            settings: settings,
            ab: ab,
            meta: meta,
            queue: queue,
            bookmarks: bookmarks,
            libraryRoots: libraryRoots,
            books: books,
            manualMerges: manualMerges
        )
    }

    /// 导入备份：replace 覆盖全部；merge 合并（进度取 at 更新者，来源按 id 去重）。
    @discardableResult
    func applyBackup(_ payload: BackupPayload, mode: ImportMode) -> ImportSummary {
        var summary = ImportSummary()
        if mode == .replace {
            sources = payload.sources
            livePos = payload.pos
            recent = payload.recent
            settings = payload.settings
            ab = payload.ab
            meta = payload.meta
            queue = payload.queue
            if queue == nil { persistence.remove(PersistenceStore.Name.queue) }
            bookmarks = payload.bookmarks
            libraryRoots = payload.libraryRoots ?? []
            books = payload.books ?? []
            manualMerges = payload.manualMerges ?? []
        } else {
            for s in payload.sources where !sources.contains(where: { $0.id == s.id }) {
                sources.append(s)
            }
            for (k, v) in payload.pos {
                if let old = livePos[k], old.at >= v.at { continue }
                livePos[k] = v
            }
            for (k, v) in payload.ab where ab[k] == nil { ab[k] = v }
            for (k, v) in payload.meta {
                if let old = meta[k], old.at >= v.at { continue }
                meta[k] = v
            }
            for b in payload.bookmarks where !bookmarks.contains(where: { $0.id == b.id }) {
                bookmarks.append(b)
            }
            let known = Set(recent.map { $0.key })
            recent.append(contentsOf: payload.recent.filter { !known.contains($0.key) })
            recent.sort { ($0.at) > ($1.at) }
            if recent.count > 20 { recent = Array(recent.prefix(20)) }
            if queue == nil { queue = payload.queue }
            for r in payload.libraryRoots ?? [] where !libraryRoots.contains(where: { $0.id == r.id }) {
                libraryRoots.append(r)
            }
            for b in payload.books ?? [] {
                if let idx = books.firstIndex(where: { $0.id == b.id }) {
                    if !books[idx].coverLocked && b.scrapedAt > books[idx].scrapedAt {
                        books[idx] = b
                    }
                } else {
                    books.append(b)
                }
            }
            for m in payload.manualMerges ?? [] where !manualMerges.contains(where: { $0.mergedBookId == m.mergedBookId }) {
                manualMerges.append(m)
            }
        }
        livePos = PlaybackPolicy.pruneProgress(livePos)
        posSnapshot = livePos
        progressPersistWork?.cancel()
        progressPersistWork = nil
        // 等后台串行队列里在途的旧进度快照写完，再用导入后的进度覆盖，避免旧快照后写回滚新值。
        progressQueue.sync {}
        for s in sources where s.type == .quark {
            if let c = s.cookie, !c.isEmpty { _ = keychain.setQuarkCookie(c, sourceId: s.id) }
        }
        persistence.save(sources, to: PersistenceStore.Name.sources)
        persistence.save(livePos, to: PersistenceStore.Name.pos)
        lastProgressPersist = Date().timeIntervalSince1970
        persistence.save(recent, to: PersistenceStore.Name.recent)
        persistence.save(settings, to: PersistenceStore.Name.settings)
        persistence.save(ab, to: PersistenceStore.Name.ab)
        persistence.save(meta, to: PersistenceStore.Name.meta)
        persistence.save(bookmarks, to: PersistenceStore.Name.bookmarks)
        persistence.save(libraryRoots, to: PersistenceStore.Name.libraryRoots)
        persistence.save(books, to: PersistenceStore.Name.books)
        persistence.save(manualMerges, to: PersistenceStore.Name.manualMerges)
        if let q = queue { persistence.save(q, to: PersistenceStore.Name.queue) }

        summary.sources = sources.count
        summary.progressEntries = pos.count
        summary.bookmarks = bookmarks.count
        summary.libraryRoots = libraryRoots.count
        summary.books = books.count
        summary.settingsImported = payload.settings != PlayerSettings()
        return summary
    }
}
