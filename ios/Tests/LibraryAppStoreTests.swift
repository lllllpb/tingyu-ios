import AVFoundation
import XCTest
@testable import TingShu

/// 阶段 B：AppStore 书库持久化 / 迁移 / 级联 / 备份（依赖 Combine，仅 iOS 单测）。
final class LibraryAppStoreTests: XCTestCase {

    @MainActor
    private func makeStore(prefix: String) -> (AppStore, PersistenceStore, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        let persistence = PersistenceStore(root: root)
        let store = AppStore(persistence: persistence, keychain: KeychainHelper(service: "ts-test-\(UUID().uuidString)"))
        return (store, persistence, root)
    }

    @MainActor
    func testFirstReloadMigratesMetaToBooksAndWritesFile() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ts-mig-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let persistence = PersistenceStore(root: root)
        let source = Source(id: "s1", type: .webdav, name: "源1")
        persistence.save([source], to: PersistenceStore.Name.sources)
        var meta = AlbumMeta(srcId: "s1", srcName: "源1", id: "d1", path: "音书/书1", name: "书1")
        meta.title = "迁移书名"
        meta.author = "作者"
        meta.cover = "http://x/c.jpg"
        meta.at = 1000
        var failed = AlbumMeta(srcId: "s1", srcName: "源1", id: "d2", path: "音书/失败", name: "失败书")
        failed.failed = true
        persistence.save(["s1|d1": meta, "s1|d2": failed], to: PersistenceStore.Name.meta)

