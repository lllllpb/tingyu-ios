import Foundation

struct BookChapterCacheEntry: Codable, Equatable {
    var bookId: String
    var items: [MediaItem]
    var cachedAt: Double
}

/// 阶段 E：章节列表磁盘缓存 `Caches/TingShu/chapters/<md5(bookId)[:16]>.json`
/// - 扫库 / 单本入库时顺手落盘 → 首次点开 0ms 秒开；
/// - 10 分钟新鲜期内不再后台拉取（SWR），过期先展示旧缓存再后台静默刷新。
final class BookChapterCache: @unchecked Sendable {
    let root: URL
    let freshSeconds: TimeInterval

    init(root: URL, freshSeconds: TimeInterval = 600) {
        self.root = root
        self.freshSeconds = freshSeconds
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    static func defaultRoot() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("TingShu", isDirectory: true)
            .appendingPathComponent("chapters", isDirectory: true)
    }

    func fileURL(bookId: String) -> URL {
        root.appendingPathComponent(String(MD5.hex(bookId).prefix(16)) + ".json")
    }

    /// 读缓存：返回 items 与是否仍在新鲜期内；损坏/书不匹配的文件自动删除并返回 nil。
    func load(bookId: String, now: Double = Date().timeIntervalSince1970 * 1000) -> (items: [MediaItem], fresh: Bool)? {
        let url = fileURL(bookId: bookId)
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let entry = try? JSONDecoder().decode(BookChapterCacheEntry.self, from: data),
              entry.bookId == bookId else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        let ageMs = max(0, now - entry.cachedAt)
        return (entry.items, ageMs <= freshSeconds * 1000)
    }

    @discardableResult
    func save(bookId: String, items: [MediaItem], now: Double = Date().timeIntervalSince1970 * 1000) -> Bool {
        let entry = BookChapterCacheEntry(bookId: bookId, items: items, cachedAt: now)
        guard let data = try? JSONEncoder().encode(entry) else { return false }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try data.write(to: fileURL(bookId: bookId), options: [.atomic])
            return true
        } catch {
            return false
        }
    }

    func invalidate(bookId: String) {
        try? FileManager.default.removeItem(at: fileURL(bookId: bookId))
    }

    func clearAll() {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return }
        for name in names {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
        }
    }

    /// 失效清理：删除不在现存书集合中的缓存文件与损坏 JSON；返回清理数量。
    @discardableResult
    func sanitize(validBookIds: Set<String>) -> Int {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return 0 }
        let live = Set(validBookIds.map { String(MD5.hex($0).prefix(16)) + ".json" })
        var removed = 0
        for name in names where name.hasSuffix(".json") {
            let url = root.appendingPathComponent(name)
            if !live.contains(name) {
                try? FileManager.default.removeItem(at: url)
                removed += 1
                continue
            }
            guard let data = try? Data(contentsOf: url),
                  (try? JSONDecoder().decode(BookChapterCacheEntry.self, from: data)) != nil else {
                try? FileManager.default.removeItem(at: url)
                removed += 1
                continue
            }
        }
        return removed
    }
}
