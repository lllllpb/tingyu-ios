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
    /// 阶段 E：book.id → 扫描时已拿到的音频条目（供 BookChapterCache 落盘，首次点开 0ms 秒开）
    var bookItems: [String: [MediaItem]] = [:]
}

/// 浏览页「批量刮削」目标规划的纯值类型（BrowseView 与 Linux 单测共用）。
struct ScrapePlanFolder: Equatable {
    var id: String
    var name: String
    var path: String
}

struct ScrapePlanCrumb: Equatable {
    var id: String
    var name: String
    var path: String
}

struct ScrapePlanTarget: Equatable {
    var id: String
    var name: String
    var path: String
}

enum ScrapeTargetPlanner {
    /// - 当前目录的子文件夹构成合法分卷集（如 `1-400/401-800/801-1200`）时只给父目录 1 条目标；
    /// - 当前目录本身是分卷目录且无子文件夹时，沿面包屑向上取父书目录（不取最顶层来源 crumb）；
    /// - 分类目录（并列多本不同书名）逐个列出，绝不误并。
    static func plan(
        sourceId: String,
        currentId: String,
        currentName: String,
        currentPath: String,
        subfolders: [ScrapePlanFolder],
        breadcrumbs: [ScrapePlanCrumb]
    ) -> [ScrapePlanTarget] {
        let trimmedName = currentName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPath = currentPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let isAtSourceRoot = LibraryScanner.isRootDirId(currentId, sourceId: sourceId)
        let currentMetaId = currentId.isEmpty ? sourceId : currentId
        let usable = subfolders.filter {
            let n = $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return !n.isEmpty && !LibraryScanner.isJunkDirectory(n) && !LibraryScanner.isAuxiliaryDirectoryName(n)
        }
        if !usable.isEmpty {
            // 分卷/容器命名，或 ≥2 个分集子目录（纯数字 / 第N集 / ep01 等）→ 折叠为父目录 1 条目标
            let hasVolumeName = usable.contains { LibraryScanner.isVolumeOrContainerName($0.name) }
            let allVolumeOrEpisode = usable.allSatisfy {
                LibraryScanner.isVolumeOrContainerName($0.name) || LibraryScanner.isEpisodePartDirectoryName($0.name)
            }
            let volumeSet = !isAtSourceRoot && allVolumeOrEpisode && (hasVolumeName || usable.count >= 2)
            if volumeSet {
                let bookName = LibraryScanner.isVolumeOrContainerName(trimmedName)
                    ? LibraryScanner.effectiveBookName(folderName: trimmedName, dirPath: trimmedPath)
                    : trimmedName
                return [ScrapePlanTarget(id: currentMetaId, name: bookName, path: currentPath)]
            }
            return usable.map { folder in
                let folderPath = folder.path.isEmpty ? folder.id : folder.path
                var name = folder.name
                if LibraryScanner.isVolumeOrContainerName(name) {
                    let logicalPath = LibraryScanner.childDirPath(parent: trimmedPath, childName: folder.name)
                    name = LibraryScanner.effectiveBookName(folderName: name, dirPath: logicalPath)
                }
                return ScrapePlanTarget(id: folder.id, name: name, path: folderPath)
            }
        }
        if !isAtSourceRoot && LibraryScanner.isVolumeOrContainerName(trimmedName) {
            if breadcrumbs.count >= 2 {
                for i in stride(from: breadcrumbs.count - 2, through: 1, by: -1) {
                    let cName = breadcrumbs[i].name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cName.isEmpty, !LibraryScanner.isVolumeOrContainerName(cName),
                          !LibraryScanner.isJunkDirectory(cName), !LibraryScanner.isAuxiliaryDirectoryName(cName) else { continue }
                    let cId = breadcrumbs[i].id.isEmpty ? sourceId : breadcrumbs[i].id
                    return [ScrapePlanTarget(id: cId, name: cName, path: breadcrumbs[i].path)]
                }
            }
            let bookName = LibraryScanner.effectiveBookName(folderName: trimmedName, dirPath: trimmedPath)
            if bookName != trimmedName {
                return [ScrapePlanTarget(id: currentMetaId, name: bookName, path: currentPath)]
            }
        }
        return [ScrapePlanTarget(id: currentMetaId, name: currentName, path: currentPath)]
    }
}

