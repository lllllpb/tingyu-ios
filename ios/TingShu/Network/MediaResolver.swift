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
            return ListResult(items: items, refreshedBookmark: nil)
        case .webdav:
            let base = Source.normalizeWebDAVBase(source.base ?? "")
            let path = dirId.isEmpty ? "/" : dirId
            let items = try await webdav.list(base: base, user: source.user ?? "", pass: source.pass ?? "", path: path)
            return ListResult(items: items, refreshedBookmark: nil)
        case .local:
            guard let bookmark = source.bookmark else { throw LocalFolderClient.LocalError.invalidBookmark }
            let result = try local.list(bookmarkBase64: bookmark, path: dirId.isEmpty ? nil : dirId)
            return ListResult(items: result.items, refreshedBookmark: result.refreshedBookmark)
        }
    }

    /// 阶段 C：读取整本书的音频队列；分卷书按 volumeDirs 自然顺序合并各卷曲目（保留真实 MediaItem），
    /// 每卷支持直接含音频或仅一层子目录。
    func audioItems(forBook book: Book, source: Source) async throws -> [MediaItem] {
        if let volumes = book.volumeDirs, !volumes.isEmpty {
            var out: [MediaItem] = []
            for volume in volumes {
                let items = try await listAll(source: source, dirId: volume.dirId).items
                var audio = MediaSorter.audioList(items)
                if audio.isEmpty {
                    let subs = MediaSorter.browseSort(items.filter { $0.dir && !LibraryScanner.isJunkDirectory($0.name) })
                    for sub in subs {
                        let subItems = try await listAll(source: source, dirId: LibraryScanner.childDirId(sub)).items
                        audio.append(contentsOf: MediaSorter.audioList(subItems))
                    }
                }
                out.append(contentsOf: audio)
            }
            return out
        }
        let dirId = book.dirId == source.id ? "" : book.dirId
        let result = try await listAll(source: source, dirId: dirId)
        return MediaSorter.audioList(result.items)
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
