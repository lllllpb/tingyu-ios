import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 有声书多源刮削产出（封面 + 文本元数据：作者 / 演播 / 简介 / 分类 / 来源）。
struct CoverScrapeOutcome: Equatable, Sendable {
    var coverURL: String = ""
    var coverSource: CoverSource = .vector
    var title: String?
    var author: String?
    var narrator: String?
    var desc: String?
    var category: String?
    var metaSource: String?
    var tags: [String]?
    var isFinished: Bool?
    var url: String?
    var matchedQuery: String?
    var baikeHit: Bool = false
}

/// 有声书刮削链（单步超时 ≤ 8s，失败静默降级）：
/// 1. 目录内自带封面（directory）；即便命中仍继续补刮文本元数据
/// 2. 有声书主链：喜马拉雅 → 猫耳 FM → 蜻蜓 FM（演播 / 简介 / 分类 / 标签 / 高清方封）
/// 3. 缺原著作者或缺封面时：微信读书 → 豆瓣读书 → Apple 播客 → 百度百科
/// 4. 封面兜底：搜狗 → 必应 → 矢量书封
final class CoverScraper: @unchecked Sendable {
    static let stepTimeout: TimeInterval = 8
    /// 有声书接口单步超时（≤ 6s）
    static let metaTimeout: TimeInterval = 6

