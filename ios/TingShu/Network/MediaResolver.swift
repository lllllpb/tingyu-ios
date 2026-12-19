import Foundation

/// 播放/直链解析结果。`quarkFid/quarkCookie` 用于本地代理 401/403 时重新 resolve。
struct ResolvedMedia: Equatable {
    var url: String
    var headers: [String: String]
    var isLocal: Bool = false
    var quarkFid: String? = nil
    var quarkCookie: String? = nil
}

/// 三类来源的统一入口（listAll / resolve / check / 刮削编排）。
final class MediaResolver: @unchecked Sendable {
    let quark: QuarkClient
    let webdav: WebDAVClient
    let local: LocalFolderClient
    let baike: BaikeScraper

    init(quark: QuarkClient = QuarkClient(),
         webdav: WebDAVClient = WebDAVClient(),
         local: LocalFolderClient = LocalFolderClient(),
         baike: BaikeScraper = BaikeScraper()) {
        self.quark = quark
        self.webdav = webdav
        self.local = local
        self.baike = baike
    }

    struct ListResult {
        var items: [MediaItem]
        var refreshedBookmark: String?
    }

    /// 根目录在 AlbumMeta 里用 `source.id` 当 metaId；进后端前必须归一为空串（M2.1）。
    static func normalizeDirId(_ dirId: String, sourceId: String) -> String {
        dirId == sourceId ? "" : dirId
    }

    /// 列目录：`dirId` 为空/`0` 表示根目录。
    func listAll(source: Source, dirId: String) async throws -> ListResult {
        let dirId = Self.normalizeDirId(dirId, sourceId: source.id)
        switch source.type {
        case .quark:
            let cookie = source.cookie ?? ""
            if cookie.isEmpty { throw QuarkError.invalidCookie }
            let fid = dirId.isEmpty ? "0" : dirId
            let items = try await quark.listAll(fid: fid, cookie: cookie)
            return ListResult(items: MediaSorter.browseSort(items), refreshedBookmark: nil)
        case .webdav:
            let base = Source.normalizeWebDAVBase(source.base ?? "")
            let path = dirId.isEmpty ? "/" : dirId
            let items = try await webdav.list(base: base, user: source.user ?? "", pass: source.pass ?? "", path: path)
            return ListResult(items: MediaSorter.browseSort(items), refreshedBookmark: nil)
        case .local:
            guard let bookmark = source.bookmark else { throw LocalFolderClient.LocalError.invalidBookmark }
            let result = try local.list(bookmarkBase64: bookmark, path: dirId.isEmpty ? nil : dirId)
            return ListResult(items: MediaSorter.browseSort(result.items), refreshedBookmark: result.refreshedBookmark)
        }
    }

    /// 阶段 C：读取整本书的音频队列；分卷书按 volumeDirs 自然顺序合并各卷曲目（保留真实 MediaItem），
    /// 兼容父目录直属音频（试听/片头）与每卷向下 2 层子目录。
    func audioItems(forBook book: Book, source: Source) async throws -> [MediaItem] {
        if let volumes = book.volumeDirs, !volumes.isEmpty {
            let parentDirId = LibraryRoot.normalizedDirId(MediaResolver.normalizeDirId(book.dirId, sourceId: source.id))
            let volumeItems: [MediaItem]
            let parentItems: [MediaItem]
            if book.dirId.hasPrefix("merge-") {
                // 手动合并书的 dirId 是合成 id，父目录 listAll 必然失败；跳过这次请求，直接按卷收集。
                parentItems = []
                volumeItems = try await collectVolumeAudio(source: source, volumes: volumes)
            } else {
                // 阶段 E：父目录直属音频与各卷音频并发拉取（分卷最多 3 路），最后按原卷序拼接。
                // 父目录列表失败时只播各卷，不阻断读取。
                async let parentTask = listAll(source: source, dirId: parentDirId)
                let vols = try await collectVolumeAudio(source: source, volumes: volumes)
                volumeItems = vols
                do {
                    parentItems = try await parentTask.items
                } catch {
                    parentItems = []
                }
            }
            var out = MediaSorter.audioList(parentItems)
            out.append(contentsOf: volumeItems)
            return out
        }
        let dirId = book.dirId == source.id ? "" : book.dirId
        let result = try await listAll(source: source, dirId: dirId)
        let direct = MediaSorter.audioList(result.items)
        if !direct.isEmpty { return direct }
        // 无 volumeDirs 但本层只有分类子目录（如 第一季/第二季…）：向下 2 层递归收集音频，避免章节空白。
        // 手动合并书的合成 dirId 不应走到这里（volumeDirs 分支已处理）。
        guard !book.dirId.hasPrefix("merge-") else { return [] }
        return try await Self.collectSubdirAudio(from: result.items, maxDepth: 2) { childId in
            try await self.listAll(source: source, dirId: childId).items
        }
    }

