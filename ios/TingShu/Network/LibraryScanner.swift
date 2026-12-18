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
            // 结构归并：所有子目录都能解析为卷/季/分集部件且核心一致 → 折叠为父目录 1 条目标
            let volumeSet = !isAtSourceRoot && LibraryScanner.isStructuralVolumeGroup(parentName: trimmedName, subfolderNames: usable.map { $0.name })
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

    /// 分卷目录命名判定（纯逻辑，统一走结构化解名）。
    static func isVolumeDirectoryName(_ raw: String) -> Bool {
        DirectoryNameParser.parse(raw).isVolumeLike
    }

    /// 分卷或常见音频容器子目录名。
    static func isVolumeOrContainerName(_ raw: String) -> Bool {
        isVolumeDirectoryName(raw) || isContainerDirectoryName(raw)
    }

    /// 分集子目录命名判定（纯逻辑：纯数字 / 第N集回章话节段部分 / ep）。
    static func isEpisodePartDirectoryName(_ raw: String) -> Bool {
        DirectoryNameParser.parse(raw).isEpisodePart
    }

    /// 结构归并判定（只看解析字段，不看名字白名单）：全部子目录能解析为卷/季/分集/容器部件，
    /// 书名核心归一后与父目录一致；仅单个纯分集目录不归并。
    static func isStructuralVolumeGroup(parentName: String, subfolderNames: [String]) -> Bool {
        let names = subfolderNames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !isJunkDirectory($0) && !isAuxiliaryDirectoryName($0) }
        guard !names.isEmpty else { return false }
        let parentParsed = DirectoryNameParser.parse(parentName)
        let parentCore = normalizedMergeCore(parentParsed.bookCore.isEmpty ? ScrapeNaming.cleanBookTitle(parentName) : parentParsed.bookCore)
        var parts: [DirectoryNameInfo] = []
        for name in names {
            let info = DirectoryNameParser.parse(name)
            guard info.isVolumePartForMerge || isContainerDirectoryName(name) else { return false }
            if !info.bookCore.isEmpty {
                let key = normalizedMergeCore(info.bookCore)
                guard !key.isEmpty, key == parentCore else { return false }
            }
            parts.append(info)
        }
        if parts.count == 1 {
            let only = parts[0]
            if only.isEpisodePart && only.volumeOrdinal == nil && only.episodeRange == nil && !only.isContainer {
                return false
            }
        }
        return true
    }

    /// 结构归并核心归一：小写、去标点空白与「之」。
    static func normalizedMergeCore(_ core: String) -> String {
        let drop = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-—–_:：·.、｜丨|，,。；;【】[]（）()《》〈〉!?！？"))
        var out = ""
        for ch in core.lowercased() {
            if ch == "之" { continue }
            if let scalar = ch.unicodeScalars.first, drop.contains(scalar) { continue }
            out.append(ch)
        }
        return out
    }

    /// 音频格式剖面：数量最多的音频扩展名；并列视为 mixed。
    static func dominantAudioFormat(_ items: [MediaItem]) -> String {
        var counts: [String: Int] = [:]
        for item in items {
            let raw = item.ext.isEmpty ? (item.name as NSString).pathExtension : item.ext
            let ext = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !ext.isEmpty else { continue }
            counts[ext, default: 0] += 1
        }
        guard !counts.isEmpty else { return "" }
        let maxCount = counts.values.max() ?? 0
        let tops = counts.filter { $0.value == maxCount }.keys.sorted()
        return tops.count == 1 ? tops[0] : "mixed:" + tops.joined(separator: ",")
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

    /// 结构归并（替代按名字白名单）：仅当所有含音频子目录都能解析为卷/季/分集/容器部件、
    /// 归一后书名核心与父目录一致、且各卷主音频格式同构时，合并为 1 本书；任一含音频子目录不满足即不归并。
    /// 无音频子目录（封面/文本/资料等）跳过，不参与判定；父目录直属音频可一并计入。
    private func mergeVolumeBook(
        dirId: String,
        displayPath: String,
        name: String,
        parentItems: [MediaItem],
        subdirs: [MediaItem],
        directAudio: [MediaItem]
    ) async -> Bool {
        guard !LibraryScanner.isRootDirId(dirId, sourceId: source.id) else { return false }
        guard !subdirs.isEmpty else { return false }
        let parentParsed = DirectoryNameParser.parse(name)
        let parentCore = LibraryScanner.normalizedMergeCore(
            parentParsed.bookCore.isEmpty ? ScrapeNaming.cleanBookTitle(name) : parentParsed.bookCore
        )
        var probes: [(probe: (volume: BookVolume, trackCount: Int, totalSize: Int64, items: [MediaItem]), info: DirectoryNameInfo, dominant: String)] = []
        for sub in subdirs {
            if Task.isCancelled { return false }
            if LibraryScanner.isAuxiliaryDirectoryName(sub.name) { continue }
            let childId = LibraryScanner.childDirId(sub)
            if LibraryScanner.isRootDirId(childId, sourceId: source.id) || childId == dirId { continue }
            let childPath = LibraryScanner.childDirPath(parent: displayPath, childName: sub.name)
            guard let probe = await probeVolume(dirId: childId, dirPath: childPath, name: sub.name) else { continue }
            let info = DirectoryNameParser.parse(sub.name)
            guard info.isVolumePartForMerge || LibraryScanner.isContainerDirectoryName(sub.name) else { return false }
            if !info.bookCore.isEmpty {
                let key = LibraryScanner.normalizedMergeCore(info.bookCore)
                guard !key.isEmpty, key == parentCore else { return false }
            }
            probes.append((probe, info, LibraryScanner.dominantAudioFormat(probe.items)))
        }
        guard !probes.isEmpty else { return false }
        if probes.count == 1 {
            let only = probes[0].info
            if only.isEpisodePart && only.volumeOrdinal == nil && only.episodeRange == nil && !only.isContainer {
                return false
            }
        }
        let formats = Set(probes.map { $0.dominant }.filter { !$0.isEmpty })
        if formats.count > 1 { return false }
        var volumes: [BookVolume] = []
        var mergedItems = MediaSorter.audioList(directAudio)
        var totalTracks = directAudio.count
        var totalSize = directAudio.reduce(Int64(0)) { $0 + max(0, $1.size) }
        for p in probes {
            volumes.append(p.probe.volume)
            mergedItems.append(contentsOf: p.probe.items)
            totalTracks += p.probe.trackCount
            totalSize += p.probe.totalSize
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
