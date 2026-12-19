import Foundation

/// 常用音频与带音轨容器格式（全量保留，不静默剔除任何格式）。
enum AudioExt {
    static let all: Set<String> = [
        // 音频
        "mp3", "m4a", "m4b", "m4r", "m4p", "aac", "flac", "wav", "aif", "aiff", "aifc",
        "caf", "alac", "mp2", "mp1", "mpa", "ogg", "oga", "opus", "spx", "wma", "asf",
        "ape", "wv", "mpc", "tta", "amr", "awb", "ac3", "eac3", "ec3", "dsf", "dff",
        "ra", "rm", "rmvb", "mka", "weba", "pcm", "mid", "midi",
        // 带音轨容器
        "mp4", "m4v", "mov", "mkv", "flv", "f4a", "f4v", "webm", "avi", "3gp", "3g2",
        "ts", "m2ts", "mpg", "mpeg"
    ]

    /// AVFoundation 原生可播（iOS 16+ 直接播）。
    static let native: Set<String> = [
        "mp3", "m4a", "m4b", "m4r", "aac", "flac", "wav", "aif", "aiff", "aifc", "caf",
        "alac", "mp2", "mp1", "ac3", "eac3", "ec3", "amr", "mp4", "m4v", "mov", "3gp", "3g2"
    ]

    static func isAudio(_ ext: String) -> Bool {
        all.contains(ext.lowercased())
    }

    static func isNativelyPlayable(_ ext: String) -> Bool {
        native.contains(ext.lowercased())
    }

    /// 阶段 E：纯 Swift FLV 解包后可复用原生 AVPlayer 的扩展（f4a / f4v 同为 FLV 容器）。
    static let flvRemuxable: Set<String> = ["flv", "f4a", "f4v"]

    static func isFLVRemuxable(_ ext: String) -> Bool {
        flvRemuxable.contains(ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }
}

/// 书库目录树节点的纯逻辑摘要（无 SwiftUI 依赖，可 Linux 单测）。
enum LibraryTreeSummary {
    /// 目录直接子条目里的音频数（不含目录）。
    static func audioCount(in items: [MediaItem]) -> Int {
        items.filter { !$0.dir && AudioExt.isAudio($0.ext) }.count
    }

    /// 树节点无子目录时的提示文案：区分「空目录」与「无子目录但含音频」。
    static func emptyHint(audioCount: Int) -> String {
        audioCount > 0 ? "无子目录 · 含 \(audioCount) 个音频，去浏览页查看" : "空目录"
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

    /// 扩展格式：已识别入库但非 iOS 原生可播（ogg / opus / wma / ape / mkv 等，需后续扩展解码器）。
    var needsTranscode: Bool { !dir && AudioExt.isAudio(ext) && !AudioExt.isNativelyPlayable(ext) }
}

/// 播放列表排序模式：综合=原始队列（卷/集原序），文件名升/降=自然序（数字按数值比较、同名稳定）。
enum PlaylistSortMode: String, CaseIterable, Identifiable {
    case original, nameAsc, nameDesc

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: return "综合排序"
        case .nameAsc: return "文件名升序"
        case .nameDesc: return "文件名降序"
        }
    }

    var shortTitle: String {
        switch self {
        case .original: return "综合"
        case .nameAsc: return "文件名 ↑"
        case .nameDesc: return "文件名 ↓"
        }
    }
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

    /// 播放列表重排（不改条目本身）：综合=原样返回；升/降序按文件名自然序，同名保持原相对顺序。
    static func sortPlaylist(_ items: [MediaItem], mode: PlaylistSortMode) -> [MediaItem] {
        guard mode != .original, items.count > 1 else { return items }
        let locale = Locale(identifier: "zh-Hans-CN")
        let sorted = items.enumerated().sorted { lhs, rhs in
            let order = lhs.element.name.compare(rhs.element.name, options: [.numeric, .caseInsensitive], range: nil, locale: locale)
            if order != .orderedSame { return mode == .nameAsc ? order == .orderedAscending : order == .orderedDescending }
            return lhs.offset < rhs.offset
        }
        return sorted.map { $0.element }
    }

    /// 重排后定位当前条目：先 id+name，再仅 id；找不到返回 nil。
    static func indexOfCurrent(_ items: [MediaItem], current: MediaItem) -> Int? {
        if let idx = items.firstIndex(where: { $0.id == current.id && $0.name == current.name }) { return idx }
        return items.firstIndex(where: { $0.id == current.id })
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
