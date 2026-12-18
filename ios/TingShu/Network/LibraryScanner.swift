import Foundation

/// 目录列表抽象：真实实现是 `MediaResolver`，Linux 单测注入假目录树。
protocol DirectoryListing {
    func list(source: Source, dirId: String) async throws -> [MediaItem]
}

extension MediaResolver: DirectoryListing {
    func list(source: Source, dirId: String) async throws -> [MediaItem] {
        try await listAll(source: source, dirId: dirId).items
    }
}

/// 扫描进度（供 UI 展示与取消判断）。
struct ScanProgress: Equatable {
    var scannedDirs: Int
    var foundBooks: Int
    var currentPath: String
}

struct LibraryScanResult {
    var books: [Book]
    var scannedDirs: Int
    var failures: [String]
    /// book.id → 同目录封面图（传给 CoverScraper 一级目录封面）
    var coverItems: [String: MediaItem]
}

/// 递归叶子目录扫描器：
/// - 当前目录直接含音频 → 收拢为 1 本书，不再向下拆；
/// - 当前目录无音频但有子目录 → 继续下钻；
/// - 忽略隐藏目录与 `@eaDir` / `__MACOSX` / `Thumbs` / `Covers` 等杂项目录；
/// - `maxDepth`（默认 4）+ `visited` 防环 + `Task.isCancelled` 协作取消。
final class LibraryScanner {
    static let defaultMaxDepth = 4
    static let junkDirNames: Set<String> = [
        "@eadir", "__macosx", "thumbs", "covers", "$recycle.bin", "#recycle", "@recycle",
        "lost+found", "system volume information", "node_modules"
    ]

    let listing: DirectoryListing

    init(listing: DirectoryListing) {
        self.listing = listing
    }

    static func isJunkDirectory(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.hasPrefix(".") { return true }
        return junkDirNames.contains(trimmed.lowercased())
    }

    /// 子目录的稳定 dirId：夸克取 fid（path 为空），WebDAV 取相对路径，本地取绝对路径。
    static func childDirId(_ item: MediaItem) -> String {
        item.path.isEmpty ? item.id : item.path
    }

    static func isRootDirId(_ dirId: String, sourceId: String) -> Bool {
        let t = dirId.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty || t == sourceId || t == "0" || t == "/"
    }

