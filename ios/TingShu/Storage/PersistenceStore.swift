import Foundation

/// Application Support 下的原子 JSON 落盘（替代 localStorage，重装/换签前可配合备份导出）。
final class PersistenceStore {
    let root: URL
    private let fm = FileManager.default

    enum Name {
        static let sources = "sources.json"
        static let pos = "pos.json"
        static let recent = "recent.json"
        static let settings = "settings.json"
        static let ab = "ab.json"
        static let meta = "meta.json"
        static let queue = "queue.json"
        static let bookmarks = "bookmarks.json"
        static let libraryRoots = "library_roots.json"
        static let books = "books.json"
        static let manualMerges = "manual_merges.json"
    }

    init(root: URL) {
        self.root = root
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    static func defaultRoot() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("TingShu", isDirectory: true)
    }

    func url(_ name: String) -> URL {
        root.appendingPathComponent(name)
    }

    func exists(_ name: String) -> Bool {
        fm.fileExists(atPath: url(name).path)
    }

    func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    @discardableResult
    func save<T: Encodable>(_ value: T, to name: String) -> Bool {
        do {
            let data = try JSONEncoder().encode(value)
            try data.write(to: url(name), options: [.atomic])
            return true
        } catch {
            return false
        }
    }

    func remove(_ name: String) {
        try? fm.removeItem(at: url(name))
    }

    func listFiles() -> [String] {
        (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
    }
}
