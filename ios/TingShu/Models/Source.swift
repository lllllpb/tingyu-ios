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
    static func normalizeCookie(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "\r", with: "")
        if let firstLine = text.split(separator: "\n", omittingEmptySubsequences: true).first {
            text = String(firstLine)
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("cookie:") {
            text = String(text.dropFirst("cookie:".count)).trimmingCharacters(in: .whitespaces)
        }
        return text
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