    /// 单本入库的独立 rootId 前缀：不与任何 LibraryRoot 冲突，也不被其他书库根扫描误删。
    static func singleRootId(sourceId: String, dirId: String) -> String {
        let canonical = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(dirId, sourceId: sourceId))
        return "single-" + String(MD5.hex("\(sourceId)|\(canonical)").prefix(12))
    }

    static func childDirPath(parent: String, childName: String) -> String {
        parent.isEmpty ? childName : parent + "/" + childName
    }

    /// 分卷目录命名判定（纯逻辑）：纯数字区间 / 第1-400集 / 卷一 / 卷1 / 上中下 / CD1 / Disc 1 / Part 1 / Vol.1。
    static func isVolumeDirectoryName(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let compact = trimmed.lowercased().replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
        let literals: Set<String> = ["上", "中", "下", "上卷", "中卷", "下卷", "上册", "中册", "下册", "上中下", "上中下册"]
        if literals.contains(compact) { return true }
        let patterns: [String] = [
            "^第?[0-9一二三四五六七八九十百零]+[-~～—–_－][0-9一二三四五六七八九十百零]+(?:集|回|章|卷|部)?$",
            "^第?[0-9一二三四五六七八九十百零]+[卷部册集回章]$",
            "^[卷部册][0-9一二三四五六七八九十百零]+$",
            "^(?:cd|disc|disk|part|vol|volume|chapter|ch)\\.?[0-9一二三四五六七八九十百零]+$"
        ]
        for pattern in patterns where compact.range(of: pattern, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    private static func visitedKey(_ dirId: String, sourceId: String) -> String {
        let t = dirId.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t == sourceId || t == "0" || t == "/" { return "__root__" }
        return t
    }

    func scan(
        root: LibraryRoot,
        source: Source,
        progress: ((ScanProgress) -> Void)? = nil,
        now: Double = Date().timeIntervalSince1970 * 1000
    ) async -> LibraryScanResult {
        let state = ScanState(root: root, source: source, now: now, listing: listing, progress: progress)
        let basePath: String
        if !root.dirPath.isEmpty {
            basePath = root.dirPath
        } else if !root.displayName.isEmpty {
            basePath = root.displayName
        } else {
            basePath = source.name
        }
        let rootName = root.displayName.isEmpty ? source.name : root.displayName
        await state.walk(dirId: root.dirId, displayPath: basePath, name: rootName, depth: 0)
        return LibraryScanResult(
            books: state.books,
            scannedDirs: state.scannedDirs,
            failures: state.failures,
            coverItems: state.coverItems
        )
    }

    /// 增量合并：按 Book.id 保留已刮削字段（coverLocked == true 严格不动），
    /// 更新 trackCount / totalSize / dirPath，移除该 root 下已消失的孤儿书。
    static func merge(scanned: [Book], existing: [Book], rootId: String) -> [Book] {
        var existingByID: [String: Book] = [:]
        for b in existing { existingByID[b.id] = b }
        var out: [Book] = []
        for var b in scanned {
            // 单本入库的独立 rootId 在后续整库扫描中保持粘性，避免被其他书库根重新归属或误删
            if let old = existingByID[b.id], old.rootId != rootId,
               old.rootId.hasPrefix("single-") || rootId.hasPrefix("single-") {
                b.rootId = old.rootId
            } else {
                b.rootId = rootId
            }
            if let old = existingByID[b.id] {
                if old.discoveredAt > 0 { b.discoveredAt = old.discoveredAt }
                if old.coverLocked || old.scrapedAt > 0 {
                    b.title = old.title.isEmpty ? b.title : old.title
                    b.author = old.author
                    b.narrator = old.narrator
                    b.desc = old.desc
                    b.category = old.category
                    b.metaSource = old.metaSource
                    b.tags = old.tags
                    b.isFinished = old.isFinished
                    b.scrapedAt = old.scrapedAt
                    if old.coverLocked {
                        // 手动改名/换封后严格不动
                        b.coverURL = old.coverURL
                        b.coverSource = old.coverSource
                        b.coverItemId = old.coverItemId
                        b.coverLocked = true
                    } else if !old.coverURL.isEmpty || old.coverSource != .vector {
                        b.coverURL = old.coverURL
                        b.coverSource = old.coverSource
                        b.coverItemId = old.coverItemId ?? b.coverItemId
                    }
                }
            }
            out.append(b)
        }
        let scannedIDs = Set(out.map { $0.id })
        let keptOthers = existing.filter { $0.rootId != rootId && !scannedIDs.contains($0.id) }
        return keptOthers + out
    }
}

private final class ScanState {
    let root: LibraryRoot
    let source: Source
    let now: Double
    let listing: DirectoryListing
    let progress: ((ScanProgress) -> Void)?

    var books: [Book] = []
    var coverItems: [String: MediaItem] = [:]
    var failures: [String] = []
    var scannedDirs = 0
    var visited = Set<String>()

    init(root: LibraryRoot, source: Source, now: Double, listing: DirectoryListing, progress: ((ScanProgress) -> Void)?) {
        self.root = root
        self.source = source
        self.now = now
        self.listing = listing
        self.progress = progress
    }

    func walk(dirId: String, displayPath: String, name: String, depth: Int) async {
        if Task.isCancelled { return }
        let key = LibraryScanner.isRootDirId(dirId, sourceId: source.id)
            ? "__root__"
            : dirId.trimmingCharacters(in: .whitespacesAndNewlines)
        if visited.contains(key) { return }
        visited.insert(key)

        scannedDirs += 1
        progress?(ScanProgress(scannedDirs: scannedDirs, foundBooks: books.count, currentPath: displayPath))

        let items: [MediaItem]
        do {
            items = try await listing.list(source: source, dirId: dirId)
        } catch {
            if Task.isCancelled { return }
            failures.append("\(displayPath): \(error.localizedDescription)")
            return
        }
        if Task.isCancelled { return }

        let audio = items.filter { !$0.dir && AudioExt.isAudio($0.ext) }
        if !audio.isEmpty {
            // 叶子目录：收拢为 1 本书，不再向下拆
            let coverItem = MediaSorter.pickFolderCover(items)
            let cleaned = ScrapeNaming.cleanBookTitle(name)
            let parsed = ScrapeNaming.parseName(name)
            let bookDirId = LibraryScanner.isRootDirId(dirId, sourceId: source.id) ? source.id : dirId
            let total = audio.reduce(Int64(0)) { $0 + max(0, $1.size) }
            let book = Book(
                sourceId: source.id,
                rootId: root.id,
                dirId: bookDirId,
                dirPath: displayPath,
                folderName: name,
                title: cleaned,
                author: parsed.author,
                narrator: parsed.narrator,
                coverSource: .vector,
                coverItemId: coverItem?.id,
                trackCount: audio.count,
                totalSize: total,
                discoveredAt: now,
                scrapedAt: 0
            )
            books.append(book)
            if let coverItem { coverItems[book.id] = coverItem }
            return
        }

        let maxDepth = max(1, root.maxDepth)
        if depth >= maxDepth { return }
        let subdirs = MediaSorter.browseSort(items.filter { $0.dir && !LibraryScanner.isJunkDirectory($0.name) })
        if await mergeVolumeBook(dirId: dirId, displayPath: displayPath, name: name, parentItems: items, subdirs: subdirs) {
            return
        }
        for sub in subdirs {
            if Task.isCancelled { return }
            let childId = LibraryScanner.childDirId(sub)
            let childPath = displayPath.isEmpty ? sub.name : displayPath + "/" + sub.name
            await walk(dirId: childId, displayPath: childPath, name: sub.name, depth: depth + 1)
        }
    }

    /// 分卷归并：父目录无直接音频、≥2 个非杂项子目录且名称全部命中分卷模式、每卷直接含音频或仅一层 → 合并为 1 本书。
    private func mergeVolumeBook(
        dirId: String,
        displayPath: String,
        name: String,
        parentItems: [MediaItem],
        subdirs: [MediaItem]
    ) async -> Bool {
        guard subdirs.count >= 2,
              subdirs.allSatisfy({ LibraryScanner.isVolumeDirectoryName($0.name) }) else { return false }
        var volumes: [BookVolume] = []
        var totalTracks = 0
        var totalSize: Int64 = 0
        for sub in subdirs {
            if Task.isCancelled { return false }
            let childId = LibraryScanner.childDirId(sub)
            let childPath = LibraryScanner.childDirPath(parent: displayPath, childName: sub.name)
            guard let probe = await probeVolume(dirId: childId, dirPath: childPath, name: sub.name) else { return false }
            volumes.append(probe.volume)
            totalTracks += probe.trackCount
            totalSize += probe.totalSize
        }
        let coverItem = MediaSorter.pickFolderCover(parentItems)
        let cleaned = ScrapeNaming.cleanBookTitle(name)
        let parsed = ScrapeNaming.parseName(name)
        let bookDirId = LibraryScanner.isRootDirId(dirId, sourceId: source.id) ? source.id : dirId
        let book = Book(
            sourceId: source.id,
            rootId: root.id,
            dirId: bookDirId,
            dirPath: displayPath,
            folderName: name,
            title: cleaned,
            author: parsed.author,
            narrator: parsed.narrator,
            coverSource: .vector,
            coverItemId: coverItem?.id,
            trackCount: totalTracks,
            totalSize: totalSize,
            discoveredAt: now,
            scrapedAt: 0,
            volumeDirs: volumes
        )
        books.append(book)
        if let coverItem { coverItems[book.id] = coverItem }
        return true
    }

    /// 单卷探测：直接含音频，或仅一层非杂项子目录且其都直接含音频。
    private func probeVolume(dirId: String, dirPath: String, name: String) async -> (volume: BookVolume, trackCount: Int, totalSize: Int64)? {
        guard let items = try? await listing.list(source: source, dirId: dirId) else { return nil }
        let direct = items.filter { !$0.dir && AudioExt.isAudio($0.ext) }
        if !direct.isEmpty {
            let size = direct.reduce(Int64(0)) { $0 + max(0, $1.size) }
            return (BookVolume(dirId: dirId, dirPath: dirPath, name: name, trackCount: direct.count), direct.count, size)
        }
        let subs = MediaSorter.browseSort(items.filter { $0.dir && !LibraryScanner.isJunkDirectory($0.name) })
        guard !subs.isEmpty else { return nil }
        var count = 0
        var size: Int64 = 0
        for sub in subs {
            guard let nested = try? await listing.list(source: source, dirId: LibraryScanner.childDirId(sub)) else { return nil }
            let audio = nested.filter { !$0.dir && AudioExt.isAudio($0.ext) }
            guard !audio.isEmpty else { return nil }
            count += audio.count
            size += audio.reduce(Int64(0)) { $0 + max(0, $1.size) }
        }
        return (BookVolume(dirId: dirId, dirPath: dirPath, name: name, trackCount: count), count, size)
    }
}
