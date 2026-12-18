import Foundation
import Combine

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

    private var scanTask: Task<Void, Never>?
    private var generation = 0

    init(store: AppStore, resolver: MediaResolver, covers: CoverLoader, cache: AudioCacheManager, log: DiagnosticLog, supportRoot: URL) {
        self.store = store
        self.resolver = resolver
        self.covers = covers
        self.cache = cache
        self.log = log
        self.coversDir = supportRoot.appendingPathComponent("library_covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: coversDir, withIntermediateDirectories: true)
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

    private func scrapeAndStore(book: Book, coverItem: MediaItem?, query: String?, lock: Bool, allowDirectory: Bool) async {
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
        if outcome.baikeHit {
            if let t = outcome.title, !t.isEmpty {
                updated.title = t
            } else if let oq = overrideCandidates?.first {
                updated.title = ScrapeNaming.cleanBookTitle(oq)
            }
            if let a = outcome.author, !a.isEmpty { updated.author = a }
            if let d = outcome.desc, !d.isEmpty { updated.desc = d }
        } else if let oq = overrideCandidates?.first {
            updated.title = ScrapeNaming.cleanBookTitle(oq)
        }
        if !outcome.coverURL.isEmpty {
            updated.coverURL = outcome.coverURL
            updated.coverSource = outcome.coverSource
        } else if updated.coverURL.isEmpty {
            updated.coverSource = .vector
        }
        if let item { updated.coverItemId = item.id }
        updated.scrapedAt = Date().timeIntervalSince1970 * 1000
        if lock { updated.coverLocked = true }
        store.updateBook(updated)
        if !updated.coverURL.isEmpty {
            covers.load(coverURL: updated.coverURL)
        }
        log.append("书库刮削 \(updated.displayTitle) cover=\(updated.coverSource.rawValue) baike=\(outcome.baikeHit)")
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
