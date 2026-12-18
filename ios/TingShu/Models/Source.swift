import Foundation

enum SourceKind: String, Codable, CaseIterable {
    case quark
    case webdav
    case local

    var displayName: String {
        switch self {
        case .quark: return "夸克网盘"
        case .webdav: return "WebDAV"
        case .local: return "本地文件夹"
        }
    }
}

/// 来源配置。字段与 `app.js` 的 `ts_sources` 条目一一对应（iOS 额外用 bookmark 保存本地书签）。
struct Source: Codable, Identifiable, Hashable {
    var id: String
    var type: SourceKind
    var name: String
    var cookie: String?
    var base: String?
    var user: String?
    var pass: String?
    var treeUri: String?
    var documentId: String?
    var treeName: String?
    // iOS：security-scoped bookmark 的 base64（Android 没有此字段）
    var bookmark: String?

    init(id: String, type: SourceKind, name: String) {
        self.id = id
        self.type = type
        self.name = name
    }

    static func newId(timestamp: Double = Date().timeIntervalSince1970) -> String {
        "s\(Int(timestamp * 1000))"
    }

    /// 与 `app.js` 的添加来源规范化一致：夸克 Cookie 自动剥 `Cookie:` 前缀与换行。
    /// 从整段文本提取 `k=v`：支持单行 `;` 分隔、逐行、Tab/空白分列（开发者工具表格）、
    /// 无分隔符的 ASCII 折行续接、JSON（字符串数组 / 键值对象 / `cookie`·`cookies` 字段）；
    /// 说明性文本行丢弃，同名键以最后一次为准；全角 `；＝` 归一，去 BOM/零宽字符、
    /// 成对引号与末尾分号。
    static func normalizeCookie(_ raw: String) -> String {
        let pairs = cookiePairs(raw)
        if !pairs.isEmpty {
            return pairs.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
        }
        // 没有任何 `k=v`：保留首行清洗结果（兼容只粘贴裸 token 的旧行为）
        let plain = stripWrappedQuotes(stripCookiePrefix(sanitizeCookieText(raw)))
        let firstLine = plain.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        return stripWrappedQuotes(firstLine)
            .replacingOccurrences(of: ";+$", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 解析出的 Cookie 键名（去重、保序）：仅键名可用于诊断与单测夹具，绝不带值。
    static func cookieKeyNames(_ raw: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for p in cookiePairs(raw) where !seen.contains(p.key) {
            seen.insert(p.key)
            out.append(p.key)
        }
        return out
    }

    /// 测试失败文案后缀：`（解析到 N 个字段: a,b,c…）`（只含键名）。
    static func cookieFieldHint(_ names: [String]) -> String {
        guard !names.isEmpty else { return "（解析到 0 个字段）" }
        let head = names.prefix(5).joined(separator: ",")
        let tail = names.count > 5 ? "…" : ""
        return "（解析到 \(names.count) 个字段: \(head)\(tail)）"
    }

    private static func removeInvisible(_ raw: String) -> String {
        var t = raw
        for bad in ["\u{FEFF}", "\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}"] {
            t = t.replacingOccurrences(of: bad, with: "")
        }
        return t
    }

    private static func sanitizeCookieText(_ raw: String) -> String {
        var t = removeInvisible(raw)
        t = t.replacingOccurrences(of: "；", with: ";")
        t = t.replacingOccurrences(of: "＝", with: "=")
        t = t.replacingOccurrences(of: "\r\n", with: "\n")
        t = t.replacingOccurrences(of: "\r", with: "\n")
        return t
    }

    private static func stripCookiePrefix(_ line: String) -> String {
        var text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("cookie:") {
            text = String(text.dropFirst("cookie:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    private static func stripWrappedQuotes(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.count >= 2 {
            if text.hasPrefix("\""), text.hasSuffix("\"") {
                text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if text.hasPrefix("'"), text.hasSuffix("'") {
                text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                break
            }
        }
        return text
    }

    private static func isCookieName(_ s: String) -> Bool {
        guard !s.isEmpty else { return false }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.%-")
        return s.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func isReservedHeaderName(_ s: String) -> Bool {
        let low = s.lowercased()
        return low == "cookie" || low == "cookies" || low == "set-cookie"
    }

    /// ASCII 可见、无空白的裸 token（折行续接的典型形态）。
    private static func isBareToken(_ s: String) -> Bool {
        guard !s.isEmpty else { return false }
        return s.unicodeScalars.allSatisfy { $0.value >= 0x21 && $0.value <= 0x7E }
    }

    private static func isPaddingTail(_ s: String) -> Bool {
        guard isBareToken(s), s.hasSuffix("=") else { return false }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=")
        return s.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// 文本行 → 键值对（保序，同名键以最后出现者为准，位置留在首次出现处）。
    private static func plainCookieLines(_ text: String) -> [(key: String, value: String)] {
        var pairs: [(key: String, value: String)] = []
        var previousOpen = false // 上一段没有以 `;` 收尾（跨行折行时才允许续接）

        func append(_ key: String, _ value: String) {
            if let idx = pairs.firstIndex(where: { $0.key == key }) {
                pairs[idx].value = value
            } else {
                pairs.append((key, value))
            }
        }
        func appendContinuation(_ piece: String) {
            guard !pairs.isEmpty else { return }
            pairs[pairs.count - 1].value += piece
        }

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmedLine = stripCookiePrefix(String(rawLine))
            if trimmedLine.isEmpty { continue }
            let rawEndsWithSemicolon = trimmedLine.hasSuffix(";")
            let parts = trimmedLine.components(separatedBy: ";")
            for (idx, rawPart) in parts.enumerated() {
                let part = rawPart.trimmingCharacters(in: .whitespacesAndNewlines)
                let isLastPart = idx == parts.count - 1
                let terminated = isLastPart ? rawEndsWithSemicolon : true
                guard !part.isEmpty else {
                    previousOpen = false
                    continue
                }
                defer { previousOpen = !terminated }

                // 1) k=v
                if let eq = part.firstIndex(of: "=") {
                    let key = String(part[..<eq]).trimmingCharacters(in: .whitespaces)
                    let rest = String(part[part.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                    if isCookieName(key), !isReservedHeaderName(key) {
                        // 折行的 base64 尾（如 `abc==`）或空值续行
                        if previousOpen, !pairs.isEmpty, isPaddingTail(part), rest.allSatisfy({ $0 == "=" }) {
                            appendContinuation(part)
                            continue
                        }
                        append(key, stripWrappedQuotes(rest))
                        continue
                    }
                }
                // 2) Tab / 空白分列（开发者工具表格）
                if let pair = splitCookieByWhitespace(part) {
                    if pair.value.lowercased() == "value" { continue }
                    append(pair.key, stripWrappedQuotes(pair.value))
                    continue
                }
                // 3) 无分隔符：上一段未以 `;` 结尾且是 ASCII 裸 token → 折行续接；其余视为说明文字
                if previousOpen, !pairs.isEmpty, isBareToken(part) {
                    appendContinuation(part)
                }
            }
        }
        return pairs
    }

    /// 仅接受 Tab 或 2+ 连续空格分列：单空格分隔的普通英文句子（如 `second line`）按说明文字丢弃。
    private static func splitCookieByWhitespace(_ part: String) -> (key: String, value: String)? {
        let scalars = Array(part.unicodeScalars)
        guard let start = scalars.firstIndex(where: { $0.value == 0x09 || $0.value == 0x20 }) else { return nil }
        var end = start
        while end < scalars.count, scalars[end].value == 0x09 || scalars[end].value == 0x20 { end += 1 }
        let hasTab = scalars[start..<end].contains { $0.value == 0x09 }
        guard hasTab || (end - start) >= 2, end < scalars.count else { return nil }
        var key = String(String.UnicodeScalarView(scalars[..<start]))
        // TSV 表格（开发者工具复制）通常带 Domain/Path 等后续列：只取第二列作为值，丢弃其余列
        var valueEnd = scalars.endIndex
        if hasTab {
            let nextTab: Int? = scalars[end...].firstIndex(where: { $0.value == 0x09 })
            valueEnd = nextTab ?? scalars.endIndex
        }
        let value = String(String.UnicodeScalarView(scalars[end..<valueEnd])).trimmingCharacters(in: .whitespaces)
        if key.hasSuffix(":") { key.removeLast() }
        guard isCookieName(key), !value.isEmpty, !isReservedHeaderName(key) else { return nil }
        return (key, value)
    }

    /// JSON 形态：字符串数组、键值对象、含 `cookie`/`cookies` 字段的对象。非 JSON 返回 nil。
    private static func cookiePairsFromJSON(_ text: String) -> [(key: String, value: String)]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (trimmed.hasPrefix("[") && (trimmed.hasPrefix("[]") || trimmed.hasSuffix("]")))
            || (trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) else { return nil }
        guard let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }

        if let arr = obj as? [Any] {
            let joined = arr.compactMap { item -> String? in
                if let s = item as? String { return s }
                if let d = item as? [String: Any] {
                    return cookiePairsFromDict(d).map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
                }
                return nil
            }.joined(separator: "; ")
            return plainCookieLines(sanitizeCookieText(joined))
        }
        if let dict = obj as? [String: Any] {
            for field in ["cookie", "cookies"] {
                if let v = dict[field] {
                    if let s = v as? String {
                        return plainCookieLines(sanitizeCookieText(s))
                    }
                    if let arr = v as? [Any] {
                        let joined = arr.compactMap { $0 as? String }.joined(separator: "; ")
                        return plainCookieLines(sanitizeCookieText(joined))
                    }
                    if let d = v as? [String: Any] {
                        return cookiePairsFromDict(d)
                    }
                }
            }
            return cookiePairsFromDict(dict)
        }
        return nil
    }

    private static func cookiePairsFromDict(_ dict: [String: Any]) -> [(key: String, value: String)] {
        var pairs: [(key: String, value: String)] = []
        for (k, v) in dict {
            guard isCookieName(k), !isReservedHeaderName(k) else { continue }
            if let s = v as? String { pairs.append((k, s)) }
            else if let n = v as? NSNumber { pairs.append((k, n.stringValue)) }
        }
        return pairs.sorted { $0.key < $1.key }
    }

    private static func cookiePairs(_ raw: String) -> [(key: String, value: String)] {
        let cleaned = sanitizeCookieText(raw)
        let candidate = stripWrappedQuotes(stripCookiePrefix(cleaned))
        guard !candidate.isEmpty else { return [] }
        if let jsonPairs = cookiePairsFromJSON(candidate) {
            return jsonPairs
        }
        return plainCookieLines(candidate)
    }

    /// WebDAV 地址：缺 scheme 自动补 `http://`，去掉尾部斜杠。
    static func normalizeWebDAVBase(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return text }
        let lowered = text.lowercased()
        if !lowered.hasPrefix("http://") && !lowered.hasPrefix("https://") {
            text = "http://" + text
        }
        while text.hasSuffix("/") {
            text.removeLast()
        }
        return text
    }

    /// 去掉敏感字段的副本（导出备份时“不含 Cookie/密码”）。
    func redactingSecrets() -> Source {
        var copy = self
        copy.cookie = nil
        copy.pass = nil
        return copy
    }
}
