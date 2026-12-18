import Foundation

/// 封面 / 元数据来源（有声书多源链：喜马拉雅 → 猫耳FM → 蜻蜓 FM → 微信读书 → 豆瓣 → Apple 播客 → 百度百科 → 搜狗 → 必应 → 矢量书封）。
/// 新增 case 保持原始字符串不变，旧 `books.json` / `meta.json` 仍可无损解码。
enum CoverSource: String, Codable, CaseIterable, Sendable {
    case directory
    case ximalaya
    case missevan
    case qingting
    case weread
    case douban
    case podcast
    case baike
    case sogou
    case bing
    case vector
    /// 阶段 E：用户自定义封面（相册 / 图片链接），锁定后不被自动刮削覆盖。
    case custom

    var displayName: String {
        switch self {
        case .directory: return "目录封面"
        case .ximalaya: return "喜马拉雅"
        case .missevan: return "猫耳FM"
        case .qingting: return "蜻蜓FM"
        case .weread: return "微信读书"
        case .douban: return "豆瓣读书"
        case .podcast: return "Apple 播客"
        case .baike: return "百度百科"
        case .sogou: return "搜狗图片"
        case .bing: return "必应图片"
        case .vector: return "矢量书封"
        case .custom: return "自定义封面"
        }
    }
}

/// 自定义封面文件名与回退解析（纯逻辑，可 Linux 单测）。
/// 换签 / 重装后沙盒容器 UUID 会变，旧 `file://.../custom_covers/<name>.jpg` 绝对路径失效；
/// 读取时按 `lastPathComponent` 回退到当前 `supportRoot/custom_covers/` 与 `library_covers/`。
enum CustomCoverStore {
    static let customDirName = "custom_covers"
    static let libraryDirName = "library_covers"
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "heic"]

    /// 同书文件名前缀：md5(bookId) 前 12 位 hex。
    static func filePrefix(bookId: String) -> String {
        String(MD5.hex(bookId).prefix(12))
    }

    /// 自定义封面落盘文件名：`<hash>-<timestampMs>.jpg`。
    static func fileName(bookId: String, timestampMs: Int) -> String {
        "\(filePrefix(bookId: bookId))-\(timestampMs).jpg"
    }

    /// 判断是否是本模块生成的自定义封面文件名（`<12 hex>-<digits>.jpg`）。
    static func isManagedFileName(_ name: String) -> Bool {
        let ns = name as NSString
        guard ns.pathExtension.lowercased() == "jpg" else { return false }
        let base = ns.deletingPathExtension
        let parts = base.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 12 else { return false }
        guard parts[0].allSatisfy({ $0.isHexDigit }) else { return false }
        let stamp = parts[1]
        return !stamp.isEmpty && stamp.allSatisfy({ $0.isNumber })
    }

    /// 从 coverURL 取可回退的本地文件名（仅 `file://` 且为图片扩展名）；远程 URL / 空串返回 nil。
    static func fallbackFileName(for coverURL: String) -> String? {
        let trimmed = coverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed), url.isFileURL else { return nil }
        let name = url.lastPathComponent
        guard !name.isEmpty else { return nil }
        let ext = (name as NSString).pathExtension.lowercased()
        guard imageExtensions.contains(ext) else { return nil }
        return name
    }

    /// 回退候选顺序：`custom_covers`（自定义封面）优先，再 `library_covers`（目录封面）。
    static func fallbackFileURLs(coverURL: String, supportRoot: URL) -> [URL] {
        guard let name = fallbackFileName(for: coverURL) else { return [] }
        return [
            supportRoot.appendingPathComponent(customDirName, isDirectory: true).appendingPathComponent(name),
            supportRoot.appendingPathComponent(libraryDirName, isDirectory: true).appendingPathComponent(name)
        ]
    }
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

    init(id: String = "", sourceId: String, dirId: String = "", dirPath: String = "", displayName: String, maxDepth: Int = LibraryScanner.defaultMaxDepth, lastScannedAt: Double = 0) {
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

/// 分卷子目录（如 `1-400`、`401-800`、`卷一`）：同一本书的不同分卷，归并到父 `Book`。
struct BookVolume: Codable, Hashable, Sendable {
    var dirId: String
    var dirPath: String
    var name: String
    var trackCount: Int

    init(dirId: String, dirPath: String = "", name: String, trackCount: Int = 0) {
        self.dirId = dirId
        self.dirPath = dirPath
        self.name = name
        self.trackCount = trackCount
    }
}

/// 书架上的「一本书」= 一个叶子目录（直接含音频文件的目录），或分卷归并后的父目录。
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
    /// 阶段 C：分卷目录列表（缺省 nil，旧 books.json 无损解码）；父目录本身无直接音频时一并归并。
    var volumeDirs: [BookVolume]?
    /// 阶段 C：有声书分类（喜马拉雅 / 蜻蜓 FM 回填；可选，旧 JSON 缺省 nil）。
    var category: String?
    /// 阶段 C：元数据主来源（ximalaya / qingting / weread / douban / baike；可选，旧 JSON 缺省 nil）。
    var metaSource: String?
    /// 阶段 C：有声书标签（喜马拉雅专辑 tags；可选，旧 JSON 缺省 nil）。
    var tags: [String]?
    /// 阶段 C：是否完结（喜马拉雅 isFinished；可选，旧 JSON 缺省 nil）。
    var isFinished: Bool?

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
        coverLocked: Bool = false,
        volumeDirs: [BookVolume]? = nil,
        category: String? = nil,
        metaSource: String? = nil,
        tags: [String]? = nil,
        isFinished: Bool? = nil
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
        self.volumeDirs = volumeDirs
        self.category = category
        self.metaSource = metaSource
        self.tags = tags
        self.isFinished = isFinished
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
                coverLocked: false,
                category: record.category,
                metaSource: record.metaSource,
                tags: record.tags,
                isFinished: record.isFinished
            ))
        }
        return out.sorted { $0.discoveredAt > $1.discoveredAt }
    }
}