        let store = AppStore(persistence: persistence, keychain: KeychainHelper(service: "ts-test-\(UUID().uuidString)"))
        XCTAssertEqual(store.books.count, 1)
        XCTAssertEqual(store.books.first?.id, "s1|d1")
        XCTAssertEqual(store.books.first?.title, "迁移书名")
        XCTAssertEqual(store.books.first?.coverSource, .baike)
        XCTAssertTrue(persistence.exists(PersistenceStore.Name.books))
    }

    @MainActor
    func testRemoveSourceCascadesLibraryRootsAndBooks() {
        let (store, persistence, root) = makeStore(prefix: "ts-cascade")
        defer { try? FileManager.default.removeItem(at: root) }
        store.addSource(Source(id: "s1", type: .webdav, name: "源1"))
        store.addSource(Source(id: "s2", type: .webdav, name: "源2"))
        let r1 = store.bindLibraryRoot(sourceId: "s1", dirId: "", dirPath: "", displayName: "书库1")
        let r2 = store.bindLibraryRoot(sourceId: "s2", dirId: "", dirPath: "", displayName: "书库2")
        store.updateBook(Book(sourceId: "s1", rootId: r1.id, dirId: "d1", folderName: "书1"))
        store.updateBook(Book(sourceId: "s2", rootId: r2.id, dirId: "d2", folderName: "书2"))

        store.removeSource(id: "s1")
        XCTAssertEqual(store.libraryRoots.map { $0.id }, [r2.id])
        XCTAssertEqual(store.books.map { $0.sourceId }, ["s2"])
        XCTAssertEqual(persistence.load([LibraryRoot].self, from: PersistenceStore.Name.libraryRoots)?.count, 1)
        XCTAssertEqual(persistence.load([Book].self, from: PersistenceStore.Name.books)?.count, 1)
    }

    @MainActor
    func testBindLibraryRootDedupesAndRemoveRootCascadesBooks() {
        let (store, _, root) = makeStore(prefix: "ts-bind")
        defer { try? FileManager.default.removeItem(at: root) }
        let a = store.bindLibraryRoot(sourceId: "s1", dirId: "0", dirPath: "", displayName: "书库")
        let b = store.bindLibraryRoot(sourceId: "s1", dirId: "", dirPath: "新路径", displayName: "新名字")
        XCTAssertEqual(a.id, b.id)
        XCTAssertEqual(store.libraryRoots.count, 1)
        XCTAssertEqual(store.libraryRoots.first?.dirPath, "新路径")
        XCTAssertEqual(store.libraryRoots.first?.displayName, "新名字")

        store.updateBook(Book(sourceId: "s1", rootId: a.id, dirId: "d1", folderName: "书1"))
        store.updateBook(Book(sourceId: "s1", rootId: "other-root", dirId: "d2", folderName: "别的书"))
        store.removeLibraryRoot(id: a.id)
        XCTAssertTrue(store.libraryRoots.isEmpty)
        XCTAssertEqual(store.books.map { $0.dirId }, ["d2"])
    }

    @MainActor
    func testBackupIncludesLibraryAndAcceptsOldPayloadWithoutFields() throws {
        let (store, _, root) = makeStore(prefix: "ts-backup-b")
        defer { try? FileManager.default.removeItem(at: root) }
        store.addSource(Source(id: "s1", type: .webdav, name: "源1"))
        let lr = store.bindLibraryRoot(sourceId: "s1", dirId: "", dirPath: "", displayName: "书库")
        store.updateBook(Book(sourceId: "s1", rootId: lr.id, dirId: "d1", folderName: "书1", title: "书1标题", coverURL: "https://img/c.jpg", coverSource: .sogou, scrapedAt: 10))
        let backup = BackupManager(store: store)
        let data = try backup.encode(includeSecrets: false)
        let payload = try backup.decode(data)
        XCTAssertEqual(payload.libraryRoots?.count, 1)
        XCTAssertEqual(payload.books?.count, 1)

        // 去掉阶段 B 字段模拟阶段 A 旧备份 → 仍可解码并导入
        var obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        obj.removeValue(forKey: "libraryRoots")
        obj.removeValue(forKey: "books")
        let legacyData = try JSONSerialization.data(withJSONObject: obj)
        let legacy = try backup.decode(legacyData)
        XCTAssertNil(legacy.libraryRoots)
        XCTAssertNil(legacy.books)
        let summary = try backup.importData(legacyData, mode: .merge)
        XCTAssertEqual(summary.books, 1)

        // 清空后从完整备份恢复
        store.removeBook(id: "s1|d1")
        store.removeLibraryRoot(id: lr.id)
        let replaceSummary = try backup.importData(data, mode: .replace)
        XCTAssertEqual(replaceSummary.libraryRoots, 1)
        XCTAssertEqual(replaceSummary.books, 1)
        XCTAssertEqual(store.books.first?.coverSource, .sogou)
    }

    @MainActor
    func testExitPlayerToShelfPopsToRootAndSelectsShelfTab() {
        let router = AppRouter()
        router.selectedTab = 1
        let seed = BrowseSeed(srcId: "s1", dirId: "d1", dirPath: "音书/书1", folder: "书1")
        router.openBrowseAndPlayer(seed)
        XCTAssertEqual(router.path, [.browse(seed), .player])
        XCTAssertTrue(router.isPlayerOnTop)
        router.exitPlayerToShelf()
        XCTAssertTrue(router.path.isEmpty)
        XCTAssertEqual(router.selectedTab, 0)
    }

    @MainActor
    func testClosePlayerPopsOnlyPlayerKeepingPreviousPage() {
        let router = AppRouter()
        router.selectedTab = 1
        router.openBookDetail("s1|d1")
        router.openPlayer()
        XCTAssertEqual(router.path, [.bookDetail(bookId: "s1|d1"), .player])
        router.closePlayer()
        XCTAssertEqual(router.path, [.bookDetail(bookId: "s1|d1")])
        XCTAssertEqual(router.selectedTab, 1)

        let seed = BrowseSeed(srcId: "s1", dirId: "d1", dirPath: "音书/书1", folder: "书1")
        router.openBrowse(seed)
        router.openPlayer()
        XCTAssertEqual(router.path.last, .player)
        router.closePlayer()
        XCTAssertEqual(router.path.last, .browse(seed))
        XCTAssertEqual(router.selectedTab, 1)
        // 再次 close 不越界
        router.closePlayer()
        XCTAssertEqual(router.path.last, .browse(seed))
    }

    @MainActor
    func testOpenBookDetailPushesAndReusesTop() {
        let router = AppRouter()
        router.openBookDetail("s1|d1")
        XCTAssertEqual(router.path, [.bookDetail(bookId: "s1|d1")])
        router.openBookDetail("s1|d1")
        XCTAssertEqual(router.path.count, 1)
        router.openBookDetail("s1|d2")
        XCTAssertEqual(router.path, [.bookDetail(bookId: "s1|d2")])
        router.openBrowse(BrowseSeed(srcId: "s1", dirId: "d1", dirPath: "p", folder: "书"))
        XCTAssertEqual(router.path.count, 2)
    }


    @MainActor
    func testManualFolderMergePersistsAndUndoRestoresBooks() {
        let (store, persistence, root) = makeStore(prefix: "ts-manual-merge")
        defer { try? FileManager.default.removeItem(at: root) }
        store.addSource(Source(id: "s1", type: .webdav, name: "源1"))
        let b1 = Book(id: "s1|d1", sourceId: "s1", rootId: "r1", dirId: "d1", folderName: "书A", title: "书A", trackCount: 2)
        let b2 = Book(id: "s1|d2", sourceId: "s1", rootId: "r1", dirId: "d2", folderName: "书B", title: "书B", trackCount: 3)
        store.updateBook(b1)
        store.updateBook(b2)
        let mergedBook = ManualFolderMerge.makeMergedBook(
            sourceId: "s1",
            parentPath: "音书/有声",
            title: "合集",
            volumes: [
                BookVolume(dirId: "d1", dirPath: "音书/有声/书A", name: "书A", trackCount: 2),
                BookVolume(dirId: "d2", dirPath: "音书/有声/书B", name: "书B", trackCount: 3)
            ],
            coverItemId: nil,
            totalSize: 0,
            now: 1000
        )
        let record = ManualBookMerge(
            id: mergedBook.id,
            sourceId: "s1",
            mergedBookId: mergedBook.id,
            volumeDirIds: ["d1", "d2"],
            previousBooks: [b1, b2],
            createdAt: 1000
        )
        store.addManualMerge(book: mergedBook, record: record)
        XCTAssertEqual(store.books.map { $0.id }, [mergedBook.id])
        XCTAssertEqual(store.manualMerge(bookId: mergedBook.id)?.volumeDirIds, ["d1", "d2"])

        let reloaded = AppStore(persistence: persistence, keychain: KeychainHelper(service: "ts-test-\(UUID().uuidString)"))
        XCTAssertEqual(reloaded.manualMerge(bookId: mergedBook.id)?.previousBooks.count, 2)
        XCTAssertEqual(reloaded.books.map { $0.id }, [mergedBook.id])

        // 重扫时被合并吸收的旧目录不重新出现
        reloaded.applyScan(rootId: "r1", scanned: [b1, b2], scannedAt: 2000)
        XCTAssertEqual(reloaded.books.map { $0.id }, [mergedBook.id])

        let removed = reloaded.removeManualMerge(bookId: mergedBook.id)
        XCTAssertEqual(removed?.previousBooks.count, 2)
        XCTAssertEqual(Set(reloaded.books.map { $0.id }), Set(["s1|d1", "s1|d2"]))
        XCTAssertNil(reloaded.manualMerge(bookId: mergedBook.id))
    }

    @MainActor
    func testRestoredSessionTogglePlayPauseConfiguresPlaybackAudioSession() throws {
        let (store, _, root) = makeStore(prefix: "ts-bg-session")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = AVAudioSession.sharedInstance()
        if (try? session.setCategory(.soloAmbient, mode: .default, options: [])) != nil {
            XCTAssertEqual(session.category, .soloAmbient)
        }

        let audioFile = root.appendingPathComponent("001.wav")
        try Data().write(to: audioFile)
        store.addSource(Source(id: "s-local", type: .local, name: "本地"))
        store.setAlbumMeta(
            AlbumMeta(srcId: "s-local", srcName: "本地", id: "d1", path: root.path, name: "测试书"),
            srcId: "s-local",
            folderId: "d1"
        )
        let item = MediaItem(id: "i1", name: "001.wav", dir: false, path: audioFile.path, size: 0, mtime: 0, ext: "wav")
        store.saveQueue(QueueSnapshot(srcId: "s-local", folder: "测试书", idx: 0, dirId: "d1", dirPath: root.path, items: [item]))

        let log = DiagnosticLog()
        let cache = AudioCacheManager(root: root.appendingPathComponent("cache", isDirectory: true))
        let quark = QuarkClient(log: log)
        let resolver = MediaResolver(quark: quark)
        let proxy = LocalCacheProxy(cache: cache, quark: quark, log: log)
        let player = AudioPlayerController(
            store: store,
            resolver: resolver,
            proxy: proxy,
            cache: cache,
            log: log,
            sleepTimer: SleepTimerController()
        )
        defer {
            player.stop()
            proxy.stop()
        }

        player.restoreLastSession()
        XCTAssertEqual(player.queue.count, 1)

        // 冷启动后直接点底部迷你播放器播放（togglePlayPause -> playIndex）必须切换为 .playback/.spokenAudio
        player.togglePlayPause()
        XCTAssertEqual(session.category, .playback)
        XCTAssertEqual(session.mode, .spokenAudio)
    }
}
