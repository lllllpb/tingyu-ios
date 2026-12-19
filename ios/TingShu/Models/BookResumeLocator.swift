import Foundation

/// 阶段 E：打开书籍时定位「上次听到 / 正在播放」的目标集（纯逻辑，可 Linux 单测）。
struct BookResumePosition: Equatable {
    var index: Int
    var item: MediaItem
    var progress: ProgressEntry?
    var isCurrentlyPlaying: Bool
}

enum BookResumeLocator {

    /// 当前播放上下文（来自 AudioPlayerController）。
    struct PlaybackContext: Equatable {
        var sourceId: String?
        var dirId: String
        var folderName: String
        var queue: [MediaItem]
        var queueIndex: Int

        init(
            sourceId: String? = nil,
            dirId: String = "",
            folderName: String = "",
            queue: [MediaItem] = [],
            queueIndex: Int = -1
        ) {
            self.sourceId = sourceId
            self.dirId = dirId
            self.folderName = folderName
            self.queue = queue
            self.queueIndex = queueIndex
        }
    }

    /// 来源 + 目录 / 专辑名是否属于这本书：命中书目录、任一分卷目录（含卷内路径前缀）或书名。
    static func matches(book: Book, srcId: String?, dirId: String?, folderName: String? = nil) -> Bool {
        guard let srcId, srcId == book.sourceId else { return false }
        let normalized = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(dirId ?? "", sourceId: book.sourceId))
        let bookDir = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(book.dirId, sourceId: book.sourceId))
        if let rawDir = dirId, !rawDir.isEmpty || bookDir.isEmpty {
            if normalized == bookDir { return true }
        }
        if !normalized.isEmpty, let volumes = book.volumeDirs, !volumes.isEmpty {
            for volume in volumes {
                let vd = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(volume.dirId, sourceId: book.sourceId))
                if vd == normalized { return true }
            }
            if let rawDir = dirId, !rawDir.isEmpty {
                let p = rawDir.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                for volume in volumes where !volume.dirPath.isEmpty {
                    let vp = volume.dirPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    if !vp.isEmpty, p == vp || p.hasPrefix(vp + "/") { return true }
                }
            }
        }
        if let folderName {
            let f = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !f.isEmpty {
                if f == book.folderName || f == book.displayTitle { return true }
                if let volumes = book.volumeDirs, volumes.contains(where: { $0.name == f }) { return true }
            }
        }
        return false
    }

    /// 当前播放上下文是否指向这本书（目录 / 专辑名任一命中即可）。
    static func contextMatches(context: PlaybackContext, book: Book) -> Bool {
        if let srcId = context.sourceId, srcId == book.sourceId {
            if matches(book: book, srcId: srcId, dirId: context.dirId, folderName: context.folderName) {
                return true
            }
            if !context.folderName.isEmpty,
               matches(book: book, srcId: srcId, dirId: nil, folderName: context.folderName) {
                return true
            }
        }
        return false
    }

    /// 优先级：正在播此书 → `queue` 快照命中 → `recent` / `pos` 中本书最新 `at`
    /// （`finished == true` 且存在下一集则顺延至下一集）。
    static func locate(
        book: Book,
        items: [MediaItem],
        queue: QueueSnapshot?,
        recent: [RecentEntry],
        pos: [String: ProgressEntry],
        context: PlaybackContext = PlaybackContext()
    ) -> BookResumePosition? {
        guard !items.isEmpty else { return nil }

        func indexOf(_ item: MediaItem) -> Int? {
            if let i = items.firstIndex(where: { $0.id == item.id && $0.name == item.name }) { return i }
            if let i = items.firstIndex(where: { $0.id == item.id }) { return i }
            return items.firstIndex(where: { $0.name == item.name })
        }
        // 预建进度索引（O(P) 一次）：精确键 srcId|id 优先，其次任意 key 的后缀 "|id" 兜底；
        // 语义同 PlaybackPolicy.lookupProgress，避免章节数 N × 进度表 P 的重复线性扫描。
        var exactProgress: [String: ProgressEntry] = [:]
        var suffixProgress: [String: ProgressEntry] = [:]
        let exactPrefix = book.sourceId + "|"
        for (key, value) in pos {
            if key.hasPrefix(exactPrefix) {
                let id = String(key.dropFirst(exactPrefix.count))
                if exactProgress[id] == nil { exactProgress[id] = value }
            }
            let parts = key.components(separatedBy: "|")
            if parts.count > 1 {
                for start in 1..<parts.count {
                    let id = parts[start...].joined(separator: "|")
                    if !id.isEmpty, suffixProgress[id] == nil { suffixProgress[id] = value }
                }
            }
        }
        func progress(for item: MediaItem) -> ProgressEntry? {
            exactProgress[item.id] ?? suffixProgress[item.id]
        }

        // 1) 正在播这本书：直接定位当前集
        if contextMatches(context: context, book: book),
           context.queueIndex >= 0, context.queueIndex < context.queue.count {
            let current = context.queue[context.queueIndex]
            if let idx = indexOf(current) {
                let item = items[idx]
                return BookResumePosition(
                    index: idx,
                    item: item,
                    progress: progress(for: item),
                    isCurrentlyPlaying: true
                )
            }
        }

        // 2) 播放队列快照命中本书（兼容分卷 dirId / 专辑名）
        if let q = queue, q.srcId == book.sourceId,
           matches(book: book, srcId: q.srcId, dirId: q.dirId, folderName: q.folder),
           q.idx >= 0, q.idx < q.items.count {
            let current = q.items[q.idx]
            if let idx = indexOf(current) {
                let item = items[idx]
                return BookResumePosition(
                    index: idx,
                    item: item,
                    progress: progress(for: item),
                    isCurrentlyPlaying: false
                )
            }
        }

        // 3) 最近播放 / 进度里本书最新的一条
        var bestIndex: Int?
        var bestAt: Double = -1
        var bestFinished = false
        for (idx, item) in items.enumerated() {
            var entryAt: Double = -1
            var finished = false
            if let p = progress(for: item) {
                entryAt = p.at
                finished = p.finished == true
            }
            for r in recent where r.srcId == book.sourceId
                && (r.id == item.id || r.name == item.name)
                && r.at > entryAt {
                entryAt = r.at
            }
            if entryAt > bestAt {
                bestAt = entryAt
                bestIndex = idx
                bestFinished = finished
            }
        }
        guard let found = bestIndex else { return nil }
        let targetIndex = (bestFinished && found + 1 < items.count) ? found + 1 : found
        let target = items[targetIndex]
        return BookResumePosition(
            index: targetIndex,
            item: target,
            progress: progress(for: target),
            isCurrentlyPlaying: false
        )
    }
}
