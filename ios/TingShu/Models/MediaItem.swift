import Foundation

/// 与 APK `AUDIO_EXT`（13 项）完全一致——不静默剔除任何格式。
enum AudioExt {
    static let all: Set<String> = [
        "mp3", "m4a", "m4b", "aac", "flac", "wav",
        "ogg", "opus", "wma", "ape", "amr", "mp4", "mkv"
    ]

    /// AVFoundation 原生可播（一期直接播）。
    static let native: Set<String> = ["mp3", "m4a", "m4b", "aac", "flac", "wav", "mp4"]

    static func isAudio(_ ext: String) -> Bool {
        all.contains(ext.lowercased())
    }

    static func isNativelyPlayable(_ ext: String) -> Bool {
        native.contains(ext.lowercased())
    }
}

/// 列表条目：夸克 / WebDAV / 本地三种来源统一成同一形状。
struct MediaItem: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var dir: Bool
    var path: String
    var size: Int64
    var mtime: Int64
    var ext: String
    var documentId: String?

    init(id: String, name: String, dir: Bool, path: String = "", size: Int64 = 0, mtime: Int64 = 0, ext: String = "", documentId: String? = nil) {
        self.id = id
        self.name = name
        self.dir = dir
        self.path = path
        self.size = size
        self.mtime = mtime
        self.ext = ext
        self.documentId = documentId
    }

    /// 需要扩展解码器才能播（ogg(Vorbis) / opus / wma / ape / amr / mkv）。
    var needsTranscode: Bool { !dir && AudioExt.isAudio(ext) && !AudioExt.isNativelyPlayable(ext) }
}

enum MediaSorter {

    /// 目录在前，随后中文自然排序（等价 JS `localeCompare('zh-Hans-CN', {numeric:true})`）。
    static func browseSort(_ items: [MediaItem]) -> [MediaItem] {
        items.sorted { lhs, rhs in
            if lhs.dir != rhs.dir { return lhs.dir }
            let order = lhs.name.compare(rhs.name, options: [.numeric, .caseInsensitive], range: nil, locale: Locale(identifier: "zh-Hans-CN"))
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.id < rhs.id
        }
    }

    /// 浏览列表过滤：只留目录 + 音频，并排序。
    static func browseList(_ items: [MediaItem]) -> [MediaItem] {
        browseSort(items.filter { $0.dir || AudioExt.isAudio($0.ext) })
    }

    /// 播放队列：只留音频（目录内全部音频，与搜索无关）。
    static func audioList(_ items: [MediaItem]) -> [MediaItem] {
        browseSort(items.filter { !$0.dir && AudioExt.isAudio($0.ext) })
    }

    /// 把「原始列表 + 下标（+ 可选目标条目 id）」解析为播放队列（audioList 过滤 + 自然排序）与起播下标。
    /// `index` 必须相对传入的 `items` 计算；调用方若用 `audioList(items)` 算的下标，必须把该结果本身传进来。
    static func queueStart(items: [MediaItem], index: Int, startItemId: String? = nil) -> (queue: [MediaItem], start: Int)? {
        let playable = audioList(items)
        guard !playable.isEmpty else { return nil }
        if let startItemId, let mapped = playable.firstIndex(where: { $0.id == startItemId }) {
            return (playable, mapped)
        }
        if index >= 0, index < items.count,
           let mapped = playable.firstIndex(where: { $0.id == items[index].id && $0.name == items[index].name }) {
            return (playable, mapped)
        }
        return (playable, min(max(0, index), playable.count - 1))
    }

    /// 目录内搜索：按名字（含集号）匹配，匹配结果不改播放队列。
    static func search(_ items: [MediaItem], query: String) -> [MediaItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return items }
        return items.filter { $0.name.lowercased().contains(q) }
    }

    /// 专辑目录自带图优先（`cover|folder|poster|封面|front` 的 jpg/png/webp）。
    static func pickFolderCover(_ items: [MediaItem]) -> MediaItem? {
        let coverKeys = ["cover", "folder", "poster", "封面", "front"]
        var fallback: MediaItem?
        for item in items {
            let lower = item.name.lowercased()
            let isImage = lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") || lower.hasSuffix(".png") || lower.hasSuffix(".webp")
            guard isImage else { continue }
            if coverKeys.contains(where: { lower.contains($0) }) { return item }
            if fallback == nil { fallback = item }
        }
        return fallback
    }
}
