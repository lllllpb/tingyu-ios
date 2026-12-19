import Foundation

/// 批量刮削 / 书库目录合并触发的合并请求（复用 `FolderMergeSheet` / `LibraryService.mergeFolders`）。
struct FolderMergeRequest: Identifiable {
    let id = UUID()
    let sourceId: String
    let parentPath: String
    let parentName: String
    let selections: [FolderMergeSelection]
    let parentDirId: String?

    init(sourceId: String, parentPath: String, parentName: String, selections: [FolderMergeSelection], parentDirId: String? = nil) {
        self.sourceId = sourceId
        self.parentPath = parentPath
        self.parentName = parentName
        self.selections = selections
        self.parentDirId = parentDirId
    }
}

/// 手动文件夹合并选择项（保持顺序即卷序）。
struct FolderMergeSelection: Equatable, Hashable, Identifiable, Sendable {
    var dirId: String
    var dirPath: String
    var name: String
    var trackCount: Int = 0
    var totalSize: Int64 = 0
    var id: String { dirId }
}

/// 目录树多选合并时的路径计算（共同父目录 → 默认书名来源；纯逻辑，可 Linux 单测）。
enum FolderMergePaths {
    static func parentPath(of path: String) -> String {
        let parts = path.split(separator: "/").map(String.init)
        return parts.dropLast().joined(separator: "/")
    }

    static func commonPathPrefix(_ paths: [String]) -> String {
        guard let first = paths.first else { return "" }
        var common = first.split(separator: "/").map(String.init)
        for path in paths.dropFirst() {
            let parts = path.split(separator: "/").map(String.init)
            var i = 0
            while i < common.count, i < parts.count, common[i] == parts[i] { i += 1 }
            common = Array(common.prefix(i))
        }
        return common.joined(separator: "/")
    }

    static func lastPathComponent(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? ""
    }

    /// 多选目录路径 → 共同父目录 `(path, name)`。
    static func commonParent(of dirPaths: [String]) -> (path: String, name: String) {
        let common = commonPathPrefix(dirPaths.map { parentPath(of: $0) })
        return (common, lastPathComponent(common))
    }

    /// 路径同一性（忽略首尾斜杠差异，用于判断共同父目录是否就是当前浏览目录）。
    static func samePath(_ a: String, _ b: String) -> Bool {
        let strip = CharacterSet(charactersIn: "/")
        return a.trimmingCharacters(in: strip) == b.trimmingCharacters(in: strip)
    }
}

/// 手动合并成书记录：用于撤销拆分并恢复合并前的独立书。
struct ManualBookMerge: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var sourceId: String
    var mergedBookId: String
    var volumeDirIds: [String]
    var previousBooks: [Book]
    var createdAt: Double
    /// 合并时共同父目录的 dirId（可选，旧 JSON 缺省 nil）；重扫时屏蔽该父目录自动生成的父书。
    var parentDirId: String? = nil
    /// 合并前目录所属书库根 id（可选，旧 JSON 缺省 nil）；拆分时回填，避免落到占位 `manual-merge`。
    var originalRootId: String? = nil
}

/// 手动刮削：选中候选 → 写入字段；或清空当前书的刮削字段（自动刮削只作预填）。
enum ManualScrape {
    static func apply(candidate: AudiobookHit, to book: Book, now: Double, lockCover: Bool = true) -> Book {
        var out = book
        let fallback = book.folderName.isEmpty ? book.title : book.folderName
        if !candidate.title.isEmpty {
            let safe = AudiobookScraper.safeTitle(scraped: candidate.title, fallback: fallback)
            if !safe.isEmpty { out.title = safe }
        }
        if !candidate.author.isEmpty { out.author = candidate.author }
        if !candidate.narrator.isEmpty { out.narrator = candidate.narrator }
        if !candidate.desc.isEmpty { out.desc = candidate.desc }
        if !candidate.category.isEmpty { out.category = candidate.category }
        if !candidate.tags.isEmpty { out.tags = candidate.tags }
        if let finished = candidate.finished { out.isFinished = finished }
        out.metaSource = candidate.source.rawValue
        if !candidate.coverURL.isEmpty {
            out.coverURL = candidate.coverURL
            out.coverSource = candidate.source
        }
        out.scrapedAt = now
        if lockCover && !out.coverURL.isEmpty { out.coverLocked = true }
        return out
    }