    /// 专用无 Cookie 会话：禁系统 Cookie 托管，重定向由 HTTPRedirectDelegate 保留 UA/Referer/Cookie（跨 host 剥离 Authorization）。
    static let netSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = stepTimeout
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        return URLSession(configuration: config, delegate: HTTPRedirectDelegate.shared, delegateQueue: nil)
    }()

    let directoryProvider: @Sendable (Book) async -> String?
    let ximalayaLookup: @Sendable ([String]) async -> AudiobookHit?
    let missevanLookup: @Sendable ([String]) async -> AudiobookHit?
    let qingtingLookup: @Sendable ([String]) async -> AudiobookHit?
    let wereadLookup: @Sendable ([String]) async -> AudiobookHit?
    let doubanLookup: @Sendable ([String]) async -> AudiobookHit?
    let podcastLookup: @Sendable ([String]) async -> AudiobookHit?
    let baikeLookup: @Sendable ([String]) async -> BaikeHit?
    let sogouSearch: @Sendable (String) async -> [String]?
    let bingSearch: @Sendable (String) async -> [String]?

    /// 生产默认依赖；单测可完整注入（不触发任何网络）。
    init(
        directoryProvider: (@Sendable (Book) async -> String?)? = nil,
        ximalayaLookup: (@Sendable ([String]) async -> AudiobookHit?)? = nil,
        missevanLookup: (@Sendable ([String]) async -> AudiobookHit?)? = nil,
        qingtingLookup: (@Sendable ([String]) async -> AudiobookHit?)? = nil,
        wereadLookup: (@Sendable ([String]) async -> AudiobookHit?)? = nil,
        doubanLookup: (@Sendable ([String]) async -> AudiobookHit?)? = nil,
        podcastLookup: (@Sendable ([String]) async -> AudiobookHit?)? = nil,
        baikeLookup: (@Sendable ([String]) async -> BaikeHit?)? = nil,
        sogouSearch: (@Sendable (String) async -> [String]?)? = nil,
        bingSearch: (@Sendable (String) async -> [String]?)? = nil
    ) {
        self.directoryProvider = directoryProvider ?? { _ in nil }
        let audiobook = AudiobookScraper(timeout: Self.metaTimeout)
        self.ximalayaLookup = ximalayaLookup ?? { candidates in
            await audiobook.searchXimalaya(candidates: candidates)
        }
        self.missevanLookup = missevanLookup ?? { candidates in
            await audiobook.searchMissevan(candidates: candidates)
        }
        self.qingtingLookup = qingtingLookup ?? { candidates in
            await audiobook.searchQingting(candidates: candidates)
        }
        self.wereadLookup = wereadLookup ?? { candidates in
            await audiobook.lookupWeread(candidates: candidates)
        }
        self.doubanLookup = doubanLookup ?? { candidates in
            await audiobook.searchDouban(candidates: candidates)
        }
        self.podcastLookup = podcastLookup ?? { candidates in
            await audiobook.searchPodcast(candidates: candidates)
        }
        let baike = BaikeScraper(timeout: Self.stepTimeout)
        self.baikeLookup = baikeLookup ?? { candidates in
            await baike.scrapeWithCandidates(candidates)
        }
        self.sogouSearch = sogouSearch ?? { query in
            await CoverScraper.searchSogou(query: query)
        }
        self.bingSearch = bingSearch ?? { query in
            await CoverScraper.searchBing(query: query)
        }
    }

    func scrape(book: Book, candidates override: [String]? = nil) async -> CoverScrapeOutcome {
        if book.coverLocked {
            return CoverScrapeOutcome(
                coverURL: book.coverURL,
                coverSource: book.coverSource,
                title: book.title,
                author: book.author.isEmpty ? nil : book.author,
                narrator: book.narrator.isEmpty ? nil : book.narrator,
                desc: book.desc.isEmpty ? nil : book.desc,
                category: book.category,
                metaSource: book.metaSource,
                tags: book.tags,
                isFinished: book.isFinished
            )
        }

        let rawFolder = book.folderName.isEmpty ? book.title : book.folderName
        let effectiveFolder = LibraryScanner.isVolumeOrContainerName(rawFolder)
            ? LibraryScanner.effectiveBookName(folderName: rawFolder, dirPath: book.dirPath)
            : rawFolder
        let cleaned = ScrapeNaming.cleanBookTitle(effectiveFolder)
        let candidates = Self.candidates(cleaned: cleaned, folderName: effectiveFolder, override: override)
        var outcome = CoverScrapeOutcome()

        // 1) 目录内自带封面（锁定封面，但继续补刮文本元数据）
        if let directoryURL = await limited(Self.stepTimeout, { await self.directoryProvider(book) }),
           Self.isValidCoverURL(directoryURL) {
            outcome.coverURL = directoryURL
            outcome.coverSource = .directory
        }

        // 2) 有声书主链：喜马拉雅 → 猫耳 FM → 蜻蜓 FM
        if let hit = await limited(Self.metaTimeout, { await self.ximalayaLookup(candidates) }) {
            applyAudiobook(hit, to: &outcome)
        } else if let hit = await limited(Self.metaTimeout, { await self.missevanLookup(candidates) }) {
            applyAudiobook(hit, to: &outcome)
        } else if let hit = await limited(Self.metaTimeout, { await self.qingtingLookup(candidates) }) {
            applyAudiobook(hit, to: &outcome)
        }

        // 3) 缺原著作者 / 缺封面：微信读书 → 豆瓣读书 → Apple 播客 → 百度百科
        if needsTextFill(outcome),
           let weread = await limited(Self.metaTimeout, { await self.wereadLookup(candidates) }) {
            if outcome.author?.isEmpty ?? true, let a = Self.nonEmpty(weread.author) { outcome.author = a }
            if outcome.desc?.isEmpty ?? true, let d = Self.nonEmpty(weread.desc) { outcome.desc = d }
            if outcome.coverURL.isEmpty, Self.isValidRemoteURL(weread.coverURL) {
                outcome.coverURL = weread.coverURL
                outcome.coverSource = .weread
            }
            if outcome.metaSource == nil { outcome.metaSource = weread.source.rawValue }
            if outcome.matchedQuery == nil, !weread.query.isEmpty { outcome.matchedQuery = weread.query }
        }
        if needsTextFill(outcome),
           let hit = await limited(Self.metaTimeout, { await self.doubanLookup(candidates) }) {
            if outcome.author?.isEmpty ?? true, let a = Self.nonEmpty(hit.author) { outcome.author = a }
            if outcome.desc?.isEmpty ?? true, let d = Self.nonEmpty(hit.desc) { outcome.desc = d }
            if outcome.coverURL.isEmpty, Self.isValidRemoteURL(hit.coverURL) {
                outcome.coverURL = hit.coverURL
                outcome.coverSource = .douban
            }
            if outcome.metaSource == nil { outcome.metaSource = hit.source.rawValue }
            if outcome.matchedQuery == nil, !hit.query.isEmpty { outcome.matchedQuery = hit.query }
        }
        if needsTextFill(outcome),
           let hit = await limited(Self.metaTimeout, { await self.podcastLookup(candidates) }) {
            if outcome.author?.isEmpty ?? true, let a = Self.nonEmpty(hit.author) { outcome.author = a }
            if outcome.category?.isEmpty ?? true, let c = Self.nonEmpty(hit.category) { outcome.category = c }
            if outcome.coverURL.isEmpty, Self.isValidRemoteURL(hit.coverURL) {
                outcome.coverURL = hit.coverURL
                outcome.coverSource = .podcast
            }
            if outcome.metaSource == nil { outcome.metaSource = hit.source.rawValue }
            if outcome.matchedQuery == nil, !hit.query.isEmpty { outcome.matchedQuery = hit.query }
        }
        if needsTextFill(outcome),
           let hit = await limited(Self.stepTimeout, { await self.baikeLookup(candidates) }) {
            outcome.baikeHit = true
            if outcome.metaSource == nil { outcome.metaSource = CoverSource.baike.rawValue }
            if let t = Self.nonEmpty(hit.result.title) { outcome.title = t }
            if let a = Self.nonEmpty(hit.result.author) { outcome.author = a }
            if outcome.desc?.isEmpty ?? true, let d = Self.nonEmpty(hit.result.desc) { outcome.desc = d }
            if outcome.url == nil { outcome.url = hit.result.url }
            outcome.matchedQuery = hit.query
            if outcome.coverURL.isEmpty, Self.isValidRemoteURL(hit.result.cover) {
                outcome.coverURL = hit.result.cover
                outcome.coverSource = .baike
            }
        }

        // 4) 封面兜底：搜狗 → 必应 → 矢量书封
        if outcome.coverURL.isEmpty {
            let queryTitle = ScrapeNaming.cleanBookTitle(outcome.title?.isEmpty == false ? (outcome.title ?? cleaned) : cleaned)
            let query = "\(queryTitle) 小说封面"
            if let list = await limited(Self.stepTimeout, { await self.sogouSearch(query) }),
               let url = Self.sanitizeImageURLs(list).first {
                outcome.coverURL = url
                outcome.coverSource = .sogou
                return outcome
            }
            if let list = await limited(Self.stepTimeout, { await self.bingSearch(query) }),
               let url = Self.sanitizeImageURLs(list).first {
                outcome.coverURL = url
                outcome.coverSource = .bing
                return outcome
            }
            outcome.coverURL = ""
            outcome.coverSource = .vector
        }
        return outcome
    }

    private func applyAudiobook(_ hit: AudiobookHit, to outcome: inout CoverScrapeOutcome) {
        if let n = Self.nonEmpty(hit.narrator) { outcome.narrator = n }
        if outcome.author?.isEmpty ?? true, let a = Self.nonEmpty(hit.author) { outcome.author = a }
        if outcome.desc?.isEmpty ?? true, let d = Self.nonEmpty(hit.desc) { outcome.desc = d }
        if let c = Self.nonEmpty(hit.category) { outcome.category = c }
        if !hit.tags.isEmpty { outcome.tags = hit.tags }
        if let finished = hit.finished { outcome.isFinished = finished }
        if outcome.metaSource == nil { outcome.metaSource = hit.source.rawValue }
        if outcome.matchedQuery == nil, !hit.query.isEmpty { outcome.matchedQuery = hit.query }
        if outcome.coverURL.isEmpty, Self.isValidRemoteURL(hit.coverURL) {
            outcome.coverURL = hit.coverURL
            outcome.coverSource = hit.source
        }
    }

    private func needsTextFill(_ outcome: CoverScrapeOutcome) -> Bool {
        let author = outcome.author?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cover = outcome.coverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return author.isEmpty || cover.isEmpty
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let v = value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return nil }
        return v
    }

    // MARK: - 候选书名

    static func candidates(cleaned: String, folderName: String, override: [String]?) -> [String] {
        var out: [String] = []
        func add(_ raw: String) {
            let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty && !out.contains(v) { out.append(v) }
        }
        if let override {
            for raw in override { add(ScrapeNaming.cleanBookTitle(raw)) }
            if !out.isEmpty { return Array(out.prefix(4)) }
        }
        add(cleaned)
        for c in ScrapeNaming.nameCandidates(folderName.isEmpty ? cleaned : folderName) { add(c) }
        if out.isEmpty { add(folderName) }
        return Array(out.prefix(4))
    }

    // MARK: - 超时包装（单步 ≤ 8s）

    private func limited<T: Sendable>(_ seconds: TimeInterval, _ operation: @escaping @Sendable () async -> T?) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await operation() }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(0.1, seconds) * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    // MARK: - URL 校验 / 清洗

    static func isValidRemoteURL(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return t.hasPrefix("http://") || t.hasPrefix("https://")
    }

    static func isValidCoverURL(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return t.hasPrefix("http://") || t.hasPrefix("https://") || t.hasPrefix("file://")
    }

    static func unescapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#34;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "\\/", with: "/")
            .replacingOccurrences(of: "\\u002F", with: "/")
            .replacingOccurrences(of: "\\u002f", with: "/")
    }

    static func normalizeImageURL(_ raw: String) -> String? {
        var s = unescapeHTML(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("//") { s = "https:" + s }
        let lower = s.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return nil }
        guard !s.contains(" "), !s.contains("\n"), !s.contains("\t") else { return nil }
        let trailing = CharacterSet(charactersIn: "\"'<>),]}")
        while let last = s.last, let scalar = last.unicodeScalars.first, trailing.contains(scalar) {
            s.removeLast()
        }
        guard let comp = URLComponents(string: s), let host = comp.host, !host.isEmpty else { return nil }
        let pathLower = comp.path.lowercased()
        let combined = (host + pathLower + "?" + (comp.query ?? "")).lowercased()
        let junkTokens = ["favicon", "logo", "avatar", "sprite", "placeholder", "spacer", "blank.gif", "loading", "icon_"]
        for token in junkTokens where combined.contains(token) { return nil }
        let ext: String = {
            if let dot = pathLower.lastIndex(of: ".") {
                let suffix = String(pathLower[pathLower.index(after: dot)...])
                return suffix.contains("/") ? "" : suffix
            }
            return ""
        }()
        let allowedExts: Set<String> = ["jpg", "jpeg", "png", "webp", "bmp"]
        let disallowedExts: Set<String> = ["gif", "svg", "ico", "html", "htm", "js", "css", "json", "php", "txt", "exe"]
        if disallowedExts.contains(ext) { return nil }
        if !ext.isEmpty && !allowedExts.contains(ext) { return nil }
        return s
    }

    /// 过滤非 http(s) 与明显无效图，去重保序，最多 10 个。
    static func sanitizeImageURLs(_ raw: [String]) -> [String] {
        var out: [String] = []
        for item in raw {
            guard let url = normalizeImageURL(item) else { continue }
            if !out.contains(url) { out.append(url) }
            if out.count >= 10 { break }
        }
        return out
    }

    static func quotedFieldURLs(in text: String, keys: [String]) -> [String] {
        let escaped = keys.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        guard let re = try? NSRegularExpression(pattern: "\"(?:\(escaped))\"\\s*:\\s*\"([^\"]+)\"", options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        var out: [String] = []
        for match in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) where match.numberOfRanges > 1 {
            out.append(ns.substring(with: match.range(at: 1)))
        }
        return out
    }

    static func attributeURLs(in text: String, attribute: String) -> [String] {
        let escaped = NSRegularExpression.escapedPattern(for: attribute)
        guard let re = try? NSRegularExpression(pattern: "\(escaped)\\s*=\\s*[\"']([^\"']+)[\"']", options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        var out: [String] = []
        for match in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) where match.numberOfRanges > 1 {
            out.append(ns.substring(with: match.range(at: 1)))
        }
        return out
    }

    static func bareImageURLs(in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: "https?://[^\"'\\s<>]+?\\.(?:jpg|jpeg|png|webp)(?:\\?[^\"'\\s<>]*)?", options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        var out: [String] = []
        for match in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out.append(ns.substring(with: match.range))
        }
        return out
    }

    // MARK: - 搜狗 / 必应解析（纯函数，可单测）

    static func parseSogouImages(_ data: Data) -> [String] {
        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else { return [] }
        let normalized = unescapeHTML(text)
        let fields = quotedFieldURLs(in: normalized, keys: ["picUrl", "pic_url", "oriPicUrl", "ori_pic_url", "thumbUrl", "thumb_url", "oriPic"])
        let bare = bareImageURLs(in: normalized)
        return sanitizeImageURLs(fields + bare)
    }

    static func parseBingImages(_ data: Data) -> [String] {
        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else { return [] }
        let normalized = unescapeHTML(text)
        let fields = quotedFieldURLs(in: normalized, keys: ["murl", "mediaurl", "turl", "url"])
        let attrs = attributeURLs(in: normalized, attribute: "url")
        let bare = bareImageURLs(in: normalized)
        return sanitizeImageURLs(fields + attrs + bare)
    }

    // MARK: - 搜狗 / 必应抓取（真实网络）

    private static func fetchCandidates(urlString: String, referer: String, parser: (Data) -> [String]) async -> [String] {
        guard let url = URL(string: urlString) else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = stepTimeout
        request.setValue(TingShuHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        do {
            let (data, response) = try await netSession.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return [] }
            return parser(data)
        } catch {
            return []
        }
    }

    static func searchSogou(query: String) async -> [String]? {
        guard let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return [] }
        let urls = [
            "https://pic.sogou.com/napi/pc/searchList?mode=1&start=0&xml_len=8&query=\(q)",
            "https://pic.sogou.com/pics?query=\(q)"
        ]
        for url in urls {
            let found = await fetchCandidates(urlString: url, referer: "https://pic.sogou.com/", parser: parseSogouImages)
            if !found.isEmpty { return found }
        }
        return []
    }

    static func searchBing(query: String) async -> [String]? {
        guard let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return [] }
        let urls = [
            "https://www.bing.com/images/async?q=\(q)&first=0&count=8&mmasync=1",
            "https://cn.bing.com/images/search?q=\(q)&format=rss&count=8"
        ]
        for url in urls {
            let found = await fetchCandidates(urlString: url, referer: "https://www.bing.com/", parser: parseBingImages)
            if !found.isEmpty { return found }
        }
        return []
    }
}