    /// 纯逻辑（可注入列目录闭包，便于 Linux 单测）：从当前层条目里的目录开始向下至多 `maxDepth` 层收集音频。
    /// 跳过 junk/aux 目录，目录按 `browseSort` 顺序遍历，结果最后按 `audioList` 排序。
    static func collectSubdirAudio(
        from items: [MediaItem],
        maxDepth: Int = 2,
        listChildren: (String) async throws -> [MediaItem]
    ) async throws -> [MediaItem] {
        guard maxDepth > 0 else { return [] }
        let dirs = MediaSorter.browseSort(items.filter {
            $0.dir && !LibraryScanner.isJunkDirectory($0.name) && !LibraryScanner.isAuxiliaryDirectoryName($0.name)
        })
        var out: [MediaItem] = []
        for dir in dirs {
            let children = try await listChildren(LibraryScanner.childDirId(dir))
            out.append(contentsOf: MediaSorter.audioList(children))
            if maxDepth > 1 {
                let nested = try await collectSubdirAudio(from: children, maxDepth: maxDepth - 1, listChildren: listChildren)
                out.append(contentsOf: nested)
            }
        }
        return MediaSorter.audioList(out)
    }

    /// 分卷书 3 路并发拉取各卷音频（按原卷序返回）。
    private func collectVolumeAudio(source: Source, volumes: [BookVolume], maxConcurrent: Int = 3) async throws -> [MediaItem] {
        var results = Array(repeating: [MediaItem](), count: volumes.count)
        try await withThrowingTaskGroup(of: (Int, [MediaItem]).self) { group in
            var next = 0
            var inFlight = 0
            let limit = max(1, maxConcurrent)
            while next < volumes.count && inFlight < limit {
                let index = next
                let volume = volumes[index]
                next += 1
                inFlight += 1
                group.addTask { [self] in
                    let items = try await self.collectAudio(source: source, dirId: volume.dirId, depth: 2)
                    return (index, items)
                }
            }
            while let (index, items) = try await group.next() {
                results[index] = items
                if next < volumes.count {
                    let i = next
                    let volume = volumes[i]
                    next += 1
                    group.addTask { [self] in
                        let items = try await self.collectAudio(source: source, dirId: volume.dirId, depth: 2)
                        return (i, items)
                    }
                }
            }
        }
        return results.flatMap { $0 }
    }

    /// 目录音频（当前层直属 + 向下至多 `depth` 层），镜像 LibraryScanner 分卷探测范围。
    private func collectAudio(source: Source, dirId: String, depth: Int) async throws -> [MediaItem] {
        let items = try await listAll(source: source, dirId: dirId).items
        var out = MediaSorter.audioList(items)
        guard depth > 0 else { return out }
        let subs = MediaSorter.browseSort(items.filter { $0.dir && !LibraryScanner.isJunkDirectory($0.name) })
        for sub in subs {
            let nested = try await collectAudio(source: source, dirId: LibraryScanner.childDirId(sub), depth: depth - 1)
            out.append(contentsOf: nested)
        }
        return out
    }

    func resolve(source: Source, item: MediaItem) async throws -> ResolvedMedia {
        switch source.type {
        case .quark:
            let cookie = source.cookie ?? ""
            if cookie.isEmpty { throw QuarkError.invalidCookie }
            let resolved = try await quark.resolve(fid: item.id, cookie: cookie)
            return ResolvedMedia(url: resolved.url, headers: resolved.headers, isLocal: false, quarkFid: item.id, quarkCookie: cookie)
        case .webdav:
            let base = Source.normalizeWebDAVBase(source.base ?? "")
            let path = item.path.isEmpty ? item.id : item.path
            let resolved = webdav.resolve(base: base, user: source.user ?? "", pass: source.pass ?? "", path: path)
            return ResolvedMedia(url: resolved.url, headers: resolved.headers, isLocal: false)
        case .local:
            let url = URL(fileURLWithPath: item.path).absoluteString
            return ResolvedMedia(url: url, headers: [:], isLocal: true)
        }
    }

    /// 添来源前的测活提示文案。
    func check(source: Source) async throws -> String {
        switch source.type {
        case .quark:
            return try await quark.check(cookie: source.cookie ?? "")
        case .webdav:
            let base = Source.normalizeWebDAVBase(source.base ?? "")
            let items = try await webdav.list(base: base, user: source.user ?? "", pass: source.pass ?? "", path: "/")
            return "已连接 WebDAV（根目录 \(items.count) 项）"
        case .local:
            guard let bookmark = source.bookmark, local.rootPath(bookmarkBase64: bookmark) != nil else {
                throw LocalFolderClient.LocalError.invalidBookmark
            }
            return "已授权本地文件夹：\(source.name)"
        }
    }

    // MARK: - 刮削编排

    struct ScrapeOutcome: Equatable {
        var title: String
        var author: String
        var narrator: String
        var desc: String
        var cover: String
        var url: String
        var failed: Bool
        var matchedQuery: String?
    }

    /// 与 app.js 批量刮削结果对象一致：成功用百科字段，失败退回 parseName。
    func scrapeAlbum(folderName: String) async -> ScrapeOutcome {
        let parsed = ScrapeNaming.parseName(folderName)
        let candidates = ScrapeNaming.nameCandidates(folderName)
        if let hit = await baike.scrapeWithCandidates(candidates) {
            let r = hit.result
            return ScrapeOutcome(
                title: r.title.isEmpty ? parsed.title : r.title,
                author: r.author.isEmpty ? parsed.author : r.author,
                narrator: parsed.narrator,
                desc: r.desc,
                cover: r.cover,
                url: r.url,
                failed: false,
                matchedQuery: hit.query
            )
        }
        return ScrapeOutcome(
            title: parsed.title,
            author: parsed.author,
            narrator: parsed.narrator,
            desc: "",
            cover: "",
            url: "",
            failed: true,
            matchedQuery: nil
        )
    }
}
