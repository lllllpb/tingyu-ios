import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 有声书平台刮削命中（喜马拉雅 / 蜻蜓 FM / 微信读书统一形状）。
struct AudiobookHit: Equatable, Sendable {
    var source: CoverSource
    var title: String
    var author: String
    var narrator: String
    var desc: String
    var category: String
    var coverURL: String
    var trackCount: Int
    var playCount: Int64
    var finished: Bool?
    var score: Double
    var query: String
    var tags: [String]
    var albumId: String

    init(
        source: CoverSource,
        title: String,
        author: String = "",
        narrator: String = "",
        desc: String = "",
        category: String = "",
        coverURL: String = "",
        trackCount: Int = 0,
        playCount: Int64 = 0,
        finished: Bool? = nil,
        score: Double = 0,
        query: String = "",
        tags: [String] = [],
        albumId: String = ""
    ) {
        self.source = source
        self.title = title
        self.author = author
        self.narrator = narrator
        self.desc = desc
        self.category = category
        self.coverURL = coverURL
        self.trackCount = trackCount
        self.playCount = playCount
        self.finished = finished
        self.score = score
        self.query = query
        self.tags = tags
        self.albumId = albumId
    }
}

/// 有声书多源刮削（全部免登录公开接口；单步超时 ≤ 6s，失败静默降级）：
/// 1. 喜马拉雅 `search.ximalaya.com/front/v1`：演播 / 简介 / 分类 / 高清方封 / 集数 / 播放量
/// 2. 蜻蜓 FM `search.qingting.fm/v3/search`：演播 / 简介 / 高清方封
/// 3. 微信读书 `weread.qq.com/web/search/global`：原著作者 / 书封 / 简介
final class AudiobookScraper: @unchecked Sendable {
    static let stepTimeout: TimeInterval = 6
    /// 少于该集数视为个人小专辑，不作为喜马拉雅主命中。
    static let minimumTracks = 8
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

    static let ximalayaEndpoint = "https://search.ximalaya.com/front/v1"
    static let ximalayaRevisionEndpoint = "https://www.ximalaya.com/revision/search"
    static let ximalayaAlbumEndpoint = "https://www.ximalaya.com/revision/album"
    static let qingtingEndpoint = "https://search.qingting.fm/v3/search"
    static let wereadEndpoint = "https://weread.qq.com/web/search/global"
    static let doubanEndpoint = "https://book.douban.com/j/subject_suggest"
    static let missevanEndpoint = "https://www.missevan.com/dramaapi/search"
    static let podcastEndpoint = "https://itunes.apple.com/search"

    let timeout: TimeInterval
    private let session: URLSession