/// 目录内自带封面落本地缓存：夸克/WebDAV 带鉴权解析后下载，本地走书签读取，
/// 成功写 `library_covers/local-<bookHash>-<dataHash>.img` 并返回 file:// URL，保证不死链。
enum DirectoryCoverCache {
    static func materialize(source: Source, item: MediaItem, bookId: String, resolver: MediaResolver, coversDir: URL) async -> String? {
        let data: Data?
        if source.type == .local {
            let path = item.path.isEmpty ? item.id : item.path
            let url = URL(fileURLWithPath: path)
            let bookmarks = source.bookmark.map { [$0] } ?? []
            data = LocalFolderClient.readFileData(at: url, bookmarks: bookmarks)
        } else {
            data = await fetchRemote(source: source, item: item, resolver: resolver)
        }
        guard let data, data.count >= 16, looksLikeImage(data) else { return nil }
        let fm = FileManager.default
        try? fm.createDirectory(at: coversDir, withIntermediateDirectories: true)
        let bookPrefix = "local-" + String(MD5.hex(bookId).prefix(8))
        if let names = try? fm.contentsOfDirectory(atPath: coversDir.path) {
            for name in names where name.hasPrefix(bookPrefix) {
                try? fm.removeItem(at: coversDir.appendingPathComponent(name))
            }
        }
        let dataHash = String(MD5.hex(Data(data.prefix(4096))).prefix(8))
        let fileURL = coversDir.appendingPathComponent("\(bookPrefix)-\(dataHash).img")
        do {
            try data.write(to: fileURL, options: [.atomic])
            return fileURL.absoluteString
        } catch {
            return nil
        }
    }

    private static func fetchRemote(source: Source, item: MediaItem, resolver: MediaResolver) async -> Data? {
        do {
            let resolved = try await resolver.resolve(source: source, item: item)
            guard let url = URL(string: resolved.url) else { return nil }
            var request = URLRequest(url: url)
            request.timeoutInterval = CoverScraper.stepTimeout
            request.setValue(TingShuHTTP.userAgent, forHTTPHeaderField: "User-Agent")
            for (k, v) in resolved.headers where k.lowercased() != "range" {
                request.setValue(v, forHTTPHeaderField: k)
            }
            let (data, response) = try await CoverScraper.netSession.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            return data
        } catch {
            return nil
        }
    }

    static func looksLikeImage(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(16))
        guard bytes.count >= 4 else { return false }
        if bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF { return true } // JPEG
        if bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 { return true } // PNG
        if bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38 { return true } // GIF
        if bytes[0] == 0x42 && bytes[1] == 0x4D { return true } // BMP
        if bytes.count >= 12 {
            if bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46 &&
               bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50 { return true } // WEBP
            if bytes[4] == 0x66 && bytes[5] == 0x74 && bytes[6] == 0x79 && bytes[7] == 0x70 { return true } // HEIC/AVIF
        }
        return false
    }
}
