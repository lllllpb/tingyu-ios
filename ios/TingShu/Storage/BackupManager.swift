import Foundation

enum ImportMode: String, Codable {
    case merge
    case replace
}

struct ImportSummary: Codable, Hashable {
    var sources: Int = 0
    var progressEntries: Int = 0
    var bookmarks: Int = 0
    var settingsImported: Bool = false
    var libraryRoots: Int = 0
    var books: Int = 0
}

/// 一键备份/恢复载荷：解决自签换证书、重装、容器被清空导致的数据丢失。
struct BackupPayload: Codable {
    static let formatName = "tingshu-backup"

    var format: String
    var schema: Int
    var exportedAt: Double
    var appVersion: String
    var includeSecrets: Bool
    var sources: [Source]
    var pos: [String: ProgressEntry]
    var recent: [RecentEntry]
    var settings: PlayerSettings
    var ab: [String: ABConfig]
    var meta: [String: AlbumMeta]
    var queue: QueueSnapshot?
    var bookmarks: [Bookmark]
    // 阶段 B：书库绑定与书架（可选，兼容阶段 A 旧备份）
    var libraryRoots: [LibraryRoot]?
    var books: [Book]?
    var manualMerges: [ManualBookMerge]?
}

enum BackupError: LocalizedError {
    case badFormat
    case decodeFailed(String)
    case encodeFailed(String)

    var errorDescription: String? {
        switch self {
        case .badFormat: return "不是听屿备份文件"
        case .decodeFailed(let m): return "备份解析失败：\(m)"
        case .encodeFailed(let m): return "备份生成失败：\(m)"
        }
    }
}

@MainActor
final class BackupManager {
    private let store: AppStore
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(store: AppStore) {
        self.store = store
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        self.encoder = e
        self.decoder = JSONDecoder()
    }

    func encode(includeSecrets: Bool) throws -> Data {
        let payload = store.makeBackupPayload(includeSecrets: includeSecrets)
        do {
            return try encoder.encode(payload)
        } catch {
            throw BackupError.encodeFailed(error.localizedDescription)
        }
    }

    func decode(_ data: Data) throws -> BackupPayload {
        do {
            let payload = try decoder.decode(BackupPayload.self, from: data)
            guard payload.format == BackupPayload.formatName else { throw BackupError.badFormat }
            return payload
        } catch let err as BackupError {
            throw err
        } catch {
            throw BackupError.decodeFailed(error.localizedDescription)
        }
    }

    /// 写一份导出文件（用于系统分享/存到「文件」，也可走文件选择器让用户保存到 iCloud Drive）。
    func writeExportFile(includeSecrets: Bool, directory: URL) throws -> URL {
        let data = try encode(includeSecrets: includeSecrets)
        let stamp = Int(Date().timeIntervalSince1970)
        let url = directory.appendingPathComponent("tingshu-backup-\(stamp).json")
        try data.write(to: url, options: [.atomic])
        return url
    }

    @discardableResult
    func importData(_ data: Data, mode: ImportMode) throws -> ImportSummary {
        let payload = try decode(data)
        return store.applyBackup(payload, mode: mode)
    }
}
