import Foundation

/// 刮削结果（等价 `ts_meta["srcId|folderId"]`）。`failed` 为真时用原名兜底。
struct AlbumMeta: Codable, Hashable {
    var srcId: String
    var srcName: String
    var id: String
    var path: String
    var name: String
    var title: String
    var author: String
    var narrator: String
    var desc: String
    var cover: String
    var url: String
    var at: Double
    var coverFrom: String?
    var failed: Bool?
    /// 阶段 C：分类 / 元数据主来源 / 标签 / 完结状态（可选，旧 meta.json 无损解码）。
    var category: String?
    var metaSource: String?
    var tags: [String]?
    var isFinished: Bool?

    static func key(srcId: String, id: String) -> String { "\(srcId)|\(id)" }

    init(srcId: String, srcName: String, id: String, path: String, name: String) {
        self.srcId = srcId
        self.srcName = srcName
        self.id = id
        self.path = path
        self.name = name
        self.title = name
        self.author = ""
        self.narrator = ""
        self.desc = ""
        self.cover = ""
        self.url = ""
        self.at = 0
        self.category = nil
        self.metaSource = nil
        self.tags = nil
        self.isFinished = nil
    }
}

/// 与 app.js `parseName` / `nameCandidates` 逐条对齐的纯字符串规则。
enum ScrapeNaming {

    private static let tokenPattern = "[（(]?(全集|畅听|完结|精校|精修版|完整版|无删减|有声书|有声剧|多人有声剧|广播剧|有声读物|转存即听|免费)[)）]?"
    private static let seasonPattern = "第[一二三四五六七八九十\\d]+季"
    private static let seasonRangePattern = "\\d+\\s*[-~～—–至]\\s*\\d+\\s*季"
    private static let extPattern = "\\.[a-z0-9]{2,4}$"

