import Foundation
import Combine
import UIKit

/// 书库扫描 + 自动刮削编排（书架首页与书库管理页共用，@MainActor 驱动 UI 进度）。
@MainActor
final class LibraryService: ObservableObject {
    @Published private(set) var scanning = false
    @Published private(set) var scraping = false
    @Published private(set) var progress: ScanProgress?
    @Published private(set) var activeRootId: String?
    @Published private(set) var scrapeTotal = 0
    @Published private(set) var scrapeDone = 0
    @Published private(set) var scrapeCurrent = ""

    private let store: AppStore
    private let resolver: MediaResolver
    private let covers: CoverLoader
    private let cache: AudioCacheManager
    private let log: DiagnosticLog
    private let coversDir: URL
    /// 阶段 E：自定义封面目录（Application Support/TingShu/custom_covers，升级清缓存不丢）+ 按文件名回退根。
    private let customCoversDir: URL
    private let supportRoot: URL
    /// 阶段 E：章节列表缓存（扫库/单本入库时顺手落盘，点开书籍 0ms 秒开）。
    private let chapterCache: BookChapterCache

    private var scanTask: Task<Void, Never>?
    private var generation = 0

    init(
        store: AppStore,
        resolver: MediaResolver,
        covers: CoverLoader,
        cache: AudioCacheManager,
        log: DiagnosticLog,
        supportRoot: URL,
        chapterCache: BookChapterCache = BookChapterCache(root: BookChapterCache.defaultRoot())
    ) {
        self.store = store
        self.resolver = resolver
        self.covers = covers
        self.cache = cache
        self.log = log
        self.supportRoot = supportRoot
        self.coversDir = supportRoot.appendingPathComponent(CustomCoverStore.libraryDirName, isDirectory: true)
        self.customCoversDir = supportRoot.appendingPathComponent(CustomCoverStore.customDirName, isDirectory: true)
        self.chapterCache = chapterCache
        try? FileManager.default.createDirectory(at: coversDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: customCoversDir, withIntermediateDirectories: true)
    }

    var isBusy: Bool { scanning || scraping }

    // MARK: - 扫描

    func scanAll() {
        let roots = store.libraryRoots
        guard !roots.isEmpty else { return }
        start(roots: roots, rescrapeAll: false)
    }

    func scan(root: LibraryRoot) {
        start(roots: [root], rescrapeAll: false)
    }

