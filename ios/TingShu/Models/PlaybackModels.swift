import Foundation

/// 单集进度（等价 `ts_pos["srcId|itemId"]`）。
struct ProgressEntry: Codable, Hashable {
    var t: Double
    var d: Double
    var at: Double
    var finished: Bool?
}

enum LoopMode: String, Codable {
    case list
    case one
}

struct PlayerSettings: Codable, Hashable {
    var speed: Double = 1.0
    var loop: LoopMode = .list
    /// 一期增强：自定义快进退步长（默认 -15s / +30s）
    var stepBack: Double = 15
    var stepForward: Double = 30

    static let speeds: [Double] = [0.8, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]
}

/// 片头片尾（秒，0...600）。
struct ABConfig: Codable, Hashable {
    var intro: Double = 0
    var outro: Double = 0

    var isEmpty: Bool { intro == 0 && outro == 0 }

    func clamped() -> ABConfig {
        ABConfig(intro: max(0, min(600, intro)), outro: max(0, min(600, outro)))
    }
}

/// 队列快照（等价 Android `filesDir/queue.json` 与网页 `ts_queue`）。
/// `items` 只在新专辑时写入；同 `srcId+dirId` 再次保存时沿用旧 items。
struct QueueSnapshot: Codable, Hashable {
    var srcId: String
    var folder: String
    var idx: Int
    var dirId: String
    var dirPath: String
    var items: [MediaItem]

    /// Android `saveQueue` 合并策略：新 JSON 没带 items 且 srcId/dirId 相同 → 沿用旧 items。
    static func merge(previous: QueueSnapshot?, incoming: QueueSnapshot) -> QueueSnapshot {
        guard let previous else { return incoming }
        var merged = incoming
        if merged.items.isEmpty && merged.srcId == previous.srcId && merged.dirId == previous.dirId {
            merged.items = previous.items
        }
        return merged
    }
}

struct RecentEntry: Codable, Hashable {
    var key: String
    var name: String
    var id: String
    var path: String
    var srcId: String
    var srcName: String
    var folder: String?
    var dirId: String?
    var dirPath: String?
    var at: Double
}

/// 一期增强：听书书签（时间戳笔记）。
struct Bookmark: Codable, Hashable, Identifiable {
    var id: String
    var srcId: String
    var folder: String
    var itemId: String
    var itemName: String
    var t: Double
    var note: String
    var at: Double

    static func newId() -> String {
        "bm\(Int(Date().timeIntervalSince1970 * 1000))"
    }
}

/// 原生侧播放状态快照（对应 `stateJson()` 的 11 个字段）。
struct PlayerState: Codable, Hashable {
    var playing: Bool = false
    var ready: Bool = false
    var pos: Double = 0
    var dur: Double = 0
    var speed: Double = 1
    var title: String = ""
    var sub: String = ""
    var err: String = ""
    var outro: Double = 0
    var prep: Bool = false
    var buf: Int64 = 0
}