    private static func regex(_ pattern: String, caseInsensitive: Bool = true) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
    }

    private static func replace(_ pattern: String, _ template: String, _ text: String) -> String {
        guard let re = regex(pattern) else { return text }
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        return re.stringByReplacingMatches(in: text, range: full, withTemplate: template)
    }

    private static func split(_ pattern: String, _ text: String) -> [String] {
        guard let re = regex(pattern) else { return [text] }
        let ns = text as NSString
        let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var result: [String] = []
        var cursor = 0
        for match in matches {
            result.append(ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            cursor = match.range.location + match.range.length
        }
        result.append(ns.substring(from: cursor))
        return result
    }

    private static func collapseSpaces(_ text: String) -> String {
        replace("\\s+", " ", text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripExtension(_ text: String) -> String {
        replace(extPattern, "", text)
    }

    struct ParsedName: Equatable {
        var title: String
        var author: String
        var narrator: String
    }

    /// 从文件夹名猜书名 / 作者 / 演播者（app.js:302-320）。
    static func parseName(_ name: String) -> ParsedName {
        let raw = stripExtension(name)
        let parts = split("[丨|｜]+|_+", raw)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var title = parts.first ?? raw
        title = replace(tokenPattern, "", title)
        title = replace(seasonPattern, "", title)
        title = replace(seasonRangePattern, "", title)
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        title = collapseSpaces(title)
        if title.count > 40 {
            title = String(title.prefix(40))
        }

        var author = ""
        if let last = parts.last {
            let candidate = last.trimmingCharacters(in: .whitespacesAndNewlines)
            if isValidCJKAlias(candidate), candidate != title {
                author = candidate
            }
        }

        var narrator = ""
        if let re = regex("^([一-龥]{2,4})(领衔|演播|主讲|播讲|播读)") {
            for part in parts {
                let ns = part as NSString
                if let m = re.firstMatch(in: part, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 {
                    narrator = ns.substring(with: m.range(at: 1))
                    break
                }
            }
        }

        if title.isEmpty { title = raw }
        return ParsedName(title: title, author: author, narrator: narrator)
    }

    private static func isValidCJKAlias(_ text: String) -> Bool {
        guard let re = regex("^[一-龥·]{2,6}$", caseInsensitive: false) else { return false }
        let ns = text as NSString
        return re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) != nil
    }

    /// 依次尝试的候选书名（最多 4 个，app.js:321-352）。
    static func nameCandidates(_ name: String) -> [String] {
        let raw = stripExtension(name)
        var out: [String] = []

        func clean(_ x: String) -> String {
            var v = x
            v = replace("[【】\\[\\]（）()《》〈〉“”\"']", " ", v)
            v = replace(tokenPattern, " ", v)
            v = replace(seasonPattern, " ", v)
            return collapseSpaces(v)
        }
        func add(_ x: String) {
            let v = clean(x)
            if v.count >= 2 && v.count <= 40 && !out.contains(v) {
                out.append(v)
            }
        }
        func stripTag(_ x: String) -> String {
            replace("^\\s*[【\\[（(][^】\\]）)]{0,14}[】\\]）)]\\s*", "", x)
        }
        func head(_ x: String) -> String {
            split("[-−–—:：,，/]", x).first ?? x
        }

        var segs = split("[丨|｜]+|_+", raw)
        if segs.isEmpty { segs = [raw] }
        if segs.isEmpty { segs = [""] }
        add(head(replace(seasonRangePattern, " ", stripTag(raw))))
        add(head(stripTag(segs[0])))
        add(head(segs[0]))
        add(head(stripTag(raw)))
        add(segs[0])
        return Array(out.prefix(4))
    }

    // MARK: - 阶段 B：书名清洗（书库扫描 / 封面链用）

    private static let bracketPairPattern = "[【\\[（(][^】\\]）)]{0,40}[】\\]）)]"
    private static let bracketNoisePattern = "(完结|畅听|精校|精修|完整版?|无删减|全本|全集|免费|有声书|有声剧|多人有声剧|广播剧|播讲|演播|主讲|主播|朗读|配音|听书|第?[0-9一二三四五六七八九十]+季|\\d+\\s*[-~—–至]\\s*\\d+\\s*[集回章话卷部册]?|全?\\s*\\d+\\s*[集回章话]|(?:mp3|m4a|m4b|flac|aac|wav|ape|ogg|opus|wma|aiff?|aifc|caf|alac|amr|ac3|eac3|flv|asf|rmvb|rm|mov|m4v|mkv|webm|avi|3gp|wv|tta|dsf|dff|无损|高音质|高品质|hq|sq|\\d{2,3}\\s*[kK]))"

    /// 剥离方括号/书名号标签、集数范围与音质格式尾缀，得到干净书名。
    /// 与 `parseName` / `nameCandidates` 相互独立，不改变它们的既有输出。
    static func cleanBookTitle(_ raw: String) -> String {
        var text = stripExtension(raw)
        // 书名号：只去符号，保留内容
        text = replace("[《》〈〉]", "", text)
        // 方括号 / 圆括号：内容命中噪音标签则整段去掉，否则只去括号保留内容
        if let re = regex(bracketPairPattern), let noiseRe = regex(bracketNoisePattern) {
            let ns = text as NSString
            let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                let token = ns.substring(with: match.range)
                guard token.count >= 2 else { continue }
                let inner = String(token.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                let innerNS = inner as NSString
                let noise = inner.isEmpty || noiseRe.firstMatch(in: inner, range: NSRange(location: 0, length: innerNS.length)) != nil
                let replacement = noise ? " " : " " + inner + " "
                text = (text as NSString).replacingCharacters(in: match.range, with: replacement)
            }
        }
        // 集数范围 / 全N回 / 更新至N集 / N集
        text = replace("第?\\s*\\d+\\s*[-~—–至]\\s*\\d+\\s*[集回章话]", " ", text)
        text = replace("(?:全|共)\\s*\\d+\\s*[集回章话]", " ", text)
        text = replace("更新至\\s*\\d+\\s*[集回章话]", " ", text)
        text = replace("\\d+\\s*[集回章话]", " ", text)
        // 末尾孤立区间尾缀（如「我的26岁女房客 1-400」「书 801-1200(完)」），不误伤「1984」「我的26岁女房客」
        text = replace("(?<=[^\\d\\s])[\\s_\\-]*\\d{1,5}\\s*[-~—–至]\\s*\\d{1,5}\\s*(?:[集回章话卷部册])?(?:\\s*[(（]?(?:完|完结|全|终)\\s*[)）]?)?\\s*$", " ", text)
        // 音质 / 格式尾缀（独立 token，避免误伤书名里的字母）
        text = replace("(?<![A-Za-z0-9])(?:mp3|m4a|m4b|m4r|m4p|flac|aac|wav|aif|aiff|aifc|caf|alac|mp2|mp1|mpa|ape|ogg|oga|opus|spx|wma|asf|wv|mpc|tta|amr|awb|ac3|eac3|ec3|dsf|dff|ra|rmvb|rm|mka|weba|pcm|midi?|mp4|m4v|mov|mkv|flv|f4a|f4v|webm|avi|3gp|3g2|ts|m2ts|mpg|mpeg|无损|高音质|高品质|hq|sq|\\d{2,3}\\s*[kK])(?![A-Za-z0-9])", " ", text)
        // 既有噪音词与季号
        text = replace(tokenPattern, " ", text)
        text = replace(seasonPattern, " ", text)
        text = replace(seasonRangePattern, " ", text)
        text = collapseSpaces(text)
        let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-_|｜丨·•,，、:：~"))
        text = text.trimmingCharacters(in: trimSet)
        text = collapseSpaces(text)
        if text.count > 40 {
            text = String(text.prefix(40)).trimmingCharacters(in: trimSet)
        }
        if text.isEmpty {
            text = stripExtension(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }
}
