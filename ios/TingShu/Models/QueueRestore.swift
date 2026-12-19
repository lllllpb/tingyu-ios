import Foundation

/// 冷启动续听恢复计划：只装载上次队列与进度（不建后端、不请求网络、不自动播放）。
struct QueueRestorePlan: Equatable {
    var srcId: String
    var folder: String
    var dirId: String
    var dirPath: String
    var items: [MediaItem]
    var index: Int
    var item: MediaItem
    var pos: Double
    var dur: Double
}

enum QueueRestore {
    /// 从队列快照 + 进度表生成恢复计划；快照缺失/为空/下标越界返回 nil。
    static func plan(snapshot: QueueSnapshot?, pos: [String: ProgressEntry]) -> QueueRestorePlan? {
        guard let snap = snapshot, !snap.items.isEmpty,
              snap.idx >= 0, snap.idx < snap.items.count else { return nil }
        let item = snap.items[snap.idx]
        let entry = PlaybackPolicy.lookupProgress(pos, srcId: snap.srcId, itemId: item.id)
            ?? pos[PlaybackPolicy.progressKey(srcId: snap.srcId, itemId: item.id)]
        return QueueRestorePlan(
            srcId: snap.srcId,
            folder: snap.folder,
            dirId: snap.dirId,
            dirPath: snap.dirPath,
            items: snap.items,
            index: snap.idx,
            item: item,
            pos: max(0, entry?.t ?? 0),
            dur: max(0, entry?.d ?? 0)
        )
    }
}