/// 递归叶子目录扫描器：
/// - 当前目录直接含音频 → 收拢为 1 本书，不再向下拆（若同时有分卷子目录则一并归并）；
/// - 当前目录无音频但有子目录 → 继续下钻；
/// - 忽略隐藏目录与 `@eaDir` / `__MACOSX` / `Thumbs` / `Covers` 等杂项目录；
/// - `maxDepth`（默认 6）+ `visited` 防环 + `Task.isCancelled` 协作取消。
final class LibraryScanner {
    static let defaultMaxDepth = 6
    static let junkDirNames: Set<String> = [
        "@eadir", "__macosx", "thumbs", "covers", "$recycle.bin", "#recycle", "@recycle",
        "lost+found", "system volume information", "node_modules"
    ]
    /// 非音频辅助子目录（封面/文本/资料等）：规划刮削与归并时跳过，不因其存在破坏分卷识别。
    static let auxiliaryDirNames: Set<String> = [
        "封面", "封面图", "图片", "插图", "海报", "文本", "txt", "资料", "文档", "doc", "docs",
        "artwork", "poster", "字幕", "简介", "说明"
    ]
    /// 常见音频容器子目录名。
    static let containerDirNames: Set<String> = [
        "mp3", "m4a", "m4b", "flac", "wav", "aac", "ogg", "音频", "audio", "audios", "music", "录音"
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

    static func isAuxiliaryDirectoryName(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !trimmed.isEmpty && auxiliaryDirNames.contains(trimmed)
    }

    static func isContainerDirectoryName(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !trimmed.isEmpty && containerDirNames.contains(trimmed)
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

    /// 分卷目录命名判定（纯逻辑）：区间分卷（含父书名前缀/尾缀/单位）、第 N 卷/部/册/集/回/章/季/篇/辑、
    /// 卷 N、上中下/前/后/续/终/番外/花絮/彩蛋/全集、CD/Disc/Part/Vol/Season/S01。
    static func isVolumeDirectoryName(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let compact = trimmed.lowercased().replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
        let literals: Set<String> = [
            "上", "中", "下", "前", "后", "续", "终", "番外", "花絮", "彩蛋", "全集",
            "上卷", "中卷", "下卷", "上册", "中册", "下册", "上中下", "上中下册"
        ]
        if literals.contains(compact) { return true }
        let patterns: [String] = [
            "(?:^|.*?[^0-9])第?(?:[0-9]{1,5}|[一二三四五六七八九十百零]{1,6})[-~～—–_－至](?:[0-9]{1,5}|[一二三四五六七八九十百零]{1,6}|大结局|结局|尾声|终章)(?:集|回|章|卷|部|册|篇|话)?[｜丨|)）\\]】]*(?:[(（\\[【]?(?:完|完结|全|全集|终|完整版?|全本|完本|end|finish|finished|full|complete|over|final)[)）\\]】]?)?[｜丨|)）\\]】]*$",
            "^第[0-9一二三四五六七八九十百零]{1,6}[-~～—–_－至][0-9一二三四五六七八九十百零]{1,6}季$",
            "^第[0-9一二三四五六七八九十百零]{1,6}[卷部册集回章季篇辑](?:[-—–_:：·.、｜丨|]?[一-龥A-Za-z0-9].*)?$",
            "^[0-9]{1,3}[.、_\\-]*第?[0-9一二三四五六七八九十百零]{1,6}[卷部册集回章季篇辑]$",
            "^[0-9]{1,3}[.、_\\-]*[《「【(（].+[》」】)）]$",
            "^[0-9]{1,3}[.、_\\-]*[一-龥]{2,}.*$",
            "^.*(?:上|中|下)(?:部|卷|册|篇|集)(?:[）)\\]】]|[-—–_].*)?$",
            "^[①-⑳㈠-㈩⑴-⒇⒈-⒛].*$",
            "^《.+》.*(?:合集|全集|系列).*$",
            "^[一-龥A-Za-z].*[0-9]{1,2}之[一-龥].*$",
            "^(?:花絮|小剧场|花絮小剧场|幕后花絮|番外|番外篇|彩蛋|特别篇|特辑)(?:[-—–_:：·.、｜丨|].*)?$",
            "^第?[0-9一二三四五六七八九十百零]+[卷部册集回章季篇辑]$",
            "^[卷部册季篇辑][0-9一二三四五六七八九十百零]+$",
            "^(?:cd|disc|disk|part|vol|volume|chapter|ch|season)[._-]?[0-9]{1,3}(?:集|回|卷)?$",
            "^s[0-9]{2,3}$",
            "^(?:上|中|下|前|后|续|终|番外|花絮|彩蛋|全集)(?:册|卷|部|篇)?$"
        ]
        for pattern in patterns where compact.range(of: pattern, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    /// 分卷或常见音频容器子目录名。
    static func isVolumeOrContainerName(_ raw: String) -> Bool {
        isVolumeDirectoryName(raw) || isContainerDirectoryName(raw)
    }

    /// 分集子目录命名判定（纯逻辑，不改 `isVolumeDirectoryName` 既有语义）：
    /// 纯数字 `001` / `12`、`第N集/回/章/话/节/段/部分`、`ep01` / `episode 2` 等。
    /// 仅在分卷归并 / 刮削规划时作为「分集部分」补充判断，且同一父目录下需 ≥2 个才归并，
    /// 避免单个分集目录或单个书名目录被误并入父级分类。
    static func isEpisodePartDirectoryName(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let compact = trimmed.lowercased().replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
        let patterns: [String] = [
            "^[0-9]{1,4}$",
            "^第[0-9一二三四五六七八九十百零]{1,6}(?:集|回|章|话|节|段|部分)$",
            "^(?:ep|episode)[._-]?[0-9]{1,4}$"
        ]
        return patterns.contains { compact.range(of: $0, options: .regularExpression) != nil }
    }

    /// 命中分卷/容器目录名时，沿 `dirPath` 向上取最近的非分卷父目录名；否则原样返回。
    /// 例：folderName `1-400`、dirPath `音书/有声/我的26岁女房客/1-400` → `我的26岁女房客`。
    static func effectiveBookName(folderName: String, dirPath: String) -> String {
        let trimmed = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isVolumeOrContainerName(trimmed) else { return trimmed }
        var comps = dirPath.split(whereSeparator: { $0 == "/" || $0 == "\\" })
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        if let last = comps.last, last == trimmed {
            comps.removeLast()
        }
        while let last = comps.last, isVolumeOrContainerName(last) {
            comps.removeLast()
        }
        for comp in comps.reversed() {
            if comp.isEmpty { continue }
            if isVolumeOrContainerName(comp) || isJunkDirectory(comp) || isAuxiliaryDirectoryName(comp) { continue }
            return comp
        }
        return trimmed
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
            coverItems: state.coverItems,
            bookItems: state.bookItems
        )
    }

    /// 增量合并：按 Book.id 保留已刮削字段（coverLocked == true 严格不动），
    /// 更新 trackCount / totalSize / dirPath，移除该 root 下已消失的孤儿书；
    /// 分卷父书出现时，吸收其它 root（旧单本入库 / 迁移记录）里同一分卷的残留条目。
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
        var absorbedVolumeIds = Set<String>()
        for book in out {
            guard let volumes = book.volumeDirs, !volumes.isEmpty else { continue }
            for volume in volumes {
                absorbedVolumeIds.insert(Book.makeId(sourceId: book.sourceId, dirId: volume.dirId))
                let normalized = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(volume.dirId, sourceId: book.sourceId))
                absorbedVolumeIds.insert(Book.makeId(sourceId: book.sourceId, dirId: normalized))
            }
        }
        let keptOthers = existing.filter {
            $0.rootId != rootId && !scannedIDs.contains($0.id) && !absorbedVolumeIds.contains($0.id)
        }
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
    var bookItems: [String: [MediaItem]] = [:]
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

        let audio = MediaSorter.audioList(items)
        let subdirs = MediaSorter.browseSort(items.filter { $0.dir && !LibraryScanner.isJunkDirectory($0.name) })
        let maxDepth = max(1, root.maxDepth)
        if !audio.isEmpty {
            // 父目录有少量直属音频且同时存在分卷子目录：一并纳入同一本书
            if depth < maxDepth, !subdirs.isEmpty,
               await mergeVolumeBook(dirId: dirId, displayPath: displayPath, name: name, parentItems: items, subdirs: subdirs, directAudio: audio) {
                return
            }
            // 叶子目录：收拢为 1 本书，不再向下拆
            let bookName = LibraryScanner.isVolumeOrContainerName(name)
                ? LibraryScanner.effectiveBookName(folderName: name, dirPath: displayPath)
                : name
            let coverItem = MediaSorter.pickFolderCover(items)
            let cleaned = ScrapeNaming.cleanBookTitle(bookName)
            let parsed = ScrapeNaming.parseName(bookName)
            let bookDirId = LibraryScanner.isRootDirId(dirId, sourceId: source.id) ? source.id : dirId
            let total = audio.reduce(Int64(0)) { $0 + max(0, $1.size) }
            let book = Book(
                sourceId: source.id,
                rootId: root.id,
                dirId: bookDirId,
                dirPath: displayPath,
                folderName: bookName,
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
            bookItems[book.id] = audio
            if let coverItem { coverItems[book.id] = coverItem }
            return
        }

        if depth >= maxDepth { return }
        if !subdirs.isEmpty,
           await mergeVolumeBook(dirId: dirId, displayPath: displayPath, name: name, parentItems: items, subdirs: subdirs, directAudio: []) {
            return
        }
        for sub in subdirs {
            if Task.isCancelled { return }
            let childId = LibraryScanner.childDirId(sub)
            let childPath = displayPath.isEmpty ? sub.name : displayPath + "/" + sub.name
            await walk(dirId: childId, displayPath: childPath, name: sub.name, depth: depth + 1)
        }
    }

    /// 分卷归并：≥1 个含音频子目录且所有含音频子目录均为分卷/容器名；
    /// 自动跳过同级无音频的封面/文本/资料等杂项子目录；父目录直属音频可一并计入。
    private func mergeVolumeBook(
        dirId: String,
        displayPath: String,
        name: String,
        parentItems: [MediaItem],
        subdirs: [MediaItem],
        directAudio: [MediaItem]
    ) async -> Bool {
        // 书库根 / 分类目录根绝不归并
        guard !LibraryScanner.isRootDirId(dirId, sourceId: source.id) else { return false }
        guard !subdirs.isEmpty else { return false }
        let volumeNamed = subdirs.filter { LibraryScanner.isVolumeOrContainerName($0.name) }
        let episodeNamed = subdirs.filter {
            !LibraryScanner.isVolumeOrContainerName($0.name) && LibraryScanner.isEpisodePartDirectoryName($0.name)
        }
        // 分集目录（纯数字 / 第N集 / ep01）：仅当同层 ≥2 个、或已有分卷/容器命名目录时才一并归并
        let named = (volumeNamed.isEmpty && episodeNamed.count < 2) ? volumeNamed : volumeNamed + episodeNamed
        let namedKeys = Set(named.map { $0.id })
        let others = subdirs.filter { !namedKeys.contains($0.id) }
        for sub in others {
            if Task.isCancelled { return false }
            let childId = LibraryScanner.childDirId(sub)
            // 根目录 / 自环不探测，避免分类根或异常目录树递归回绕
            if LibraryScanner.isRootDirId(childId, sourceId: source.id) || childId == dirId { continue }
            let childPath = LibraryScanner.childDirPath(parent: displayPath, childName: sub.name)
            if await probeVolume(dirId: childId, dirPath: childPath, name: sub.name) != nil {
                return false
            }
        }
        guard !named.isEmpty else { return false }
        var volumes: [BookVolume] = []
        var mergedItems = MediaSorter.audioList(directAudio)
        var totalTracks = directAudio.count
        var totalSize = directAudio.reduce(Int64(0)) { $0 + max(0, $1.size) }
        for sub in named {
            if Task.isCancelled { return false }
            let childId = LibraryScanner.childDirId(sub)
            let childPath = LibraryScanner.childDirPath(parent: displayPath, childName: sub.name)
            guard let probe = await probeVolume(dirId: childId, dirPath: childPath, name: sub.name) else { continue }
            volumes.append(probe.volume)
            mergedItems.append(contentsOf: probe.items)
            totalTracks += probe.trackCount
            totalSize += probe.totalSize
        }
        guard !volumes.isEmpty, totalTracks > 0 else { return false }
        let bookName = LibraryScanner.isVolumeOrContainerName(name)
            ? LibraryScanner.effectiveBookName(folderName: name, dirPath: displayPath)
            : name
        let coverItem = MediaSorter.pickFolderCover(parentItems)
        let cleaned = ScrapeNaming.cleanBookTitle(bookName)
        let parsed = ScrapeNaming.parseName(bookName)
        let bookDirId = LibraryScanner.isRootDirId(dirId, sourceId: source.id) ? source.id : dirId
        let book = Book(
            sourceId: source.id,
            rootId: root.id,
            dirId: bookDirId,
            dirPath: displayPath,
            folderName: bookName,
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
        bookItems[book.id] = mergedItems
        if let coverItem { coverItems[book.id] = coverItem }
        return true
    }

    /// 单卷探测：向上汇总至多 2 层子目录音频；无音频返回 nil（同时返回条目供章节缓存落盘）。
    private func probeVolume(dirId: String, dirPath: String, name: String) async -> (volume: BookVolume, trackCount: Int, totalSize: Int64, items: [MediaItem])? {
        let found = await collectAudioItems(dirId: dirId, depth: 2, visited: [])
        guard !found.isEmpty else { return nil }
        let size = found.reduce(Int64(0)) { $0 + max(0, $1.size) }
        return (BookVolume(dirId: dirId, dirPath: dirPath, name: name, trackCount: found.count), found.count, size, found)
    }

    /// 递归汇总目录内音频（当前层直属 + 向下至多 `depth` 层；与 MediaResolver.audioItems 对齐）。
    private func collectAudioItems(dirId: String, depth: Int, visited: Set<String>) async -> [MediaItem] {
        let key = dirId.trimmingCharacters(in: .whitespacesAndNewlines)
        if LibraryScanner.isRootDirId(dirId, sourceId: source.id) || visited.contains(key) { return [] }
        guard let items = try? await listing.list(source: source, dirId: dirId) else { return [] }
        var out = MediaSorter.audioList(items)
        if depth > 0 {
            var nextVisited = visited
            nextVisited.insert(key)
            let subs = MediaSorter.browseSort(items.filter { $0.dir && !LibraryScanner.isJunkDirectory($0.name) })
            for sub in subs {
                if Task.isCancelled { break }
                let subId = LibraryScanner.childDirId(sub)
                if subId == dirId { continue }
                out.append(contentsOf: await collectAudioItems(dirId: subId, depth: depth - 1, visited: nextVisited))
            }
        }
        return out
    }
}
