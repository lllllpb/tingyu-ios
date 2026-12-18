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
    }
}

/// 与 app.js `parseName` / `nameCandidates` 逐条对齐的纯字符串规则。
enum ScrapeNaming {

    private static let tokenPattern = "[（(]?(全集|畅听|完结|精校|精修版|完整版|无删减|有声书|有声剧|多人有声剧|广播剧|免费)[)）]?"
    private static let seasonPattern = "第[一二三四五六七八九十\\d]+季"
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
        var parts = split("[丨|｜]+|_+", raw)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var title = parts.first ?? raw
        title = replace(tokenPattern, "", title)
        title = replace(seasonPattern, "", title)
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
        add(head(stripTag(segs[0])))
        add(head(segs[0]))
        add(head(stripTag(raw)))
        add(segs[0])
        return Array(out.prefix(4))
    }
}
