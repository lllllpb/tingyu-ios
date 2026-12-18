import Foundation

/// 集区间：`start...end`，`end == nil` 表示到结局/尾声（如 `801-结局`）。
struct EpisodeSpan: Equatable, Sendable {
    var start: Int
    var end: Int?
}

/// 目录名结构化解析结果（统计口径：书名核心 / 卷季序数 / 集区间 / 完结标 / 署名 / 噪声标签）。
/// 解析只按字段与语法类别处理，不为单个书目录命名写特例。
struct DirectoryNameInfo: Equatable, Sendable {
    var raw: String = ""
    var bookCore: String = ""
    var volumeOrdinal: String?
    var volumeIndex: Int?
    var episodeRange: EpisodeSpan?
    var finished: Bool = false
    var credits: [String] = []
    var credit: String { credits.joined(separator: " / ") }
    var noise: [String] = []
    var aliases: [String] = []
    var sectionTitle: String?
    var isContainer: Bool = false
    var isEpisodePart: Bool = false
    var isCollectionPart: Bool = false
    var isClean: Bool = true

    /// 旧 `isVolumeDirectoryName` 语义：卷/季序数、集区间或系列合集。
    var isVolumeLike: Bool { volumeOrdinal != nil || episodeRange != nil || isCollectionPart }
    /// 结构归并口径：卷/季/集区间/分集/容器/合集都算可归并的部件。
    var isVolumePartForMerge: Bool { isVolumeLike || isEpisodePart || isContainer }
}

/// 目录名解析器（纯逻辑，Linux 可测）。把噪声剥离、序数/区间/完结/署名抽出来，
/// 结构归并只看解析字段，不再维护逐例白名单。
enum DirectoryNameParser {

    static let containerNames: Set<String> = [
        "mp3", "m4a", "m4b", "flac", "wav", "aac", "ogg", "音频", "audio", "audios", "music", "录音"
    ]

    private static let finishWords = "(?:完结|完本|全本|完整版|完整|全集|完结版|完|全|终|end|finish(?:ed)?|full|complete|over|final|校对版全本)"
    private static let finishExactPattern = "^" + finishWords + "$"

    private static let noiseWordsHan: [String] = [
        "多人有声剧", "有声小说", "有声读物", "有声书", "有声剧", "多人剧", "广播剧", "广播",
        "听书", "评书", "转存即听", "持续更新", "更新中", "更新至", "连载中", "连载",
        "已完结", "完结", "完本", "全本", "完整版", "精校版", "精校", "精修版", "精修",
        "无删减", "免费", "畅听", "高清", "珍藏版", "收藏版", "典藏版", "珍藏", "典藏",
        "精装", "在线听", "精品", "热播", "畅销", "独家", "首发", "系列合集", "系列",
        "合集", "特别篇", "特辑", "番外篇", "番外", "花絮", "小剧场", "幕后花絮",
        "彩蛋", "全集", "套装", "全册", "全收藏版", "领衔", "出品", "监制", "策划",
        "格式", "无损", "高音质", "高品质", "小说"
    ]

    private static let noiseWordsPattern: String = {
        noiseWordsHan.sorted { $0.count > $1.count }.map { escaped($0) }.joined(separator: "|")
    }()

    private static let bracketNoiseKeywordPattern = "(?:" + noiseWordsPattern + "|巨作|付费|版|音频|在线)"

    private static func escaped(_ s: String) -> String {
        NSRegularExpression.escapedPattern(for: s)
    }

