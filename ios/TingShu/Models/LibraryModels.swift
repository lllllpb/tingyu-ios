import Foundation

/// 封面来源（四级降级链：目录自带 → 百度百科 → 搜狗 → 必应 → 矢量书封）。
enum CoverSource: String, Codable, CaseIterable, Sendable {
    case directory
    case baike
    case sogou
    case bing
    case vector
}

/// 书库根目录绑定：把某个来源下的目录（空串 = 根）交给扫描器递归找书。
struct LibraryRoot: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var sourceId: String
    var dirId: String
    var dirPath: String
    var displayName: String
    var maxDepth: Int
    var lastScannedAt: Double

    init(id: String = "", sourceId: String, dirId: String = "", dirPath: String = "", displayName: String, maxDepth: Int = 4, lastScannedAt: Double = 0) {
        self.id = id
        self.sourceId = sourceId
        self.dirId = dirId
        self.dirPath = dirPath
        self.displayName = displayName
        self.maxDepth = maxDepth
        self.lastScannedAt = lastScannedAt
    }

    /// 统一根目录标记：空串 / "0" / "/" 都视为根。
    static func normalizedDirId(_ dirId: String) -> String {
        let trimmed = dirId.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "0" || trimmed == "/" { return "" }
        return trimmed
    }

    /// 稳定 id：同一来源同一目录重复绑定复用同一条记录。
    static func makeId(sourceId: String, dirId: String) -> String {
        let canonical = normalizedDirId(dirId)
        return "lr-" + String(MD5.hex("\(sourceId)|\(canonical)").prefix(12))
    }
}

/// 书架上的「一本书」= 一个叶子目录（直接含音频文件的目录）。
/// `id = "<sourceId>|<dirId>"` 与 `AlbumMeta.key` 兼容，可复用既有进度/收藏。
struct Book: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var sourceId: String
    var rootId: String
    var dirId: String
    var dirPath: String
    var folderName: String
    var title: String
    var author: String
    var narrator: String
    var desc: String
    var coverURL: String
    var coverSource: CoverSource
    var coverItemId: String?
    var trackCount: Int
    var totalSize: Int64
    var discoveredAt: Double
    var scrapedAt: Double
    var coverLocked: Bool

    init(
        id: String = "",
        sourceId: String,
        rootId: String = "",
        dirId: String,
        dirPath: String = "",
        folderName: String,
        title: String = "",
        author: String = "",
        narrator: String = "",
        desc: String = "",
        coverURL: String = "",
        coverSource: CoverSource = .vector,
        coverItemId: String? = nil,
        trackCount: Int = 0,
        totalSize: Int64 = 0,
        discoveredAt: Double = 0,
        scrapedAt: Double = 0,
        coverLocked: Bool = false
    ) {
        self.id = id.isEmpty ? Book.makeId(sourceId: sourceId, dirId: dirId) : id
        self.sourceId = sourceId
        self.rootId = rootId
        self.dirId = dirId
        self.dirPath = dirPath
        self.folderName = folderName
        self.title = title.isEmpty ? folderName : title
        self.author = author
        self.narrator = narrator
        self.desc = desc
        self.coverURL = coverURL
        self.coverSource = coverSource
        self.coverItemId = coverItemId
        self.trackCount = trackCount
        self.totalSize = totalSize
        self.discoveredAt = discoveredAt
        self.scrapedAt = scrapedAt
        self.coverLocked = coverLocked
    }

    static func makeId(sourceId: String, dirId: String) -> String {
        "\(sourceId)|\(dirId)"
    }

    var displayTitle: String {
        title.isEmpty ? folderName : title
    }
}

/// 首次没有 books.json 时，把已有（非 failed）的 meta.json 平滑迁入书架。
enum LibraryMigration {
    static func booksFromMeta(_ meta: [String: AlbumMeta], sources: [Source], now: Double = Date().timeIntervalSince1970 * 1000) -> [Book] {
        let sourceIds = Set(sources.map { $0.id })
        var out: [Book] = []
        for (key, record) in meta {
            if record.failed == true { continue }
            guard sourceIds.contains(record.srcId) else { continue }
            if record.name.isEmpty && record.title.isEmpty { continue }
            let source: CoverSource
            if !record.cover.isEmpty && record.coverFrom == "folder" {
                source = .directory
            } else if !record.cover.isEmpty {
                source = .baike
            } else {
                source = .vector
            }
            let bookId = key.isEmpty ? Book.makeId(sourceId: record.srcId, dirId: record.id) : key
            out.append(Book(
                id: bookId,
                sourceId: record.srcId,
                rootId: "",
                dirId: record.id,
                dirPath: record.path,
                folderName: record.name,
                title: record.title.isEmpty ? record.name : record.title,
                author: record.author,
                narrator: record.narrator,
                desc: record.desc,
                coverURL: record.cover,
                coverSource: source,
                coverItemId: nil,
                trackCount: 0,
                totalSize: 0,
                discoveredAt: record.at > 0 ? record.at : now,
                scrapedAt: record.at,
                coverLocked: false
            ))
        }
        return out.sorted { $0.discoveredAt > $1.discoveredAt }
    }
}