    /// 阶段 C：单本入库 — 只扫描目标目录（含分卷归并）并仅刮削这一本书；
    /// 使用 `singleRootId` 独立 rootId，不被其他整库根扫描误删。
    func importSingleBook(source: Source, dirId: String, dirPath: String, name: String) {
        if scanning || scraping {
            log.append("单本入库跳过：正在扫描/刮削")
            return
        }
        let canonical = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(dirId, sourceId: source.id))
        let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? source.name : name
        let root = LibraryRoot(
            id: LibraryScanner.singleRootId(sourceId: source.id, dirId: canonical),
            sourceId: source.id,
            dirId: canonical,
            dirPath: dirPath,
            displayName: displayName
        )
        generation += 1
        let gen = generation
        scanning = true
        scraping = false
        progress = nil
        scrapeTotal = 0
        scrapeDone = 0
        scrapeCurrent = ""
        scanTask = Task { [weak self] in
            await self?.runSingleImport(root: root, source: source, gen: gen)
        }
    }

    private func runSingleImport(root: LibraryRoot, source: Source, gen: Int) async {
        activeRootId = root.id
        let scanner = LibraryScanner(listing: resolver)
        let result = await scanner.scan(root: root, source: source) { [weak self] p in
            Task { @MainActor [weak self] in
                guard let self, self.generation == gen else { return }
                self.progress = p
            }
        }
        defer {
            if generation == gen {
                scanning = false
                scraping = false
                activeRootId = nil
                progress = nil
                scrapeCurrent = ""
            }
        }
        guard !Task.isCancelled, generation == gen else { return }
        let now = Date().timeIntervalSince1970 * 1000
        store.applyScan(rootId: root.id, scanned: result.books, scannedAt: now)
        cacheBookItems(result.bookItems)
        if !result.failures.isEmpty {
            let sample = result.failures.prefix(2).joined(separator: " | ")
            log.append("单本入库失败 \(root.displayName): \(sample)")
        }
        log.append("单本入库 \(root.displayName) 目录=\(result.scannedDirs) 书=\(result.books.count)")
        guard !result.books.isEmpty else {
            log.append("单本入库未发现音频: \(root.displayName)")
            return
        }
        let targetDirId = root.dirId.isEmpty ? source.id : root.dirId
        guard let targetBook = result.books.first(where: { $0.dirId == targetDirId }) ?? result.books.first,
              let current = store.book(id: targetBook.id) else { return }
        guard !current.coverLocked, current.scrapedAt == 0 else { return }
        scrapeTotal = 1
        scrapeDone = 0
        scraping = true
        scrapeCurrent = current.displayTitle
        await scrapeAndStore(
            book: current,
            coverItem: result.coverItems[current.id],
            query: nil,
            lock: false,
            allowDirectory: true
        )
        scrapeDone = 1
        scraping = false
    }

    func cancel() {
        generation += 1
        scanTask?.cancel()
        scanTask = nil
        scanning = false
        scraping = false
        progress = nil
        activeRootId = nil
        scrapeTotal = 0
        scrapeDone = 0
        scrapeCurrent = ""
        log.append("书库扫描已取消")
    }

    private func start(roots: [LibraryRoot], rescrapeAll: Bool) {
        guard !roots.isEmpty else { return }
        if scanning || scraping { return }
        generation += 1
        let gen = generation
        scanning = true
        scraping = false
        progress = nil
        scrapeTotal = 0
        scrapeDone = 0
        scrapeCurrent = ""
        scanTask = Task { [weak self] in
            await self?.runScan(roots: roots, rescrapeAll: rescrapeAll, gen: gen)
        }
    }

    private func runScan(roots: [LibraryRoot], rescrapeAll: Bool, gen: Int) async {
        for root in roots {
            if Task.isCancelled || generation != gen { break }
            guard let source = store.source(id: root.sourceId) else {
                log.append("书库扫描跳过 \(root.displayName)：来源已删除")
                continue
            }
            activeRootId = root.id
            let scanner = LibraryScanner(listing: resolver)
            let result = await scanner.scan(root: root, source: source) { [weak self] p in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == gen else { return }
                    self.progress = p
                }
            }
            if Task.isCancelled || generation != gen { break }

            let now = Date().timeIntervalSince1970 * 1000
            store.applyScan(rootId: root.id, scanned: result.books, scannedAt: now)
            cacheBookItems(result.bookItems)
            if !result.failures.isEmpty {
                let sample = result.failures.prefix(2).joined(separator: " | ")
                log.append("书库扫描失败 \(root.displayName): \(sample)")
            }
            log.append("书库扫描 \(root.displayName) 目录=\(result.scannedDirs) 书=\(result.books.count) 失败=\(result.failures.count)")

            let targets = result.books.compactMap { scannedBook -> Book? in
                guard let current = store.book(id: scannedBook.id) else { return nil }
                if current.coverLocked { return nil }
                return (rescrapeAll || current.scrapedAt == 0) ? current : nil
            }
            scrapeTotal = targets.count
            scrapeDone = 0
            scraping = !targets.isEmpty
            for target in targets {
                if Task.isCancelled || generation != gen { break }
                scrapeCurrent = target.displayTitle
                await scrapeAndStore(
                    book: target,
                    coverItem: result.coverItems[target.id],
                    query: nil,
                    lock: false,
                    allowDirectory: true
                )
                scrapeDone += 1
            }
            scraping = false
        }
        if generation == gen {
            scanning = false
            scraping = false
            activeRootId = nil
            progress = nil
            scrapeCurrent = ""
            // 清理已移出书架 / 已被合并吸收的旧书章节缓存
            chapterCache.sanitize(validBookIds: Set(store.books.map { $0.id }))
        }
    }

    /// 阶段 E：把扫描时拿到的章节条目写入章节缓存（首次点开书籍 0ms 秒开）。
    private func cacheBookItems(_ bookItems: [String: [MediaItem]]) {
        for (bookId, items) in bookItems where !items.isEmpty {
            chapterCache.save(bookId: bookId, items: items)
        }
    }

    // MARK: - 自定义封面（阶段 E：相册 / 图片链接 / 恢复自动刮削）

    /// 从相册选图：降采样 ≤ 800px JPEG 写入 `Application Support/TingShu/custom_covers/<hash>-<ts>.jpg`，
    /// 清理同书旧文件并锁定封面（`coverLocked = true`），不被自动扫描 / 重刮覆盖。
    func setCustomCover(bookId: String, imageData: Data) {
        guard let book = store.book(id: bookId) else { return }
        guard let image = CoverLoader.downsample(data: imageData, maxPixel: 800),
              let jpeg = image.jpegData(compressionQuality: 0.86) else {
            log.append("自定义封面失败：无法解码图片")
            return
        }
        let ts = Int(Date().timeIntervalSince1970 * 1000)
        let fileName = CustomCoverStore.fileName(bookId: bookId, timestampMs: ts)
        let fileURL = customCoversDir.appendingPathComponent(fileName)
        do {
            try FileManager.default.createDirectory(at: customCoversDir, withIntermediateDirectories: true)
            try jpeg.write(to: fileURL, options: [.atomic])
        } catch {
            log.append("自定义封面写入失败: \(error.localizedDescription)")
            return
        }
        removeOldCustomCovers(bookId: bookId, keeping: fileName)
        applyCustomCover(book: book, coverURL: fileURL.absoluteString, image: image)
        log.append("自定义封面已保存 \(fileName)")
    }

    /// 输入图片链接作为封面：直接锁定为自定义封面并触发 CoverLoader 拉取。
    func setCustomCoverURL(bookId: String, urlString: String) {
        guard let book = store.book(id: bookId) else { return }
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed), let scheme = url.scheme,
              scheme.lowercased() == "http" || scheme.lowercased() == "https" || url.isFileURL else {
            log.append("自定义封面链接无效")
            return
        }
        removeOldCustomCovers(bookId: bookId, keeping: nil)
        let provided = url.isFileURL ? Self.copiedCustomCoverFile(from: url, into: customCoversDir, bookId: bookId, log: log) : nil
        applyCustomCover(book: book, coverURL: provided ?? trimmed)
        log.append("自定义封面链接已应用 host=\(DiagnosticFormat.host(url))")
    }

    /// 「恢复自动刮削」：清掉自定义封面文件与锁定，重新走多源刮削链。
    func clearCustomCoverAndRescrape(bookId: String) {
        guard var book = store.book(id: bookId) else { return }
        let oldCover = book.coverURL
        removeOldCustomCovers(bookId: bookId, keeping: nil)
        covers.invalidate(coverURL: oldCover)
        book.coverURL = ""
        book.coverSource = .vector
        book.coverLocked = false
        book.scrapedAt = 0
        store.updateBook(book)
        rescrape(bookId: bookId)
        log.append("恢复自动刮削 \(book.displayTitle)")
    }

    private func applyCustomCover(book: Book, coverURL: String, image: UIImage? = nil) {
        var updated = book
        if updated.coverURL != coverURL {
            covers.invalidate(coverURL: updated.coverURL)
        }
        updated.coverURL = coverURL
        updated.coverSource = .custom
        updated.coverLocked = true
        let now = Date().timeIntervalSince1970 * 1000
        updated.scrapedAt = now
        store.updateBook(updated)
        syncAlbumMeta(updated, source: store.source(id: updated.sourceId), now: now)
        if let image {
            covers.setImage(image, for: coverURL)
        } else {
            covers.load(coverURL: coverURL)
        }
    }

    /// 清理同书旧的自定义封面文件（保留 `keeping`）。
    private func removeOldCustomCovers(bookId: String, keeping: String?) {
        let prefix = CustomCoverStore.filePrefix(bookId: bookId) + "-"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: customCoversDir.path) else { return }
        for name in names where name.hasPrefix(prefix) && name != keeping {
            try? FileManager.default.removeItem(at: customCoversDir.appendingPathComponent(name))
        }
    }

    /// 用户提供本地文件时复制进 custom_covers 持久目录（保持换签后可按文件名回退）。
    private static func copiedCustomCoverFile(from url: URL, into dir: URL, bookId: String, log: DiagnosticLog) -> String? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        let ts = Int(Date().timeIntervalSince1970 * 1000)
        let fileName = CustomCoverStore.fileName(bookId: bookId, timestampMs: ts)
        let dest = dir.appendingPathComponent(fileName)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: dest, options: [.atomic])
            return dest.absoluteString
        } catch {
            log.append("自定义封面复制失败: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - 刮削

    /// 手动重刮：传 query 即「改名重刮」（锁定 coverLocked，不被自动扫描覆盖）。
    func rescrape(bookId: String, query: String? = nil) {
        let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lock = !trimmed.isEmpty
        Task { [weak self] in
            guard let self, let book = self.store.book(id: bookId) else { return }
            await self.scrapeAndStore(
                book: book,
                coverItem: nil,
                query: lock ? trimmed : nil,
                lock: lock,
                allowDirectory: !lock
            )
        }
    }

    /// 浏览页 / 批量刮削面板目标刮削：与书库刮削共用阶段 C `CoverScraper` 多源有声书链；
    /// 目标命中 AlbumMeta 与 `store.books`（含分卷父书）时同步回填元数据与封面。
    @discardableResult
    func scrapeAlbumTarget(
        sourceId: String,
        sourceName: String,
        targetId: String,
        targetName: String,
        targetPath: String
    ) async -> CoverScrapeOutcome? {
        guard let source = store.source(id: sourceId) else { return nil }
        let effectiveName = LibraryScanner.isVolumeOrContainerName(targetName)
            ? LibraryScanner.effectiveBookName(folderName: targetName, dirPath: targetPath)
            : targetName
        let cleaned = ScrapeNaming.cleanBookTitle(effectiveName)
        let normalizedTargetId = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(targetId, sourceId: sourceId))
        let syntheticId = Book.makeId(sourceId: sourceId, dirId: normalizedTargetId)
        let synthetic = Book(
            sourceId: sourceId,
            rootId: "",
            dirId: normalizedTargetId,
            dirPath: targetPath,
            folderName: effectiveName,
            title: cleaned
        )
        let coverItem = await findCoverItem(book: synthetic, source: source)
        let coversDir = self.coversDir
        let resolver = self.resolver
        let dirProvider: @Sendable (Book) async -> String? = { _ in
            guard let item = coverItem else { return nil }
            return await DirectoryCoverCache.materialize(
                source: source,
                item: item,
                bookId: syntheticId,
                resolver: resolver,
                coversDir: coversDir
            )
        }
        let scraper = CoverScraper(directoryProvider: dirProvider)
        let outcome = await scraper.scrape(book: synthetic)
        let now = Date().timeIntervalSince1970 * 1000
        let metaId = targetId.isEmpty ? sourceId : targetId
        var record = store.albumMeta(srcId: sourceId, folderId: metaId)
            ?? AlbumMeta(srcId: sourceId, srcName: sourceName, id: metaId, path: targetPath, name: effectiveName)
        record.name = effectiveName
        record.path = targetPath
        if let t = outcome.title, !t.isEmpty {
            record.title = t
        } else if record.title.isEmpty || record.title == targetName || record.title == effectiveName {
            record.title = cleaned
        }
        if let a = outcome.author, !a.isEmpty { record.author = a }
        if let n = outcome.narrator, !n.isEmpty { record.narrator = n }
        if let d = outcome.desc, !d.isEmpty { record.desc = d }
        if let c = outcome.category, !c.isEmpty { record.category = c }
        if let m = outcome.metaSource, !m.isEmpty { record.metaSource = m }
        if let tags = outcome.tags, !tags.isEmpty { record.tags = tags }
        if let finished = outcome.isFinished { record.isFinished = finished }
        if let u = outcome.url, !u.isEmpty { record.url = u }
        let hasAnyMeta = outcome.title?.isEmpty == false
            || outcome.author?.isEmpty == false
            || outcome.narrator?.isEmpty == false
            || outcome.desc?.isEmpty == false
            || !outcome.coverURL.isEmpty
        if !outcome.coverURL.isEmpty {
            record.cover = outcome.coverURL
            record.coverFrom = outcome.coverSource.rawValue
        }
        record.failed = !hasAnyMeta
        record.at = now
        store.setAlbumMeta(record, srcId: sourceId, folderId: metaId)

        let matchedBook = store.book(id: syntheticId)
            ?? store.book(id: Book.makeId(sourceId: sourceId, dirId: targetId))
            ?? store.books.first { book in
                guard book.sourceId == sourceId, let volumes = book.volumeDirs else { return false }
                return volumes.contains { volume in
                    LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(volume.dirId, sourceId: sourceId)) == normalizedTargetId
                        || volume.dirId == targetId
                }
            }
        if var book = matchedBook {
            if let t = outcome.title, !t.isEmpty {
                book.title = t
            } else if book.title.isEmpty || book.title == targetName {
                book.title = cleaned
            }
            if let a = outcome.author, !a.isEmpty { book.author = a }
            if let n = outcome.narrator, !n.isEmpty { book.narrator = n }
            if let d = outcome.desc, !d.isEmpty { book.desc = d }
            if let c = outcome.category, !c.isEmpty { book.category = c }
            if let m = outcome.metaSource, !m.isEmpty { book.metaSource = m }
            if let tags = outcome.tags, !tags.isEmpty { book.tags = tags }
            if let finished = outcome.isFinished { book.isFinished = finished }
            if !outcome.coverURL.isEmpty {
                book.coverURL = outcome.coverURL
                book.coverSource = outcome.coverSource
            } else if book.coverURL.isEmpty {
                book.coverSource = .vector
            }
            book.scrapedAt = now
            store.updateBook(book)
        }
        if !outcome.coverURL.isEmpty { covers.load(coverURL: outcome.coverURL) }
        log.append("批量刮削 \(effectiveName) cover=\(outcome.coverSource.rawValue) meta=\(outcome.metaSource ?? "-")")
        return outcome
    }

    // MARK: - 手动刮削（任意关键词 → 候选 → 写入 / 清空字段）

    /// 任意关键词搜索：返回多源候选列表，由 UI 展示（来源/书名/作者/演播/集数/封面）供用户选择。
    func searchManualCandidates(keyword: String) async -> [AudiobookHit] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return [] }
        let scraper = AudiobookScraper()
        log.append("手动刮削搜索 \(kw)")
        return await scraper.searchCandidates(keyword: kw)
    }

    /// 把选中的候选写入书籍字段（标题/作者/演播/简介/分类/标签/完结/封面），并锁定封面避免自动覆盖。
    func applyManualScrape(bookId: String, candidate: AudiobookHit, lockCover: Bool = true) {
        guard let current = store.book(id: bookId) else { return }
        let oldCover = current.coverURL
        let now = Date().timeIntervalSince1970 * 1000
        let updated = ManualScrape.apply(candidate: candidate, to: current, now: now, lockCover: lockCover)
        if !oldCover.isEmpty, oldCover != updated.coverURL {
            covers.invalidate(coverURL: oldCover)
        }
        store.updateBook(updated)
        syncAlbumMeta(updated, source: store.source(id: updated.sourceId), now: now)
        if !updated.coverURL.isEmpty {
            covers.load(coverURL: updated.coverURL)
        }
        log.append("手动刮削写入 \(updated.displayTitle) src=\(candidate.source.rawValue) 集=\(candidate.trackCount)")
    }

    /// 清空当前书的刮削字段（恢复为目录名清洗标题与矢量封面，解除锁定）。
    func clearManualScrapeFields(bookId: String) {
        guard let current = store.book(id: bookId) else { return }
        let oldCover = current.coverURL
        let now = Date().timeIntervalSince1970 * 1000
        let updated = ManualScrape.cleared(current, now: now)
        if !oldCover.isEmpty { covers.invalidate(coverURL: oldCover) }
        store.updateBook(updated)
        let metaId = current.dirId.isEmpty ? current.sourceId : current.dirId
        store.removeAlbumMeta(srcId: current.sourceId, folderId: metaId)
        log.append("手动刮削清空 \(updated.displayTitle)")
    }

    // MARK: - 手动文件夹合并（多选目录 → 一本 → 一次刮削 → 可撤销拆分）

    /// 把多选目录按给定顺序合并为一本书并立即刮削一次；返回合并书 id。
    @discardableResult
    func mergeFolders(
        sourceId: String,
        parentPath: String,
        title: String,
        selections: [FolderMergeSelection],
        parentDirId: String? = nil
    ) async -> String? {
        guard let source = store.source(id: sourceId), selections.count >= 2 else { return nil }
        if scanning || scraping {
            log.append("手动合并跳过：正在扫描/刮削")
            return nil
        }
        var volumes: [BookVolume] = []
        var totalSize: Int64 = 0
        var orderedItems: [MediaItem] = []
        for sel in selections {
            let dirId = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(sel.dirId, sourceId: sourceId))
            let items = await collectMergeAudio(source: source, dirId: dirId, depth: 2, visited: [])
            orderedItems.append(contentsOf: items)
            let size = items.reduce(Int64(0)) { $0 + max(0, $1.size) }
            let dirPath = sel.dirPath.isEmpty
                ? LibraryScanner.childDirPath(parent: parentPath, childName: sel.name)
                : sel.dirPath
            volumes.append(BookVolume(dirId: sel.dirId, dirPath: dirPath, name: sel.name, trackCount: items.count))
            totalSize += size
        }
        guard volumes.contains(where: { $0.trackCount > 0 }) else {
            log.append("手动合并无音频 \(title)")
            return nil
        }
        let now = Date().timeIntervalSince1970 * 1000
        let folderTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (selections.first?.name ?? "合并书")
            : title
        let merged = ManualFolderMerge.makeMergedBook(
            sourceId: sourceId,
            parentPath: parentPath,
            title: folderTitle,
            volumes: volumes,
            coverItemId: nil,
            totalSize: totalSize,
            now: now
        )
        let rawIds = Set(volumes.map { $0.dirId })
        let normalizedIds = Set(volumes.map { LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId($0.dirId, sourceId: sourceId)) })
        let previous = store.books.filter { book in
            guard book.sourceId == sourceId else { return false }
            if rawIds.contains(book.dirId) { return true }
            let key = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(book.dirId, sourceId: sourceId))
            return normalizedIds.contains(key)
        }
        let resolvedParentDirId = parentDirId ?? store.books.first {
            $0.sourceId == sourceId && $0.dirPath == parentPath && $0.id != merged.id
        }?.dirId
        let originalRootId = resolveOriginalRootId(sourceId: sourceId, parentPath: parentPath, previous: previous)
        let record = ManualBookMerge(
            id: merged.id,
            sourceId: sourceId,
            mergedBookId: merged.id,
            volumeDirIds: volumes.map { $0.dirId },
            previousBooks: previous,
            createdAt: now,
            parentDirId: resolvedParentDirId,
            originalRootId: originalRootId
        )
        store.addManualMerge(book: merged, record: record)
        // 合并书没有经过扫描缓存：把本次按选中卷序收集到的章节直接落盘，首次点开详情不再现场逐卷拉取。
        // JSON 编码与写盘放到主线程外，避免合并完成瞬间卡住界面；合并流程仍等待写盘完成后再返回。
        if !orderedItems.isEmpty {
            let cache = chapterCache
            let mergedId = merged.id
            let itemsToCache = orderedItems
            _ = await Task.detached(priority: .utility) {
                cache.save(bookId: mergedId, items: itemsToCache)
            }.value
        }
        log.append("手动合并 \(merged.displayTitle) 卷=\(volumes.count) 集=\(merged.trackCount) 旧书=\(previous.count) parent=\(resolvedParentDirId ?? "-") root=\(originalRootId ?? "-")")
        scraping = true
        scrapeTotal = 1
        scrapeDone = 0
        scrapeCurrent = merged.displayTitle
        await scrapeAndStore(book: merged, coverItem: nil, query: nil, lock: false, allowDirectory: true, preserveTitle: true)
        scrapeDone = 1
        scraping = false
        scrapeCurrent = ""
        return merged.id
    }

    /// 合并书所属书库根：优先沿用被吸收旧书的 rootId，其次按父目录路径匹配已绑定书库根（最长前缀）。
    private func resolveOriginalRootId(sourceId: String, parentPath: String, previous: [Book]) -> String? {
        if let existingRoot = previous.map({ $0.rootId }).first(where: {
            !$0.isEmpty && $0 != ManualFolderMerge.rootId
        }) {
            return existingRoot
        }
        let roots = store.libraryRoots.filter { $0.sourceId == sourceId }
        guard !roots.isEmpty else { return nil }
        let parent = "/" + parentPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let matched = roots.filter { root in
            let trimmed = root.dirPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if trimmed.isEmpty { return true }
            let rp = "/" + trimmed
            return parent == rp || parent.hasPrefix(rp + "/")
        }.max { $0.dirPath.count < $1.dirPath.count }
        if let matched { return matched.id }
        // 夸克条目不携带路径（item.path 为空）时无法按路径判定；仅单一书库根时无歧义可用
        return roots.count == 1 ? roots.first?.id : nil
    }

    /// 撤销手动合并：移除合并书，恢复合并前的独立书；对原本不是独立书的分卷补回单项条目。
    @discardableResult
    func splitManualMerge(bookId: String) -> Bool {
        guard let record = store.manualMerge(bookId: bookId),
              let merged = store.book(id: bookId) else { return false }
        let now = Date().timeIntervalSince1970 * 1000
        let previousIds = Set(record.previousBooks.map { $0.id })
        let restored = ManualFolderMerge.individualBooks(record: record, mergedBook: merged, now: now)
            .filter { !previousIds.contains($0.id) && store.book(id: $0.id) == nil }
        store.removeManualMerge(bookId: bookId)
        chapterCache.invalidate(bookId: bookId)
        for item in restored {
            store.updateBook(item)
        }
        log.append("手动拆分 \(merged.displayTitle) 卷=\(merged.volumeDirs?.count ?? 0) 恢复=\(record.previousBooks.count + restored.count)")
        return true
    }

    private func collectMergeAudio(source: Source, dirId: String, depth: Int, visited: Set<String>) async -> [MediaItem] {
        let key = dirId.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty || visited.contains(key) { return [] }
        guard let result = try? await resolver.listAll(source: source, dirId: dirId) else { return [] }
        var out = MediaSorter.audioList(result.items)
        guard depth > 0 else { return out }
        var next = visited
        next.insert(key)
        // 保留合并前扫描口径、跳过辅助目录（封面/文本/字幕等），遍历顺序同 MediaResolver.collectAudio。
        let subs = MediaSorter.browseSort(result.items.filter {
            $0.dir && !LibraryScanner.isJunkDirectory($0.name) && !LibraryScanner.isAuxiliaryDirectoryName($0.name)
        })
        for sub in subs {
            if Task.isCancelled { break }
            let subId = LibraryScanner.childDirId(sub)
            if subId == dirId { continue }
            out.append(contentsOf: await collectMergeAudio(source: source, dirId: subId, depth: depth - 1, visited: next))
        }
        return out
    }

    private func scrapeAndStore(book: Book, coverItem: MediaItem?, query: String?, lock: Bool, allowDirectory: Bool, preserveTitle: Bool = false) async {
        guard let source = store.source(id: book.sourceId) else { return }
        let current = store.book(id: book.id) ?? book
        let item: MediaItem?
        if let coverItem {
            item = coverItem
        } else if allowDirectory {
            item = await findCoverItem(book: current, source: source)
        } else {
            item = nil
        }

        let coversDir = self.coversDir
        let resolver = self.resolver
        let dirProvider: @Sendable (Book) async -> String? = { _ in
            guard allowDirectory, let item else { return nil }
            return await DirectoryCoverCache.materialize(
                source: source,
                item: item,
                bookId: current.id,
                resolver: resolver,
                coversDir: coversDir
            )
        }
        let scraper = CoverScraper(directoryProvider: dirProvider)
        let overrideCandidates: [String]? = {
            guard let q = query?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty else { return nil }
            return [q]
        }()

        // 手动重刮允许覆盖已锁定条目；CoverScraper 内部仍对 coverLocked 严格保护
        var input = current
        input.coverLocked = false
        let outcome = await scraper.scrape(book: input, candidates: overrideCandidates)

        var updated = current
        if preserveTitle {
            // 手动合并时用户已自定义书名：只回填作者/演播/简介/分类/封面，不覆盖书名
        } else if outcome.baikeHit {
            if let t = outcome.title, !t.isEmpty {
                updated.title = t
            } else if let oq = overrideCandidates?.first {
                updated.title = ScrapeNaming.cleanBookTitle(oq)
            }
        } else if let oq = overrideCandidates?.first {
            updated.title = ScrapeNaming.cleanBookTitle(oq)
        }
        // 阶段 C：有声书多源文本元数据（喜马拉雅 / 蜻蜓 FM / 微信读书 / 百度百科）回填
        if let a = outcome.author, !a.isEmpty { updated.author = a }
        if let n = outcome.narrator, !n.isEmpty { updated.narrator = n }
        if let d = outcome.desc, !d.isEmpty { updated.desc = d }
        if let c = outcome.category, !c.isEmpty { updated.category = c }
        if let m = outcome.metaSource, !m.isEmpty { updated.metaSource = m }
        if let tags = outcome.tags, !tags.isEmpty { updated.tags = tags }
        if let finished = outcome.isFinished { updated.isFinished = finished }
        if !outcome.coverURL.isEmpty {
            updated.coverURL = outcome.coverURL
            updated.coverSource = outcome.coverSource
        } else if updated.coverURL.isEmpty {
            updated.coverSource = .vector
        }
        if let item { updated.coverItemId = item.id }
        let now = Date().timeIntervalSince1970 * 1000
        updated.scrapedAt = now
        if lock { updated.coverLocked = true }
        store.updateBook(updated)
        syncAlbumMeta(updated, source: source, now: now)
        if !updated.coverURL.isEmpty {
            covers.load(coverURL: updated.coverURL)
        }
        log.append("书库刮削 \(updated.displayTitle) cover=\(updated.coverSource.rawValue) meta=\(updated.metaSource ?? "-") baike=\(outcome.baikeHit) title=\(preserveTitle ? "preserved" : "auto")")
    }

    /// 把刮削出的 author / narrator / desc / category / metaSource 同步落盘到 AlbumMeta（旧页面 / 备份兼容）。
    private func syncAlbumMeta(_ book: Book, source: Source?, now: Double) {
        let metaId = book.dirId.isEmpty ? (source?.id ?? book.sourceId) : book.dirId
        var record = store.albumMeta(srcId: book.sourceId, folderId: metaId)
            ?? AlbumMeta(srcId: book.sourceId, srcName: source?.name ?? "", id: metaId, path: book.dirPath, name: book.folderName)
        record.name = book.folderName
        record.path = book.dirPath
        record.title = book.displayTitle
        record.author = book.author
        record.narrator = book.narrator
        record.desc = book.desc
        record.category = book.category
        record.metaSource = book.metaSource
        record.tags = book.tags
        record.isFinished = book.isFinished
        if !book.coverURL.isEmpty {
            record.cover = book.coverURL
            if record.coverFrom == nil || book.coverSource == .custom {
                record.coverFrom = book.coverSource.rawValue
            }
        }
        record.failed = false
        record.at = now
        store.setAlbumMeta(record, srcId: book.sourceId, folderId: metaId)
    }

    private func findCoverItem(book: Book, source: Source) async -> MediaItem? {
        do {
            let items = try await resolver.listAll(source: source, dirId: book.dirId).items
            if let id = book.coverItemId, let match = items.first(where: { $0.id == id }) {
                return match
            }
            return MediaSorter.pickFolderCover(items)
        } catch {
            return nil
        }
    }
}