    private static func regex(_ pattern: String, caseInsensitive: Bool = true) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
    }

    private static func firstGroups(_ pattern: String, _ text: String, caseInsensitive: Bool = true, full: Bool = true) -> [String]? {
        guard let re = regex(pattern, caseInsensitive: caseInsensitive) else { return nil }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let m = re.firstMatch(in: text, range: range) else { return nil }
        if full && m.range != range { return nil }
        var out: [String] = []
        for i in 0..<m.numberOfRanges {
            let r = m.range(at: i)
            out.append(r.location == NSNotFound ? "" : ns.substring(with: r))
        }
        return out
    }

    private static func hasMatch(_ pattern: String, _ text: String, caseInsensitive: Bool = true) -> Bool {
        guard let re = regex(pattern, caseInsensitive: caseInsensitive) else { return false }
        let ns = text as NSString
        return re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) != nil
    }

    private static func replaceAll(_ pattern: String, with template: String, in text: String, caseInsensitive: Bool = true) -> String {
        guard let re = regex(pattern, caseInsensitive: caseInsensitive) else { return text }
        let ns = text as NSString
        return re.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: template)
    }

    private static func splitByRegex(_ pattern: String, _ text: String, caseInsensitive: Bool = true) -> [String] {
        guard let re = regex(pattern, caseInsensitive: caseInsensitive) else { return [text] }
        let ns = text as NSString
        let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var out: [String] = []
        var cursor = 0
        for m in matches {
            out.append(ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)))
            cursor = m.range.location + m.range.length
        }
        out.append(ns.substring(from: cursor))
        return out
    }

    private static func splitSegments(_ text: String) -> [(text: String, separator: String)] {
        guard let re = regex("[丨|｜]|\\s*_\\s*|@|&|＆|\\+") else { return [(text, "")] }
        let ns = text as NSString
        let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var out: [(text: String, separator: String)] = []
        var cursor = 0
        var sep = ""
        for m in matches {
            out.append((ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)), sep))
            sep = ns.substring(with: m.range)
            cursor = m.range.location + m.range.length
        }
        out.append((ns.substring(from: cursor), sep))
        return out
    }

    private static func trimEdge(_ raw: String) -> String {
        let set = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-—–_:：·.、｜丨|，,。；;"))
        return raw.trimmingCharacters(in: set)
    }

    private static func collapse(_ raw: String) -> String {
        replaceAll("\\s+", with: " ", in: raw).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func numericValue(_ raw: String) -> Int? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let n = Int(t) { return n }
        let map: [Character: Int] = ["零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        if t.count == 1, let c = t.first {
            if let v = map[c] { return v }
            if c == "十" { return 10 }
        }
        if let idx = t.firstIndex(of: "十") {
            let left = String(t[..<idx])
            let right = String(t[t.index(after: idx)...])
            let tens: Int
            if left.isEmpty { tens = 1 } else if let c = left.first, let v = map[c] { tens = v } else { return nil }
            let ones: Int
            if right.isEmpty { ones = 0 } else if let c = right.first, let v = map[c] { ones = v } else { return nil }
            return tens * 10 + ones
        }
        if t.count == 1, let c = t.first, let v = map[c] { return v }
        return nil
    }

    // MARK: - 入口

    static func parse(_ raw: String) -> DirectoryNameInfo {
        var info = DirectoryNameInfo(raw: raw.trimmingCharacters(in: .whitespacesAndNewlines))
        let source = info.raw
        guard !source.isEmpty else {
            info.isClean = false
            return info
        }

        // 整名即容器 / 分集目录
        let compact = source.lowercased().replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
        if containerNames.contains(compact) {
            info.isContainer = true
            info.noise.append(source)
            finalize(&info)
            return info
        }
        if hasMatch("^[0-9]{1,4}$", source, caseInsensitive: false) {
            info.isEpisodePart = true
            info.noise.append(source)
            finalize(&info)
            return info
        }
        if let g = firstGroups("^第([0-9一二三四五六七八九十百零]{1,6})(集|回|章|话|节|段|部分)$", source, caseInsensitive: false) {
            info.isEpisodePart = true
            if ["集", "回", "章"].contains(g[2]) {
                info.volumeOrdinal = source
                info.volumeIndex = numericValue(g[1])
            }
            finalize(&info)
            return info
        }
        if hasMatch("^(?:ep|episode)[._\\-\\s]?[0-9]{1,4}$", source) {
            info.isEpisodePart = true
            let digits = source.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
            info.volumeIndex = Int(digits)
            finalize(&info)
            return info
        }

        var text = source

        // 1) 《》书名号：开头（或仅前缀序号）保留为正文；中间视为别名
        if let re = regex("《([^》]{1,60})》", caseInsensitive: false) {
            let nsText = text as NSString
            let matches = re.matches(in: text, range: NSRange(location: 0, length: nsText.length))
            let mutable = NSMutableString(string: text)
            for m in matches.reversed() {
                guard m.numberOfRanges > 1 else { continue }
                let inner = nsText.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                let prefix = nsText.substring(to: m.range.location)
                let atStart = prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || prefix.range(of: "^\\s*[0-9]{1,3}[.、]?\\s*$", options: .regularExpression) != nil
                if atStart {
                    mutable.replaceCharacters(in: m.range, with: inner)
                } else {
                    if inner.count >= 2 { info.aliases.append(inner) }
                    mutable.replaceCharacters(in: m.range, with: " ")
                }
            }
            text = mutable as String
        }

        // 2) 方括号/圆括号：解析为卷/区间/完结/署名/别名/噪声后剥离
        for _ in 0..<4 {
            let next = extractBrackets(text, &info)
            if next == text { break }
            text = next
        }

        // 3) 行内 “作者：xxx / 主播：xxx / 著：xxx / 播：xxx” 署名
        if let re = regex("(?:作者|原著|演播|播讲|播音|主播|朗读|配音|旁白|著|播)\\s*[：:]\\s*([^\\s，,；;｜|/]+)", caseInsensitive: false) {
            let nsText = text as NSString
            let matches = re.matches(in: text, range: NSRange(location: 0, length: nsText.length))
            for m in matches {
                info.credits.append(nsText.substring(with: m.range))
            }
            text = re.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: nsText.length), withTemplate: " ")
        }

        // 4) 分段：丨｜ / 下划线 / @ / & / +（管道与加号后多为署名、别名、噪声）
        let segments = splitSegments(text)
        var coreFound = false

        for (segRaw, sepBefore) in segments {
            var s = trimEdge(segRaw)
            if s.isEmpty { continue }

            // 特辑类卷名 + 卷内标题（如 `暑假特辑。魔法斗科学`）
            if !coreFound,
               let g = firstGroups("^([一-龥A-Za-z0-9]{0,10}(?:花絮小剧场|特别篇|番外篇|特辑|花絮|小剧场|番外|彩蛋))[。.、：:\\-—\\s]*(.*)$", s, caseInsensitive: false) {
                if info.volumeOrdinal == nil { info.volumeOrdinal = g[1] }
                let rest = g[2].trimmingCharacters(in: .whitespacesAndNewlines)
                if !rest.isEmpty {
                    let cleaned = cleanSegmentText(rest, &info)
                    if !cleaned.isEmpty && info.sectionTitle == nil { info.sectionTitle = cleaned }
                }
                continue
            }

            // 段内尾部署名（`天下霸唱著，` / `曹东播讲` / `何马著`）
            if let re = regex("([^\\s丨|｜，,。:：]{2,5})(?:原著|著|播讲|演播|主讲|朗读|播音|配音)", caseInsensitive: false) {
                let nsS = s as NSString
                let matches = re.matches(in: s, range: NSRange(location: 0, length: nsS.length))
                if !matches.isEmpty {
                    let mutable = NSMutableString(string: s)
                    for m in matches.reversed() {
                        let tailNs = nsS.substring(from: m.range.location + m.range.length)
                        let tail = tailNs.trimmingCharacters(in: .whitespacesAndNewlines)
                        let firstChar = tail.first.map { String($0) } ?? ""
                        if tail.isEmpty || ["，", ",", "。", "；", ";"].contains(firstChar) {
                            info.credits.append(nsS.substring(with: m.range))
                            mutable.replaceCharacters(in: m.range, with: " ")
                        }
                    }
                    s = (mutable as String).trimmingCharacters(in: .whitespacesAndNewlines)
                    if s.isEmpty { continue }
                }
            }

            // 纯数字段
            if hasMatch("^[0-9]{1,4}$", s, caseInsensitive: false) {
                info.isEpisodePart = true
                info.noise.append(s)
                continue
            }

            // 整段季区间（第1-7季）
            if let g = firstGroups("^第([0-9一二三四五六七八九十百零]{1,3})\\s*[-~～—–至]\\s*([0-9一二三四五六七八九十百零]{1,3})季$", s, caseInsensitive: false) {
                if info.volumeOrdinal == nil {
                    info.volumeOrdinal = s
                    info.volumeIndex = numericValue(g[1])
                }
                continue
            }

            // 整段集区间（含 第1-400回 / 1-400集 / 1201~1509end / 801-结局）
            if let range = parseRangeWhole(s) {
                if info.episodeRange == nil { info.episodeRange = range.span }
                if range.finished { info.finished = true }
                info.noise.append(s)
                continue
            }

            // 第N卷/部/册/季/篇/辑/集/回/章/话 [rest]
            if let g = firstGroups("^第([0-9一二三四五六七八九十百零]{1,4})([卷部册季篇辑集回章话])(?:[\\s\\-—–_:：·.]*(.*))?$", s, caseInsensitive: false) {
                let ordinal = "第\(g[1])\(g[2])"
                if info.volumeOrdinal == nil {
                    info.volumeOrdinal = ordinal
                    info.volumeIndex = numericValue(g[1])
                }
                if ["集", "回", "章"].contains(g[2]) { info.isEpisodePart = true }
                let rest = g[3].trimmingCharacters(in: .whitespacesAndNewlines)
                if !rest.isEmpty {
                    if let range = parseRangeWhole(rest) {
                        if info.episodeRange == nil { info.episodeRange = range.span }
                        if range.finished { info.finished = true }
                    } else {
                        let cleaned = cleanSegmentText(rest, &info)
                        if !cleaned.isEmpty && info.sectionTitle == nil { info.sectionTitle = cleaned }
                    }
                }
                continue
            }

            // 前导数字序数：01.夺宫初政 / 17.朱由检篇 / 07第七部 / 01夺宫初政
            if !coreFound, let g = firstGroups("^([0-9]{1,3})\\s*[.、]\\s*(.+)$", s, caseInsensitive: false) {
                if info.volumeOrdinal == nil {
                    info.volumeOrdinal = g[1]
                    info.volumeIndex = Int(g[1])
                }
                if let unit = firstGroups("^(第?[0-9一二三四五六七八九十百零]{1,3}[卷部册季篇辑])$", g[2], caseInsensitive: false) {
                    info.volumeOrdinal = g[1] + unit[1]
                    continue
                }
                let cleaned = cleanSegmentText(g[2], &info)
                if !cleaned.isEmpty && info.sectionTitle == nil { info.sectionTitle = cleaned }
                continue
            }
            if !coreFound, let g = firstGroups("^([0-9]{1,3})(第[0-9一二三四五六七八九十百零]{1,3}[卷部册季篇辑])$", s, caseInsensitive: false) {
                if info.volumeOrdinal == nil {
                    info.volumeOrdinal = s
                    info.volumeIndex = Int(g[1])
                }
                continue
            }
            if !coreFound, let g = firstGroups("^([0-9]{1,3})([一-龥].*)$", s, caseInsensitive: false) {
                if info.volumeOrdinal == nil {
                    info.volumeOrdinal = g[1]
                    info.volumeIndex = Int(g[1])
                }
                let cleaned = cleanSegmentText(g[2], &info)
                if !cleaned.isEmpty && info.sectionTitle == nil { info.sectionTitle = cleaned }
                continue
            }

            // `X数字之Y`（盗墓笔记4之蛇沼鬼城）
            if !coreFound, info.volumeOrdinal == nil,
               let g = firstGroups("^([一-龥A-Za-z·]{2,20}?)([0-9]{1,3})之([一-龥A-Za-z0-9·]+)$", s, caseInsensitive: false) {
                info.bookCore = g[1]
                coreFound = true
                info.volumeOrdinal = g[2]
                info.volumeIndex = Int(g[2])
                info.sectionTitle = g[3]
                continue
            }

            // 圈号卷序（①鬼吹灯之精绝古城）
            if let g = firstGroups("^([①-⑳㈠-㈩⑴-⒇⒈-⒛])\\s*(.*)$", s, caseInsensitive: false) {
                let symbols = "①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳"
                if info.volumeOrdinal == nil {
                    info.volumeOrdinal = g[1]
                    if let idx = symbols.firstIndex(of: Character(g[1])) {
                        info.volumeIndex = symbols.distance(from: symbols.startIndex, to: idx) + 1
                    }
                }
                let cleaned = cleanSegmentText(g[2], &info)
                if !cleaned.isEmpty && info.sectionTitle == nil { info.sectionTitle = cleaned }
                continue
            }

            // 英文卷序：CD1 / Disc 1 / Part 1 / Vol.1 / Volume 2 / Season 1 / S01
            if hasMatch("^(?:cd|disc|disk|part|vol|volume|chapter|ch|season)[._\\-\\s]?[0-9]{1,3}(?:集|回|卷)?$", s) || hasMatch("^s[0-9]{2,3}$", s) {
                if info.volumeOrdinal == nil {
                    info.volumeOrdinal = s
                    let digits = s.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
                    info.volumeIndex = Int(digits)
                }
                continue
            }

            // 独立卷/季/篇/部字面量与卷N
            let literalVolumes: Set<String> = [
                "上", "中", "下", "前", "后", "续", "终", "番外", "番外篇", "花絮", "花絮小剧场", "小剧场",
                "彩蛋", "全集", "上卷", "中卷", "下卷", "上册", "中册", "下册", "上中下", "上中下册",
                "特别篇", "特辑", "幕后花絮"
            ]
            if literalVolumes.contains(s) {
                if info.volumeOrdinal == nil { info.volumeOrdinal = s }
                continue
            }
            if hasMatch("^(?:第?[0-9一二三四五六七八九十百零]{1,4}[卷部册季篇辑]|[卷部册季篇辑][0-9一二三四五六七八九十百零]{1,4})$", s, caseInsensitive: false) {
                if info.volumeOrdinal == nil {
                    info.volumeOrdinal = s
                    let digits = s.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
                    if !digits.isEmpty { info.volumeIndex = Int(digits) }
                }
                continue
            }

            // 上部-1227集 / 上卷-xxx
            if let g = firstGroups("^(上|中|下|前|后|续|终)(部|卷|册|篇|集)?[-—–_:：·.\\s]+(.+)$", s, caseInsensitive: false) {
                if info.volumeOrdinal == nil {
                    info.volumeOrdinal = g[1] + g[2]
                }
                let rest = g[3]
                if let range = parseRangeWhole(rest) {
                    if info.episodeRange == nil { info.episodeRange = range.span }
                    if range.finished { info.finished = true }
                } else {
                    let cleaned = cleanSegmentText(rest, &info)
                    if !cleaned.isEmpty && info.sectionTitle == nil { info.sectionTitle = cleaned }
                }
                continue
            }

            // 段内尾部集区间（`我的26岁女房客 1-400` / `书 801-1200`）
            if let suffix = parseRangeSuffix(s) {
                let prefix = trimEdge(suffix.prefix)
                if info.episodeRange == nil { info.episodeRange = suffix.span }
                if suffix.finished { info.finished = true }
                info.noise.append(suffix.text)
                if !prefix.isEmpty {
                    if !coreFound {
                        let cleaned = cleanSegmentText(prefix, &info)
                        if !cleaned.isEmpty { info.bookCore = cleaned; coreFound = true }
                    } else {
                        info.aliases.append(prefix)
                    }
                }
                continue
            }

            // 段内纯署名 / 体裁 / 工作室
            if let g = firstGroups("^(?:播音|演播|播讲|主播|朗读|配音|作者|原著)[-—：:\\s]*(.{2,10})$", s, caseInsensitive: false) {
                info.credits.append(g[0])
                continue
            }
            if let g = firstGroups("^([一-龥·]{2,5})(?:领衔|演播|播讲|主讲|朗读|播音|配音|原著|著)$", s, caseInsensitive: false) {
                info.credits.append(g[0])
                continue
            }
            if s.range(of: "出品|工作室|演播|播讲|播音|主播|作者|原著|朗读|配音|制作|监制|策划|声创", options: .regularExpression) != nil,
               s.range(of: "有声|广播|剧|书|小说", options: .regularExpression) == nil {
                info.credits.append(s)
                continue
            }

            // 通用段：去连字符、去噪声、判核心/别名/署名
            s = replaceAll("(?<=[一-龥])[-—–](?=[一-龥])", with: "", in: s, caseInsensitive: false)
            let stripped = stripNoiseTokens(s)
            if stripped.finished { info.finished = true }
            if !stripped.removed.isEmpty { info.noise.append(contentsOf: stripped.removed) }
            let residual = trimEdge(collapse(stripped.residual))
            if residual.isEmpty { continue }
            if !coreFound {
                if residual.count <= 1 {
                    info.noise.append(residual)
                    continue
                }
                info.bookCore = residual
                coreFound = true
            } else {
                if residual.range(of: "出品|工作室|演播|播讲|播音|主播|作者|原著|朗读|配音|制作|监制|策划|声创", options: .regularExpression) != nil {
                    info.credits.append(residual)
                } else if residual.range(of: "^(?:玄幻|悬疑|历史|奇幻|修仙|都市|言情|科幻|武侠|克苏鲁|多人剧|有声|广播剧|剧|小说|评书|西方奇幻)", options: .regularExpression) != nil {
                    info.noise.append(residual)
                } else if !sepBefore.contains("+"),
                          residual.range(of: "^[一-龥·]{2,6}$", options: .regularExpression) != nil {
                    info.credits.append(residual)
                } else {
                    info.aliases.append(residual)
                }
            }
        }

        // 5) 系列合集：`《鬼吹灯1》系列合集` → 核心 鬼吹灯 + 序数 1（作为可归并卷部件）
        if source.contains("系列合集") {
            info.isCollectionPart = true
            let coreTrim = trimEdge(info.bookCore)
            if let g = firstGroups("^([一-龥A-Za-z·].*?)([0-9]{1,2})$", coreTrim, caseInsensitive: false) {
                info.bookCore = trimEdge(g[1])
                if info.volumeOrdinal == nil {
                    info.volumeOrdinal = g[2]
                    info.volumeIndex = Int(g[2])
                }
            } else if info.volumeOrdinal == nil {
                info.volumeOrdinal = "合集"
            }
        }

        // 6) 核心清洗
        var core = trimEdge(collapse(info.bookCore))
        if !core.isEmpty {
            let again = stripNoiseTokens(core)
            if again.finished { info.finished = true }
            if !again.removed.isEmpty { info.noise.append(contentsOf: again.removed) }
            core = trimEdge(collapse(again.residual))
            if core.count > 40 { core = String(core.prefix(40)) }
        }
        info.bookCore = core

        finalize(&info)
        return info
    }

    // MARK: - 括号 / 文本清洗

    private static func extractBrackets(_ text: String, _ info: inout DirectoryNameInfo) -> String {
        guard let re = regex("[【\\[（(]([^】\\]）)]{0,80})[】\\]）)]", caseInsensitive: false) else { return text }
        let ns = text as NSString
        let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        for m in matches.reversed() {
            let inner = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            classifyBracket(inner, &info)
            mutable.replaceCharacters(in: m.range, with: " ")
        }
        return mutable as String
    }

    private static func classifyBracket(_ inner: String, _ info: inout DirectoryNameInfo) {
        let t = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return }
        if firstGroups(finishExactPattern, t) != nil {
            info.finished = true
            info.noise.append(t)
            return
        }
        if firstGroups("^(?:第?[0-9一二三四五六七八九十百零]{1,4}[卷部册季篇辑]|[上中下前后续终](?:部|卷|册|篇|集)?|[①-⑳㈠-㈩⑴-⒇⒈-⒛])$", t, caseInsensitive: false) != nil {
            if info.volumeOrdinal == nil {
                info.volumeOrdinal = t
                info.volumeIndex = firstNumber(in: t)
            }
            info.noise.append(t)
            return
        }
        if let g = firstGroups("^第?\\s*([0-9一二三四五六七八九十百零]{1,5})\\s*[-~～—–－至]\\s*([0-9一二三四五六七八九十百零]{1,5}|结局|尾声|终章|大结局)\\s*([集回章话卷部册篇季]?)\\s*(.*)$", t, caseInsensitive: false) {
            if let start = numericValue(g[1]) {
                let end = numericValue(g[2])
                if g[3] == "季" {
                    if info.volumeOrdinal == nil {
                        info.volumeOrdinal = t
                        info.volumeIndex = start
                    }
                } else if info.episodeRange == nil {
                    info.episodeRange = EpisodeSpan(start: start, end: end)
                }
            }
            if hasMatch(finishWords, g[4]) { info.finished = true }
            info.noise.append(t)
            return
        }
        if t.range(of: "作者|原著|著|演播|播讲|播音|主播|朗读|配音|旁白|出品|制作|监制|策划|领衔|工作室", options: .regularExpression) != nil {
            info.credits.append(t)
            return
        }
        if hasMatch("^[一-龥·]{2,6}$", t, caseInsensitive: false),
           !hasMatch(bracketNoiseKeywordPattern, t) {
            info.aliases.append(t)
            return
        }
        info.noise.append(t)
    }

    private static func cleanSegmentText(_ raw: String, _ info: inout DirectoryNameInfo) -> String {
        let trimmed = trimEdge(raw)
        if trimmed.isEmpty { return "" }
        if let range = parseRangeWhole(trimmed) {
            if info.episodeRange == nil { info.episodeRange = range.span }
            if range.finished { info.finished = true }
            info.noise.append(trimmed)
            return ""
        }
        let stripped = stripNoiseTokens(trimmed)
        if stripped.finished { info.finished = true }
        if !stripped.removed.isEmpty { info.noise.append(contentsOf: stripped.removed) }
        let residual = trimEdge(collapse(stripped.residual))
        if residual.range(of: "出品|工作室|演播|播讲|播音|主播|作者|原著|朗读|配音|制作|监制|策划|声创", options: .regularExpression) != nil {
            info.credits.append(residual)
            return ""
        }
        if !residual.isEmpty {
            if info.sectionTitle == nil { return residual }
            info.aliases.append(residual)
        }
        return ""
    }

    private static func firstNumber(in s: String) -> Int? {
        if let re = regex("[0-9]+|[一二三四五六七八九十]+", caseInsensitive: false) {
            let ns = s as NSString
            if let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) {
                return numericValue(ns.substring(with: m.range))
            }
        }
        return nil
    }

    // MARK: - 区间 / 噪声

    private static let rangeCore = "第?\\s*([0-9]{1,5})\\s*[-~～—–－至]\\s*(?:([0-9]{1,5})|结局|尾声|终章|大结局)\\s*([集回章话卷部册篇]?)\\s*([（(\\[【]?\\s*(?:" + finishWords + ")\\s*[)）\\]】]?)?"

    private static func parseRangeWhole(_ s: String) -> (span: EpisodeSpan, finished: Bool)? {
        guard let re = regex("^" + rangeCore + "\\s*$") else { return nil }
        let ns = s as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let m = re.firstMatch(in: s, range: range), m.range == range else { return nil }
        guard let start = Int(ns.substring(with: m.range(at: 1))) else { return nil }
        let endStr = m.range(at: 2).location == NSNotFound ? "" : ns.substring(with: m.range(at: 2))
        let end = endStr.isEmpty ? nil : Int(endStr)
        let tailRange = m.range(at: 4)
        let tail = tailRange.location == NSNotFound ? "" : ns.substring(with: tailRange)
        return (EpisodeSpan(start: start, end: end), !tail.isEmpty)
    }

    private static func parseRangeSuffix(_ s: String) -> (prefix: String, span: EpisodeSpan, finished: Bool, text: String)? {
        guard let re = regex("(" + rangeCore + ")\\s*$") else { return nil }
        let ns = s as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let m = re.firstMatch(in: s, range: range) else { return nil }
        guard m.range.location + m.range.length == ns.length else { return nil }
        guard m.range.location > 0 else { return nil }
        guard let start = Int(ns.substring(with: m.range(at: 2))) else { return nil }
        let endStr = m.range(at: 3).location == NSNotFound ? "" : ns.substring(with: m.range(at: 3))
        let end = endStr.isEmpty ? nil : Int(endStr)
        let prefix = ns.substring(to: m.range.location)
        let tailRange = m.range(at: 5)
        let tail = tailRange.location == NSNotFound ? "" : ns.substring(with: tailRange)
        let matched = ns.substring(with: m.range(at: 1))
        return (prefix, EpisodeSpan(start: start, end: end), !tail.isEmpty, matched)
    }

    private static func stripNoiseTokens(_ raw: String) -> (residual: String, removed: [String], finished: Bool) {
        var t = raw
        var removed: [String] = []
        var sawFinish = false

        func apply(_ pattern: String, caseInsensitive: Bool = true, finishIfMatch: Bool = false) {
            guard let re = regex(pattern, caseInsensitive: caseInsensitive) else { return }
            let ns = t as NSString
            let full = NSRange(location: 0, length: ns.length)
            let matches = re.matches(in: t, range: full)
            if matches.isEmpty { return }
            for m in matches {
                let token = ns.substring(with: m.range)
                removed.append(token.trimmingCharacters(in: .whitespacesAndNewlines))
                if finishIfMatch || hasMatch(finishWords, token) { sawFinish = true }
            }
            t = re.stringByReplacingMatches(in: t, range: full, withTemplate: " ")
        }

        for _ in 0..<3 {
            let before = t
            apply("(?<![A-Za-z0-9])[0-9]{2,3}\\s*[kK](?:bps)?(?![A-Za-z0-9])")
            apply("(?:全|共)\\s*[0-9]+\\s*[集回章话篇部册]", finishIfMatch: true)
            apply("[0-9]+\\s*[集回章话篇册]\\s*(?:全|完|完结)?", finishIfMatch: true)
            apply("[0-9]+\\s*部全", finishIfMatch: true)
            apply("第[0-9一二三四五六七八九十百零]{1,3}\\s*[-~～—–至]\\s*[0-9一二三四五六七八九十百零]{1,3}季")
            apply("第[0-9一二三四五六七八九十百零]{1,3}季")
            apply("[0-9]{1,3}\\s*[-~～—–]\\s*[0-9]{1,3}\\s*季")
            apply("(?<![A-Za-z0-9])(?:mp3|m4a|m4b|m4r|m4p|flac|wav|aac|ogg|oga|opus|wma|ape|wv|mka|flv|f4a|f4v|mp4|m4v|mov|mkv|webm|avi|asf|rmvb|rm|hq|sq)(?![A-Za-z0-9])")
            apply("(?:" + noiseWordsPattern + ")")
            apply("[一-龥A-Za-z0-9]{1,4}版")
            apply("(?:^|\\s)" + finishWords + "$", finishIfMatch: true)
            if t == before { break }
        }
        t = replaceAll("[\\s　]+", with: " ", in: t)
        return (t, removed.filter { !$0.isEmpty }, sawFinish)
    }

    // MARK: - 收尾

    private static func finalize(_ info: inout DirectoryNameInfo) {
        info.bookCore = trimEdge(collapse(info.bookCore))
        info.credits = uniqueList(info.credits)
        info.noise = uniqueList(info.noise)
        info.aliases = uniqueList(info.aliases)
        info.isClean = computeClean(info)
    }

    private static func uniqueList(_ list: [String]) -> [String] {
        var out: [String] = []
        for item in list {
            let t = trimEdge(collapse(item))
            if !t.isEmpty && !out.contains(t) { out.append(t) }
        }
        return out
    }

    private static func uniqueJoined(_ list: [String]) -> String {
        uniqueList(list).joined(separator: " / ")
    }

    private static func computeClean(_ info: DirectoryNameInfo) -> Bool {
        let core = info.bookCore
        if core.isEmpty {
            return info.isVolumeLike || info.isEpisodePart || info.isContainer || !info.noise.isEmpty || !info.credits.isEmpty || !info.aliases.isEmpty
        }
        if core.count < 1 || core.count > 40 { return false }
        if core.range(of: "[【】\\[\\]（）()《》〈〉丨|｜]", options: .regularExpression) != nil { return false }
        if core.range(of: "(?:^|\\s)[0-9]{1,5}\\s*[-~～—–至]\\s*[0-9]{1,5}\\s*(?:[集回章话]|完|$)", options: .regularExpression) != nil { return false }
        if core.range(of: "[0-9]+\\s*[集回章话]|(?:全|共)\\s*[0-9]+", options: .regularExpression) != nil { return false }
        if hasMatch(finishExactPattern, core) { return false }
        if core.range(of: "作者|原著|演播|播讲|播音|主播|朗读|配音|出品|监制|制作人", options: .regularExpression) != nil { return false }
        if core.range(of: "(?:有声书|有声剧|有声小说|有声读物|多人剧|广播剧|转存即听|持续更新|更新中|连载|精校|精修|完整版|无删减|免费|畅听|高清|珍藏版|收藏版|典藏版|在线听)\\s*$", options: .regularExpression) != nil { return false }
        if core.range(of: "(?<![A-Za-z0-9])[0-9]{2,3}[kK](?![A-Za-z0-9])", options: .regularExpression) != nil { return false }
        if core.contains("系列合集") { return false }
        return true
    }
}