    init(session: URLSession? = nil, timeout: TimeInterval = AudiobookScraper.stepTimeout) {
        self.timeout = timeout
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = timeout
            config.timeoutIntervalForResource = timeout
            config.httpShouldSetCookies = false
            config.httpCookieAcceptPolicy = .never
            config.httpCookieStorage = nil
            self.session = URLSession(configuration: config, delegate: HTTPRedirectDelegate.shared, delegateQueue: nil)
        }
    }

    // MARK: - 网络入口（按候选名依次尝试）

    func searchXimalaya(candidates: [String]) async -> AudiobookHit? {
        for (index, raw) in candidates.prefix(4).enumerated() {
            if index > 0 { try? await Task.sleep(nanoseconds: 150_000_000) }
            let keyword = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keyword.isEmpty else { continue }
            guard let data = await fetchXimalayaSearch(keyword: keyword) else { continue }
            if var hit = Self.selectXimalaya(Self.parseXimalaya(data), query: keyword) {
                hit.query = keyword
                // 专辑详情补全：高清无裁切封面 / 标签 / 分类 / 简介 / 演播 / 完结状态
                if !hit.albumId.isEmpty,
                   let detailData = await fetchXimalayaAlbum(albumId: hit.albumId),
                   let detail = Self.parseXimalayaAlbum(detailData) {
                    hit = Self.mergeXimalayaDetail(hit, detail)
                }
                return hit
            }
        }
        return nil
    }

    /// 喜马拉雅搜索：优先 `revision/search`，失败回落 `search.ximalaya.com/front/v1`（两接口文档形状不同，解析器均兼容）。
    private func fetchXimalayaSearch(keyword: String) async -> Data? {
        if let url = Self.endpointURL(Self.ximalayaRevisionEndpoint, query: [
            URLQueryItem(name: "core", value: "album"),
            URLQueryItem(name: "kw", value: keyword),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "rows", value: "6")
        ]), let data = await fetchJSON(url: url, referer: "https://www.ximalaya.com/") {
            return data
        }
        guard let url = Self.endpointURL(Self.ximalayaEndpoint, query: [
            URLQueryItem(name: "kw", value: keyword),
            URLQueryItem(name: "core", value: "album"),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "rows", value: "8"),
            URLQueryItem(name: "device", value: "iPhone")
        ]) else { return nil }
        return await fetchJSON(url: url, referer: "https://www.ximalaya.com/")
    }

    private func fetchXimalayaAlbum(albumId: String) async -> Data? {
        guard let url = Self.endpointURL(Self.ximalayaAlbumEndpoint, query: [URLQueryItem(name: "albumId", value: albumId)]) else { return nil }
        return await fetchJSON(url: url, referer: "https://www.ximalaya.com/")
    }

    func searchQingting(candidates: [String]) async -> AudiobookHit? {
        for (index, raw) in candidates.prefix(4).enumerated() {
            if index > 0 { try? await Task.sleep(nanoseconds: 150_000_000) }
            let keyword = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keyword.isEmpty else { continue }
            guard let url = Self.endpointURL(Self.qingtingEndpoint, query: [
                URLQueryItem(name: "k", value: keyword),
                URLQueryItem(name: "groups", value: "all"),
                URLQueryItem(name: "page", value: "1"),
                URLQueryItem(name: "pagesize", value: "6")
            ]) else { continue }
            guard let data = await fetchJSON(url: url, referer: "https://www.qingting.fm/") else { continue }
            if var hit = Self.selectQingting(Self.parseQingting(data), query: keyword) {
                hit.query = keyword
                return hit
            }
        }
        return nil
    }

    func lookupWeread(candidates: [String]) async -> AudiobookHit? {
        for (index, raw) in candidates.prefix(4).enumerated() {
            if index > 0 { try? await Task.sleep(nanoseconds: 150_000_000) }
            let keyword = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keyword.isEmpty else { continue }
            guard let url = Self.endpointURL(Self.wereadEndpoint, query: [
                URLQueryItem(name: "keyword", value: keyword),
                URLQueryItem(name: "maxIdx", value: "0"),
                URLQueryItem(name: "count", value: "5")
            ]) else { continue }
            guard let data = await fetchJSON(url: url, referer: "https://weread.qq.com/") else { continue }
            if var hit = Self.selectWeread(Self.parseWeread(data), query: keyword) {
                hit.query = keyword
                return hit
            }
        }
        return nil
    }

    private func fetchJSON(url: URL, referer: String) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            return data
        } catch {
            return nil
        }
    }

    static func endpointURL(_ base: String, query: [URLQueryItem]) -> URL? {
        var comp = URLComponents(string: base)
        comp?.queryItems = query
        return comp?.url
    }

    // MARK: - 喜马拉雅解析 / 选优

    /// 兼容两种喜马拉雅搜索返回：`revision/search` 的 `data.result.response.docs` 与
    /// `search.ximalaya.com/front/v1` 的 `response.docs`。
    static func ximalayaDocs(_ obj: [String: Any]) -> [[String: Any]] {
        if let wrap = obj["data"] as? [String: Any],
           let result = wrap["result"] as? [String: Any],
           let response = result["response"] as? [String: Any],
           let docs = response["docs"] as? [[String: Any]] { return docs }
        if let response = obj["response"] as? [String: Any],
           let docs = response["docs"] as? [[String: Any]] { return docs }
        if let docs = obj["docs"] as? [[String: Any]] { return docs }
        return []
    }

    static func albumId(from doc: [String: Any]) -> String {
        let direct = TingShuHTTP.toString(doc["id"]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !direct.isEmpty { return direct }
        let url = TingShuHTTP.toString(doc["url"])
        if let r = url.range(of: "/album/") {
            let tail = url[r.upperBound...]
            return String(tail.prefix { $0.isNumber })
        }
        return ""
    }

    static func parseXimalaya(_ data: Data) -> [AudiobookHit] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        let docs = ximalayaDocs(obj)
        var out: [AudiobookHit] = []
        for doc in docs {
            let intro = TingShuHTTP.toString(doc["intro"])
            let title = stripHTML(TingShuHTTP.toString(doc["title"]))
            guard !title.isEmpty else { continue }
            let finished: Bool? = doc["is_finished"] == nil ? nil : TingShuHTTP.toBool(doc["is_finished"])
            out.append(AudiobookHit(
                source: .ximalaya,
                title: title,
                author: extractAuthor(title: title, intro: intro),
                narrator: stripHTML(TingShuHTTP.toString(doc["nickname"])),
                desc: cleanDesc(intro),
                category: stripHTML(TingShuHTTP.toString(doc["category_title"])),
                coverURL: normalizeCoverURL(TingShuHTTP.toString(doc["cover_path"])),
                trackCount: TingShuHTTP.toInt(doc["tracks"]),
                playCount: TingShuHTTP.toInt64(doc["play"]),
                finished: finished,
                score: Double(TingShuHTTP.toString(doc["score"])) ?? 0,
                albumId: albumId(from: doc)
            ))
        }
        return out
    }

    /// 喜马拉雅专辑详情（`revision/album`）：高清原图 / 标签 / 分类 / 简介 / 演播 / 完结状态。
    static func parseXimalayaAlbum(_ data: Data) -> AudiobookHit? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let wrap = obj["data"] as? [String: Any],
              let main = wrap["mainInfo"] as? [String: Any] else { return nil }
        let title = stripHTML(TingShuHTTP.toString(main["albumTitle"]))
        let short = TingShuHTTP.toString(main["shortIntro"])
        let rich = TingShuHTTP.toString(main["richIntro"])
        let descRaw = short.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? rich : short
        var category = ""
        if let crumbs = main["crumbs"] as? [String: Any] {
            category = stripHTML(TingShuHTTP.toString(crumbs["categoryTitle"]))
        }
        var tags: [String] = []
        if let rawTags = main["tags"] as? [Any] {
            for item in rawTags {
                let tag: String
                if let dict = item as? [String: Any] {
                    tag = stripHTML(TingShuHTTP.toString(dict["tagName"] ?? dict["name"] ?? dict["title"]))
                } else {
                    tag = stripHTML(TingShuHTTP.toString(item))
                }
                if !tag.isEmpty && !tags.contains(tag) { tags.append(tag) }
            }
        }
        let anchor = wrap["anchorInfo"] as? [String: Any]
        let narrator = stripHTML(TingShuHTTP.toString(anchor?["anchorName"]))
        let finished: Bool? = main["isFinished"] == nil ? nil : TingShuHTTP.toBool(main["isFinished"])
        let cover = normalizeCoverURL(TingShuHTTP.toString(main["cover"]))
        let desc = cleanDesc(descRaw)
        let author = extractAuthor(title: title, intro: descRaw)
        guard !title.isEmpty || !cover.isEmpty || !desc.isEmpty else { return nil }
        return AudiobookHit(
            source: .ximalaya,
            title: title,
            author: author,
            narrator: narrator,
            desc: desc,
            category: category,
            coverURL: cover,
            playCount: TingShuHTTP.toInt64(main["playCount"]),
            finished: finished,
            tags: tags
        )
    }

    /// 详情补全：用详情字段覆盖搜索摘要（非空优先），保留搜索阶段的 albumId / 集数 / 评分。
    static func mergeXimalayaDetail(_ base: AudiobookHit, _ detail: AudiobookHit) -> AudiobookHit {
        var out = base
        if !detail.author.isEmpty { out.author = detail.author }
        if !detail.narrator.isEmpty { out.narrator = detail.narrator }
        if !detail.desc.isEmpty { out.desc = detail.desc }
        if !detail.category.isEmpty { out.category = detail.category }
        if !detail.coverURL.isEmpty { out.coverURL = detail.coverURL }
        if detail.finished != nil { out.finished = detail.finished }
        if !detail.tags.isEmpty { out.tags = detail.tags }
        if out.author.isEmpty { out.author = extractAuthor(title: out.title, intro: out.desc) }
        return out
    }

    static func selectXimalaya(_ hits: [AudiobookHit], query: String) -> AudiobookHit? {
        selectBest(hits, query: query, requireTitleMatch: true, minimumTrackCount: minimumTracks)
    }

    // MARK: - 蜻蜓 FM 解析

    static func parseQingting(_ data: Data) -> [AudiobookHit] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        let wrap = obj["data"] as? [String: Any]
        let inner = wrap?["data"] as? [String: Any] ?? wrap
        let docs = inner?["docs"] as? [[String: Any]] ?? []
        var out: [AudiobookHit] = []
        for doc in docs {
            if let type = doc["type"] as? String, type != "channel_ondemand" { continue }
            let title = stripHTML(TingShuHTTP.toString(doc["title"]))
            guard !title.isEmpty else { continue }
            out.append(AudiobookHit(
                source: .qingting,
                title: title,
                author: "",
                narrator: stripHTML(TingShuHTTP.toString(doc["podcaster"])),
                desc: cleanDesc(TingShuHTTP.toString(doc["description"])),
                category: stripHTML(TingShuHTTP.toString(doc["category"])),
                coverURL: normalizeCoverURL(TingShuHTTP.toString(doc["cover"])),
                trackCount: TingShuHTTP.toInt(doc["program_count"] ?? doc["programs"] ?? doc["tracks"]),
                playCount: TingShuHTTP.toInt64(doc["play_count"] ?? doc["playcount"] ?? doc["play"])
            ))
        }
        return out
    }

    static func selectQingting(_ hits: [AudiobookHit], query: String) -> AudiobookHit? {
        selectBest(hits, query: query, requireTitleMatch: false, minimumTrackCount: 0)
    }

    // MARK: - 微信读书解析

    static func parseWeread(_ data: Data) -> [AudiobookHit] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        let books = obj["books"] as? [[String: Any]] ?? []
        var out: [AudiobookHit] = []
        for entry in books {
            let info = entry["bookInfo"] as? [String: Any] ?? entry
            let title = stripHTML(TingShuHTTP.toString(info["title"]))
            guard !title.isEmpty else { continue }
            let author = stripHTML(TingShuHTTP.toString(info["author"]))
            out.append(AudiobookHit(
                source: .weread,
                title: title,
                author: author,
                narrator: "",
                desc: cleanDesc(TingShuHTTP.toString(info["intro"])),
                category: "",
                coverURL: normalizeCoverURL(TingShuHTTP.toString(info["cover"]))
            ))
        }
        return out
    }

    static func selectWeread(_ hits: [AudiobookHit], query: String) -> AudiobookHit? {
        selectBest(hits, query: query, requireTitleMatch: false, minimumTrackCount: 0)
    }

    // MARK: - 豆瓣读书（原著作者 / 书封兜底）

    func searchDouban(candidates: [String]) async -> AudiobookHit? {
        for (index, raw) in candidates.prefix(4).enumerated() {
            if index > 0 { try? await Task.sleep(nanoseconds: 150_000_000) }
            let keyword = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keyword.isEmpty else { continue }
            guard let url = Self.endpointURL(Self.doubanEndpoint, query: [URLQueryItem(name: "q", value: keyword)]) else { continue }
            guard let data = await fetchJSON(url: url, referer: "https://book.douban.com/") else { continue }
            if var hit = Self.selectDouban(Self.parseDouban(data), query: keyword) {
                hit.query = keyword
                return hit
            }
        }
        return nil
    }

    static func parseDouban(_ data: Data) -> [AudiobookHit] {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        var out: [AudiobookHit] = []
        for item in arr {
            let title = stripHTML(TingShuHTTP.toString(item["title"]))
            guard !title.isEmpty else { continue }
            out.append(AudiobookHit(
                source: .douban,
                title: title,
                author: stripHTML(TingShuHTTP.toString(item["author_name"])),
                coverURL: normalizeCoverURL(TingShuHTTP.toString(item["pic"]))
            ))
        }
        return out
    }

    static func selectDouban(_ hits: [AudiobookHit], query: String) -> AudiobookHit? {
        let usable = hits.filter { !$0.author.isEmpty || !$0.coverURL.isEmpty }
        return selectBest(usable, query: query, requireTitleMatch: false, minimumTrackCount: 0)
    }

    // MARK: - 猫耳 FM（广播剧 / 有声剧：封面 / 简介 / 集数 / 分类 / 播放量）

    func searchMissevan(candidates: [String]) async -> AudiobookHit? {
        for (index, raw) in candidates.prefix(4).enumerated() {
            if index > 0 { try? await Task.sleep(nanoseconds: 150_000_000) }
            let keyword = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keyword.isEmpty else { continue }
            guard let url = Self.endpointURL(Self.missevanEndpoint, query: [
                URLQueryItem(name: "s", value: keyword),
                URLQueryItem(name: "page", value: "1"),
                URLQueryItem(name: "size", value: "6")
            ]) else { continue }
            guard let data = await fetchJSON(url: url, referer: "https://www.missevan.com/") else { continue }
            if var hit = Self.selectMissevan(Self.parseMissevan(data), query: keyword) {
                hit.query = keyword
                return hit
            }
        }
        return nil
    }

    /// 猫耳 FM 搜索解析：`info.Datas[]`（id / name / cover / abstract / catalog_name / author / type_name /
    /// episodes / serialize / view_count）。
    static func parseMissevan(_ data: Data) -> [AudiobookHit] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let info = obj["info"] as? [String: Any],
              let datas = info["Datas"] as? [[String: Any]] else { return [] }
        var out: [AudiobookHit] = []
        for doc in datas {
            let title = stripHTML(TingShuHTTP.toString(doc["name"]))
            guard !title.isEmpty else { continue }
            let episodeCount: Int = {
                if let list = doc["episodes"] as? [Any] { return list.count }
                return TingShuHTTP.toInt(doc["episodes"])
            }()
            let category = stripHTML(TingShuHTTP.toString(doc["catalog_name"] ?? doc["type_name"]))
            // serialize 表示是否连载中：true=连载（未完），false=已完结
            let finished: Bool? = doc["serialize"] == nil ? nil : !TingShuHTTP.toBool(doc["serialize"])
            out.append(AudiobookHit(
                source: .missevan,
                title: title,
                author: "",
                narrator: stripHTML(TingShuHTTP.toString(doc["author"])),
                desc: cleanDesc(TingShuHTTP.toString(doc["abstract"])),
                category: category,
                coverURL: normalizeCoverURL(TingShuHTTP.toString(doc["cover"])),
                trackCount: episodeCount,
                playCount: TingShuHTTP.toInt64(doc["view_count"]),
                finished: finished,
                albumId: TingShuHTTP.toString(doc["id"])
            ))
        }
        return out
    }

    static func selectMissevan(_ hits: [AudiobookHit], query: String) -> AudiobookHit? {
        selectBest(hits, query: query, requireTitleMatch: true, minimumTrackCount: 0)
    }

    // MARK: - Apple Podcasts（封面 / 主播 / 分类 / 集数）

    func searchPodcast(candidates: [String]) async -> AudiobookHit? {
        for (index, raw) in candidates.prefix(4).enumerated() {
            if index > 0 { try? await Task.sleep(nanoseconds: 150_000_000) }
            let keyword = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keyword.isEmpty else { continue }
            guard let url = Self.endpointURL(Self.podcastEndpoint, query: [
                URLQueryItem(name: "term", value: keyword),
                URLQueryItem(name: "media", value: "podcast"),
                URLQueryItem(name: "country", value: "us"),
                URLQueryItem(name: "limit", value: "6")
            ]) else { continue }
            guard let data = await fetchJSON(url: url, referer: "https://podcasts.apple.com/") else { continue }
            if var hit = Self.selectPodcast(Self.parsePodcast(data), query: keyword) {
                hit.query = keyword
                return hit
            }
        }
        return nil
    }

    /// Apple Podcasts 搜索解析：`results[]`（collectionName / artistName / artworkUrl600|artworkUrl100 /
    /// trackCount / primaryGenreName）。
    static func parsePodcast(_ data: Data) -> [AudiobookHit] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = obj["results"] as? [[String: Any]] else { return [] }
        var out: [AudiobookHit] = []
        for doc in results {
            let title = stripHTML(TingShuHTTP.toString(doc["collectionName"] ?? doc["trackName"]))
            guard !title.isEmpty else { continue }
            let hd = TingShuHTTP.toString(doc["artworkUrl600"])
            let art = hd.isEmpty
                ? TingShuHTTP.toString(doc["artworkUrl100"] ?? doc["artworkUrl60"])
                : hd
            out.append(AudiobookHit(
                source: .podcast,
                title: title,
                author: stripHTML(TingShuHTTP.toString(doc["artistName"])),
                desc: cleanDesc(TingShuHTTP.toString(doc["description"] ?? doc["longDescription"] ?? "")),
                category: stripHTML(TingShuHTTP.toString(doc["primaryGenreName"])),
                coverURL: normalizeCoverURL(art),
                trackCount: TingShuHTTP.toInt(doc["trackCount"]),
                albumId: TingShuHTTP.toString(doc["collectionId"])
            ))
        }
        return out
    }

    static func selectPodcast(_ hits: [AudiobookHit], query: String) -> AudiobookHit? {
        selectBest(hits, query: query, requireTitleMatch: true, minimumTrackCount: 0)
    }

    // MARK: - 手动刮削：任意关键词 → 多源候选列表（来源/书名/作者/演播/集数/封面）

    /// 任意关键词并行搜 6 个公开源，返回去重排序后的候选（不自动选唯一命中）。
    func searchCandidates(keyword: String) async -> [AudiobookHit] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return [] }
        async let xm = fetchXimalayaCandidates(kw)
        async let mv = fetchMissevanCandidates(kw)
        async let qt = fetchQingtingCandidates(kw)
        async let wr = fetchWereadCandidates(kw)
        async let db = fetchDoubanCandidates(kw)
        async let pc = fetchPodcastCandidates(kw)
        let xmHits = await xm
        let mvHits = await mv
        let qtHits = await qt
        let wrHits = await wr
        let dbHits = await db
        let pcHits = await pc
        return Self.rankCandidates(xmHits + mvHits + qtHits + wrHits + dbHits + pcHits, query: kw)
    }

    private func fetchXimalayaCandidates(_ keyword: String) async -> [AudiobookHit] {
        var hits: [AudiobookHit] = []
        if let url = Self.endpointURL(Self.ximalayaRevisionEndpoint, query: [
            URLQueryItem(name: "core", value: "album"),
            URLQueryItem(name: "kw", value: keyword),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "rows", value: "10")
        ]), let data = await fetchJSON(url: url, referer: "https://www.ximalaya.com/") {
            hits = Self.parseXimalaya(data)
        }
        if hits.isEmpty, let url = Self.endpointURL(Self.ximalayaEndpoint, query: [
            URLQueryItem(name: "kw", value: keyword),
            URLQueryItem(name: "core", value: "album"),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "rows", value: "10"),
            URLQueryItem(name: "device", value: "iPhone")
        ]), let data = await fetchJSON(url: url, referer: "https://www.ximalaya.com/") {
            hits = Self.parseXimalaya(data)
        }
        return hits.map { var h = $0; h.query = keyword; return h }
    }

    private func fetchMissevanCandidates(_ keyword: String) async -> [AudiobookHit] {
        guard let url = Self.endpointURL(Self.missevanEndpoint, query: [
            URLQueryItem(name: "s", value: keyword),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "size", value: "10")
        ]), let data = await fetchJSON(url: url, referer: "https://www.missevan.com/") else { return [] }
        return Self.parseMissevan(data).map { var h = $0; h.query = keyword; return h }
    }

    private func fetchQingtingCandidates(_ keyword: String) async -> [AudiobookHit] {
        guard let url = Self.endpointURL(Self.qingtingEndpoint, query: [
            URLQueryItem(name: "k", value: keyword),
            URLQueryItem(name: "groups", value: "all"),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "pagesize", value: "10")
        ]), let data = await fetchJSON(url: url, referer: "https://www.qingting.fm/") else { return [] }
        return Self.parseQingting(data).map { var h = $0; h.query = keyword; return h }
    }

    private func fetchWereadCandidates(_ keyword: String) async -> [AudiobookHit] {
        guard let url = Self.endpointURL(Self.wereadEndpoint, query: [
            URLQueryItem(name: "keyword", value: keyword),
            URLQueryItem(name: "maxIdx", value: "0"),
            URLQueryItem(name: "count", value: "10")
        ]), let data = await fetchJSON(url: url, referer: "https://weread.qq.com/") else { return [] }
        return Self.parseWeread(data).map { var h = $0; h.query = keyword; return h }
    }

    private func fetchDoubanCandidates(_ keyword: String) async -> [AudiobookHit] {
        guard let url = Self.endpointURL(Self.doubanEndpoint, query: [URLQueryItem(name: "q", value: keyword)]),
              let data = await fetchJSON(url: url, referer: "https://book.douban.com/") else { return [] }
        return Self.parseDouban(data).map { var h = $0; h.query = keyword; return h }
    }

    private func fetchPodcastCandidates(_ keyword: String) async -> [AudiobookHit] {
        guard let url = Self.endpointURL(Self.podcastEndpoint, query: [
            URLQueryItem(name: "term", value: keyword),
            URLQueryItem(name: "media", value: "podcast"),
            URLQueryItem(name: "country", value: "us"),
            URLQueryItem(name: "limit", value: "10")
        ]), let data = await fetchJSON(url: url, referer: "https://podcasts.apple.com/") else { return [] }
        return Self.parsePodcast(data).map { var h = $0; h.query = keyword; return h }
    }

    static func sourceRank(_ source: CoverSource) -> Int {
        switch source {
        case .ximalaya: return 0
        case .missevan: return 1
        case .qingting: return 2
        case .weread: return 3
        case .douban: return 4
        case .podcast: return 5
        default: return 6
        }
    }

    /// 候选排序：标题匹配分 + 集数/播放/完结/封面/作者加权，同分按来源优先级与原顺序。
    static func rankCandidates(_ hits: [AudiobookHit], query: String) -> [AudiobookHit] {
        var seen = Set<String>()
        var scored: [(hit: AudiobookHit, score: Double, order: Int)] = []
        for (idx, raw) in hits.enumerated() {
            var hit = raw
            let clean = stripHTML(hit.title).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, !isNoiseTitle(clean) else { continue }
            hit.title = clean
            let key = "\(hit.source.rawValue)|\(normalizeKey(clean))|\(hit.albumId)"
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            var score = titleMatchScore(title: clean, query: query)
            if score <= 0 { score = 1 }
            if hit.trackCount > 0 { score += min(30.0, log10(Double(hit.trackCount + 1)) * 10) }
            if hit.playCount > 0 { score += min(25.0, log10(Double(hit.playCount + 1)) * 5) }
            if hit.finished == true { score += 3 }
            if !hit.coverURL.isEmpty { score += 4 }
            if !hit.author.isEmpty { score += 1 }
            scored.append((hit, score, idx))
        }
        scored.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            let l = sourceRank($0.hit.source)
            let r = sourceRank($1.hit.source)
            if l != r { return l < r }
            return $0.order < $1.order
        }
        return scored.map { $0.hit }
    }

    // MARK: - 选优（标题匹配度 + 集数/播放量权重，过滤噪音与短专辑/续集误命中）

    static func isNoiseTitle(_ raw: String) -> Bool {
        let text = raw.lowercased()
        let noise = ["点评", "解说", "试听", "抢先", "花絮", "预告", "混剪", "精华版", "主题曲", "片尾曲", "背景音乐"]
        return noise.contains { text.contains($0) }
    }

    /// 续集 / 番外 / 精讲等衍生标题：查询词本身不含对应词时降权，避免把续集当正传。
    static func isDerivativeTitle(_ raw: String, query: String) -> Bool {
        let derivatives = ["续集", "番外", "后传", "前传", "第二部", "解说", "精讲", "解读", "书评", "解析", "同人"]
        let text = raw.lowercased()
        let q = query.lowercased()
        return derivatives.contains { text.contains($0) && !q.contains($0) }
    }

    static func selectBest(
        _ hits: [AudiobookHit],
        query: String,
        requireTitleMatch: Bool,
        minimumTrackCount: Int
    ) -> AudiobookHit? {
        let q = normalizeKey(cleanPlatformTitle(query))
        var best: (hit: AudiobookHit, score: Double)?
        for hit in hits {
            if isNoiseTitle(hit.title) { continue }
            let key = normalizeKey(cleanPlatformTitle(hit.title))
            let match = titleMatchScore(title: key, query: q)
            if requireTitleMatch && match <= 0 { continue }
            if minimumTrackCount > 0, hit.trackCount > 0, hit.trackCount < minimumTrackCount { continue }
            var score = match
            if isDerivativeTitle(hit.title, query: query) { score -= 60 }
            if hit.trackCount > 0 {
                score += min(30.0, log10(Double(hit.trackCount + 1)) * 10)
            }
            if hit.playCount > 0 {
                score += min(25.0, log10(Double(hit.playCount + 1)) * 5)
            }
            if hit.finished == true { score += 3 }
            if hit.score > 0 { score += min(10.0, hit.score / 20) }
            if best == nil || score > best!.score {
                best = (hit, score)
            }
        }
        if let best { return best.hit }
        if requireTitleMatch { return nil }
        return hits.first { hit in
            if isNoiseTitle(hit.title) { return false }
            if minimumTrackCount > 0, hit.trackCount > 0, hit.trackCount < minimumTrackCount { return false }
            return true
        }
    }

    static func titleMatchScore(title: String, query: String) -> Double {
        let t = matchKey(title)
        let q = matchKey(query)
        guard !t.isEmpty, !q.isEmpty else { return 0 }
        if t == q { return 100 }
        if t.hasPrefix(q) || q.hasPrefix(t) { return 82 }
        if t.contains(q) { return 74 }
        if t.count >= 3, Array(t).sorted() == Array(q).sorted() { return 62 }
        if t.count >= 2, q.contains(t) { return 58 }
        return 0
    }

    static func normalizeKey(_ raw: String) -> String {
        var out = ""
        out.unicodeScalars.append(contentsOf: raw.lowercased().unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0)
        })
        return out
    }

    /// 匹配键：在 `normalizeKey` 基础上去掉「之」，让 `凡人修仙传之仙界篇` 与 `凡人修仙传仙界篇` 等价。
    static func matchKey(_ raw: String) -> String {
        normalizeKey(raw).replacingOccurrences(of: "之", with: "")
    }

    // MARK: - 标题 / 文本 / 封面清洗

    static func stripHTML(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        text = CoverScraper.unescapeHTML(text)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func cleanDesc(_ raw: String) -> String {
        var text = stripHTML(raw)
        // 截去「购买须知 / 重磅福利」等营销尾段
        let markers = ["购买须知", "重磅福利", "温馨提示", "版权声明", "收听福利", "订阅福利", "更多精彩", "点击订阅", "更新时间", "加更规则", "免责声明", "收听提示"]
        for marker in markers {
            if let r = text.range(of: marker) {
                text = String(text[..<r.lowerBound])
            }
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > 400 {
            return String(text.prefix(400)) + "…"
        }
        return text
    }

    /// 从标题 / 简介提取原著作者（`作者：XXX` 或 `XXX著`）。
    static func extractAuthor(title: String, intro: String) -> String {
        let text = stripHTML(title) + "\n" + stripHTML(intro)
        guard !text.isEmpty else { return "" }
        let patterns = [
            "作者[：:\\s]+([\\p{Han}A-Za-z0-9·]{2,12})",
            "([\\p{Han}·]{2,8})\\s*著"
        ]
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = text as NSString
            guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 else { continue }
            let cleaned = trimAuthorTail(ns.substring(with: m.range(at: 1)))
            if cleaned.count >= 2 { return cleaned }
        }
        return ""
    }

    static func trimAuthorTail(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let markers = ["剧情梗概", "剧情", "简介", "作品", "小说", "有声", "出品", "授权", "演播", "播讲", "主播", "内容"]
        for marker in markers {
            if let r = text.range(of: marker), r.lowerBound > text.startIndex {
                text = String(text[..<r.lowerBound])
            }
        }
        let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "丨|｜·,，。:："))
        return text.trimmingCharacters(in: trimSet)
    }

    /// 平台标题归一：去掉 `【免费】` / `VIP` 等营销标签与 `丨主播作品` 尾缀，得到干净书名。
    static func cleanPlatformTitle(_ raw: String) -> String {
        var text = stripHTML(raw)
        let parts = text.components(separatedBy: CharacterSet(charactersIn: "丨|｜"))
        if let first = parts.first {
            let trimmed = first.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { text = trimmed }
        }
        let marketing = ["免费", "VIP", "vip", "独家", "精品", "热播", "限时", "主播作品", "多人有声剧", "有声剧", "有声书", "广播剧", "演播", "播讲"]
        for token in marketing {
            text = text.replacingOccurrences(of: token, with: " ")
        }
        let cleaned = ScrapeNaming.cleanBookTitle(text)
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 书名保护：平台营销长标题不覆盖干净书名（保留清洗后原书名）。
    static func safeTitle(scraped: String, fallback: String) -> String {
        let raw = stripHTML(scraped)
        let cleaned = cleanPlatformTitle(raw)
        let fb = ScrapeNaming.cleanBookTitle(fallback).trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return fb.isEmpty ? fallback : fb }
        if containsMarketingCue(raw), !fb.isEmpty, normalizeKey(cleaned) != normalizeKey(fb) {
            return fb
        }
        return cleaned
    }

    static func containsMarketingCue(_ raw: String) -> Bool {
        let text = raw.lowercased()
        let cues = ["免费", "vip", "独家", "限时", "主播作品", "畅销", "热播", "精品", "多人有声剧", "有声剧", "有声书", "广播剧"]
        return cues.contains { text.contains($0) }
    }

    /// 封面 URL 归一：`//` 补 `https:`、剥离 `!op_type=...` / `!200` 缩放尾缀、微信读书 `/s_` 升 `/t6_`、
    /// 豆瓣 `/view/subject/(s|m)/public/` 升 `/l/public/`、iTunes `100x100bb` 升 `600x600bb`、统一 https。
    static func normalizeCoverURL(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        text = CoverScraper.unescapeHTML(text)
        if text.hasPrefix("//") { text = "https:" + text }
        if let bang = text.firstIndex(of: "!") {
            text = String(text[..<bang])
        }
        if text.contains("/s_") {
            text = text.replacingOccurrences(of: "/s_", with: "/t6_")
        }
        // 豆瓣小图 → 大图
        for size in ["s", "m"] {
            text = text.replacingOccurrences(of: "/view/subject/\(size)/public/", with: "/view/subject/l/public/")
        }
        // Apple Podcasts 100x100 缩略图 → 600x600 方图
        if text.contains("100x100bb") {
            text = text.replacingOccurrences(of: "100x100bb", with: "600x600bb")
        }
        if text.lowercased().hasPrefix("http://") {
            text = "https://" + String(text.dropFirst("http://".count))
        }
        guard text.lowercased().hasPrefix("https://") else { return "" }
        return text
    }
}
