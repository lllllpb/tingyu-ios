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
        // 阶段 F：标注式作者（`何马著` / `作者：天蚕土豆` / `著：某某`）优先于尾段猜测
        let authorPatterns = [
            "([一-龥·]{2,6})著",
            "作者[：:\\s]+([一-龥·]{2,8})",
            "(?:著|原著)[：:\\s]+([一-龥·]{2,8})"
        ]
        for pattern in authorPatterns {
            guard let re = regex(pattern, caseInsensitive: false) else { continue }
            let ns = raw as NSString
            if let m = re.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 {
                let v = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                if v.count >= 2 {
                    author = v
                    break
                }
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
        if narrator.isEmpty {
            if let re = regex("(?:主播|演播|播讲|播音|朗读|配音)[：:\\s]*([一-龥·]{2,6})", caseInsensitive: false) {
                let ns = raw as NSString
                if let m = re.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 {
                    let v = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if v.count >= 2 { narrator = v }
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

    /// 依次尝试的候选书名（最多 4 个；主名 → 单字母前缀去字母 → 别名 → 主名头部 → 原串首段）。
    static func nameCandidates(_ name: String) -> [String] {
        let raw = stripExtension(name)
        let splitName = splitBookName(name)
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
        func head(_ x: String) -> String {
            split("[-−–—:：,，/、·]", x).first ?? x
        }

        add(splitName.core)
        // 单字母前缀：`L龙族` → `龙族`
        if let re = regex("^[A-Za-z][\\s\\-_]*([一-龥].*)$", caseInsensitive: false) {
            let ns = splitName.core as NSString
            if let m = re.firstMatch(in: splitName.core, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 {
                add(ns.substring(with: m.range(at: 1)))
            }
        }
        for alias in splitName.aliases { add(alias) }
        add(head(splitName.core))
        // 原串首个 丨|｜ 段，去边缘符号
        let segs = split("[丨|｜]", raw)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let first = segs.first {
            let edge = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-_·•,，、:：~—–【】[]（）()《》"))
            add(first.trimmingCharacters(in: edge))
        }
        return Array(out.prefix(4))
    }

    // MARK: - 阶段 B：书名清洗（书库扫描 / 封面链用）

    private static let bracketPairPattern = "[【\\[（(][^】\\]）)]{0,40}[】\\]）)]"
    private static let bracketNoisePattern = "(完结|畅听|精校|精修|完整版?|无删减|全本|全集|免费|有声书|有声剧|多人有声剧|广播剧|播讲|演播|主讲|主播|朗读|配音|听书|第?[0-9一二三四五六七八九十]+季|\\d+\\s*[-~—–至]\\s*\\d+\\s*[集回章话卷部册]?|全?\\s*\\d+\\s*[集回章话]|(?:mp3|m4a|m4b|flac|aac|wav|ape|ogg|opus|wma|aiff?|aifc|caf|alac|amr|ac3|eac3|flv|asf|rmvb|rm|mov|m4v|mkv|webm|avi|3gp|wv|tta|dsf|dff|无损|高音质|高品质|hq|sq|\\d{2,3}\\s*[kK]))"

    private static let bracketDropKeywords = "作者|原著|主播|演播|播讲|播音|朗读|配音|出品|制作|监制|工作室|著|版|全集|完结|完本|全本|完整|精校|精修|无删减|免费|畅听|有声|多人|广播剧|更新|连载|持续|集|部|季|卷|册|回|章|篇|附录|花絮|番外|典藏|珍藏|收藏|高清|格式|转存|即听|合集|系列|巨作|力作|热播|畅销|口碑|新作|附赠|彩蛋|精品"
    private static let creditWords = "作者|原著|著|演播|播讲|播音|主播|朗读|配音|出品|制作|监制|策划|工作室|声创|说书|FM|剧社|团队|文化|传媒|听书|电台|演播室"
    private static let genreWords = "玄幻|悬疑|历史|多人剧|有声剧|广播剧|有声书|有声小说|克苏鲁|奇幻|修仙|都市|穿越|灵异|科幻|武侠|言情|小说|评书"
    private static let tailNoiseWords = "持续更新|更新中|更新|连载|完结|完本|全集|完整版|有声小说|有声书|有声剧|多人剧|广播剧|高清|珍藏版|收藏版|典藏版|在线听|转存即听|免费|畅听|精校|精修|无删减|有声读物"

    private static func hasMatch(_ pattern: String, _ text: String, caseInsensitive: Bool = true) -> Bool {
        guard let re = regex(pattern, caseInsensitive: caseInsensitive) else { return false }
        let ns = text as NSString
        return re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) != nil
    }

    private static func isBracketNoise(_ inner: String) -> Bool {
        let t = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return true }
        if hasMatch("^[0-9]+$", t, caseInsensitive: false) { return true }
        if hasMatch("^[0-9一二三四五六七八九十百零]+\\s*[-~～—–至]\\s*[0-9一二三四五六七八九十百零]+$", t, caseInsensitive: false) { return true }
        if hasMatch("^[0-9一二三四五六七八九十百零]+[部季集卷册回篇章]$", t, caseInsensitive: false) { return true }
        if hasMatch(bracketDropKeywords, t) { return true }
        return false
    }

    /// 段落是否更像署名 / 题材说明而非书名（用于 `G丨书名丨...` 这类单字母首段）。
    private static func looksLikeCredit(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return true }
        if hasMatch("^[0-9]+$", text, caseInsensitive: false) { return true }
        if hasMatch(creditWords, text) { return true }
        if hasMatch(genreWords, text) { return true }
        let stripped = replace("\\s*[(（][0-9]+[)）]\\s*$", "", text)
        if hasMatch("^[一-龥]{2,6}$", stripped, caseInsensitive: false) { return true }
        if hasMatch("^[一-龥]+·[一-龥]+$", stripped, caseInsensitive: false) { return true }
        return false
    }

    /// 分类剥离书名噪声：先识别书名号/括号/分段/署名标注，再走集数、格式、季号与尾缀清洗。
    /// 返回干净主名 `core` 与别名 `aliases`（如 `《两汉风云》`、`(阴阳冕)` 等）。
    static func splitBookName(_ raw: String) -> (core: String, aliases: [String]) {
        var aliases: [String] = []
        var text = stripExtension(raw)

        // 书名号：开头保留内容；中间记为别名并从正文删除
        if let re = regex("《([^》]{1,60})》") {
            let ns = text as NSString
            let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                guard match.numberOfRanges > 1 else { continue }
                let inner = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                let prefix = ns.substring(to: match.range.location)
                let atStart = prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if atStart {
                    text = (text as NSString).replacingCharacters(in: match.range, with: inner)
                } else {
                    if inner.count >= 2 { aliases.append(inner) }
                    text = (text as NSString).replacingCharacters(in: match.range, with: " ")
                }
            }
        }
        text = replace("[〈〉]", "", text)

        // 方括号 / 圆括号：噪声整段丢弃；非噪声汉字记为别名后丢弃；纯 ASCII 直接丢
        if let re = regex(bracketPairPattern) {
            let ns = text as NSString
            let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                guard match.range.length >= 2 else { continue }
                let token = ns.substring(with: match.range)
                let inner = String(token.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                if !isBracketNoise(inner), hasMatch("[一-龥]", inner, caseInsensitive: false), inner.count >= 2 {
                    aliases.append(inner)
                }
                text = (text as NSString).replacingCharacters(in: match.range, with: " ")
            }
        }

        // 按 丨|｜ 分段取主名；首段仅单字符（如 `G`）时取后面第一个像书名的段
        let segs = split("[丨|｜]", text)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var base = segs.first ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.count <= 1, segs.count > 1 {
            if let alt = segs.dropFirst().first(where: { $0.count >= 2 && !looksLikeCredit($0) }) {
                base = alt
            }
        }
        text = base

        // 署名标注尾巴 / `@ & +` 截断 / 汉字间连字符归一
        text = replace("(?:著|原著|播|演播|播讲|主播|作者|播音|朗读|配音)\\s*[：:].*$", "", text)
        for mark in ["@", "＆", "&", "+", "＋"] {
            if let r = text.range(of: mark) {
                text = String(text[..<r.lowerBound])
            }
        }
        text = replace("(?<=[一-龥])[-—–](?=[一-龥])", "", text)

        // 既有清洗：集数范围 / 全N回 / 更新至N集 / N集
        text = replace("第?\\s*\\d+\\s*[-~—–至]\\s*\\d+\\s*[集回章话]", " ", text)
        text = replace("(?:全|共)\\s*\\d+\\s*[集回章话]", " ", text)
        text = replace("更新至\\s*\\d+\\s*[集回章话]", " ", text)
        text = replace("\\d+\\s*[集回章话]", " ", text)
        // 末尾孤立区间尾缀（如「我的26岁女房客 1-400」「书 801-1200(完)」），不误伤「1984」
        text = replace("(?<=[^\\d\\s])[\\s_\\-]*\\d{1,5}\\s*[-~—–至]\\s*\\d{1,5}\\s*(?:[集回章话卷部册])?(?:\\s*[(（]?(?:完|完结|全|终)\\s*[)）]?)?\\s*$", " ", text)
        // 音质 / 格式尾缀（独立 token，避免误伤书名里的字母）
        text = replace("(?<![A-Za-z0-9])(?:mp3|m4a|m4b|m4r|m4p|flac|aac|wav|aif|aiff|aifc|caf|alac|mp2|mp1|mpa|ape|ogg|oga|opus|spx|wma|asf|wv|mpc|tta|amr|awb|ac3|eac3|ec3|dsf|dff|ra|rmvb|rm|mka|weba|pcm|midi?|mp4|m4v|mov|mkv|flv|f4a|f4v|webm|avi|3gp|3g2|ts|m2ts|mpg|mpeg|无损|高音质|高品质|hq|sq|\\d{2,3}\\s*[kK])(?![A-Za-z0-9])", " ", text)
        // 既有噪音词与季号
        text = replace(tokenPattern, " ", text)
        text = replace(seasonPattern, " ", text)
        text = replace(seasonRangePattern, " ", text)

        // 循环剥离尾部噪音：分隔符 / 更新与版本词 / 集数区间 / 全N回 / N部全 / 有声剧N篇 / X版
        let tailPatterns: [String] = [
            "[\\s\\-_|｜丨·•,，、:：~—–]+$",
            "(?:" + tailNoiseWords + ")$",
            "第?\\s*\\d+\\s*[-~～—–至]\\s*\\d+\\s*[部季集卷册回篇章]?\\s*(?:(?:完|完结|全|终)\\s*)?$",
            "(?:全|共)?\\s*\\d+\\s*[集回章话部]\\s*(?:全|完)?$",
            "\\d+\\s*部全$",
            "(?:有声剧|广播剧|有声书|有声小说)\\s*\\d+\\s*[篇集回章话]$",
            "\\d+\\s*[篇集回章话]$",
            "[一-龥A-Za-z0-9]{1,4}版$"
        ]
        var rounds = 0
        while rounds < 12 {
            rounds += 1
            let before = text
            for pattern in tailPatterns {
                text = replace(pattern, "", text)
            }
            if text == before { break }
        }

        text = collapseSpaces(text)
        let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-_|｜丨·•,，、:：~—–"))
        text = text.trimmingCharacters(in: trimSet)
        text = collapseSpaces(text)
        if text.count > 40 {
            text = String(text.prefix(40)).trimmingCharacters(in: trimSet)
        }
        if text.isEmpty {
            text = stripExtension(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (text, aliases)
    }

    /// 剥离书名号/括号标签、署名分段、集数范围与音质格式尾缀，得到干净书名。
    static func cleanBookTitle(_ raw: String) -> String {
        splitBookName(raw).core
    }

}