    static func cleared(_ book: Book, now: Double) -> Book {
        var out = book
        let folder = book.folderName.isEmpty ? book.title : book.folderName
        let cleaned = ScrapeNaming.cleanBookTitle(folder)
        out.title = cleaned.isEmpty ? folder : cleaned
        out.author = ""
        out.narrator = ""
        out.desc = ""
        out.category = nil
        out.metaSource = nil
        out.tags = nil
        out.isFinished = nil
        out.coverURL = ""
        out.coverSource = .vector
        out.coverLocked = false
        out.scrapedAt = 0
        return out
    }
}

/// 手动文件夹合并（多选目录 → 一本 → 可撤销拆分）纯逻辑。
enum ManualFolderMerge {
    static let rootId = "manual-merge"

    static func mergedDirId(sourceId: String, volumeDirIds: [String]) -> String {
        let key = volumeDirIds.joined(separator: "|")
        return "merge-" + String(MD5.hex("\(sourceId)|\(key)").prefix(12))
    }

    static func makeMergedBook(
        sourceId: String,
        parentPath: String,
        title: String,
        volumes: [BookVolume],
        coverItemId: String?,
        totalSize: Int64,
        now: Double
    ) -> Book {
        let dirId = mergedDirId(sourceId: sourceId, volumeDirIds: volumes.map { $0.dirId })
        let folder = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = ScrapeNaming.cleanBookTitle(folder)
        let trackCount = volumes.reduce(0) { $0 + $1.trackCount }
        return Book(
            id: Book.makeId(sourceId: sourceId, dirId: dirId),
            sourceId: sourceId,
            rootId: rootId,
            dirId: dirId,
            dirPath: parentPath,
            folderName: folder.isEmpty ? cleaned : folder,
            title: cleaned.isEmpty ? folder : cleaned,
            coverSource: .vector,
            coverItemId: coverItemId,
            trackCount: trackCount,
            totalSize: totalSize,
            discoveredAt: now,
            scrapedAt: 0,
            volumeDirs: volumes
        )
    }

    /// 拆分恢复书的 rootId：优先记录的原书库根；旧记录回落合并书 rootId（占位 `manual-merge` 归一为空串）。
    static func restoredRootId(record: ManualBookMerge, mergedBook: Book) -> String {
        if let original = record.originalRootId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !original.isEmpty, original != rootId {
            return original
        }
        return mergedBook.rootId == rootId ? "" : mergedBook.rootId
    }

    /// 该合并记录需要从扫描结果中屏蔽的父目录自动书（原 dirId 与归一后 dirId）。
    static func hiddenParentIds(record: ManualBookMerge) -> [String] {
        guard let pid = record.parentDirId?.trimmingCharacters(in: .whitespacesAndNewlines), !pid.isEmpty else { return [] }
        let normalized = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(pid, sourceId: record.sourceId))
        return normalized == pid ? [pid] : [pid, normalized]
    }

    /// 撤销拆分时对「合并前并非独立书」的分卷补回独立条目；合并前的快照书由 AppStore 恢复。
    static func individualBooks(record: ManualBookMerge, mergedBook: Book, now: Double) -> [Book] {
        let sourceId = record.sourceId
        let volumes = mergedBook.volumeDirs ?? []
        let restoredRoot = restoredRootId(record: record, mergedBook: mergedBook)
        var out: [Book] = []
        for v in volumes {
            let logicalPath = v.dirPath.isEmpty
                ? LibraryScanner.childDirPath(parent: mergedBook.dirPath, childName: v.name)
                : v.dirPath
            let effective = LibraryScanner.effectiveBookName(folderName: v.name, dirPath: logicalPath)
            let cleaned = ScrapeNaming.cleanBookTitle(effective)
            let folder = cleaned.isEmpty ? v.name : cleaned
            out.append(Book(
                id: Book.makeId(sourceId: sourceId, dirId: v.dirId),
                sourceId: sourceId,
                rootId: restoredRoot,
                dirId: v.dirId,
                dirPath: logicalPath,
                folderName: folder,
                title: folder,
                coverSource: .vector,
                trackCount: v.trackCount,
                totalSize: 0,
                discoveredAt: now,
                scrapedAt: 0
            ))
        }
        return out
    }
}
