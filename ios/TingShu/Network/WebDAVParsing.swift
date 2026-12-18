import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// WebDAV `PROPFIND Depth:1` 的 XML 解析与路径工具（对标 `Api.parseDav` / `encodePath`）。
final class WebDAVXMLParser: NSObject, XMLParserDelegate {

    struct Entry: Equatable {
        var href: String = ""
        var displayName: String = ""
        var size: Int64 = 0
        var collection: Bool = false
        var lastModified: String = ""
    }

    private var entries: [Entry] = []
    private var current: Entry?
    private var buffer = ""

    static func parse(_ data: Data) -> [Entry] {
        let delegate = WebDAVXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        _ = parser.parse()
        return delegate.entries
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = elementName.lowercased()
        buffer = ""
        if local == "response" {
            current = Entry()
        } else if local == "collection", current != nil {
            current?.collection = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let text = String(data: CDATABlock, encoding: .utf8) { buffer += text }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = elementName.lowercased()
        let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        guard var entry = current else { return }
        switch local {
        case "href":
            entry.href = text
            current = entry
        case "displayname":
            entry.displayName = text
            current = entry
        case "getcontentlength":
            entry.size = Int64(text) ?? 0
            current = entry
        case "getlastmodified":
            entry.lastModified = text
            current = entry
        case "response":
            entries.append(entry)
            current = nil
        default:
            break
        }
    }
}

enum WebDAVParsing {

    /// 路径逐段 URL 编码（`+` 当空格，空格 → %20），与 Android `Api.encodePath` 对齐。
    static func encodePath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.isEmpty { return "/" }
        // 与 Android `URLEncoder.encode` 后再 `replace("+", "%20")` 等价：
        // `+` 编成 %2B、空格编成 %20；不能把字面 `+` 当空格改写（`番外+花絮.mp3` 会 404）。
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%+ ")
        let segments = trimmed.split(separator: "/", omittingEmptySubsequences: true).map { seg -> String in
            let raw = String(seg)
            return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
        }
        return "/" + segments.joined(separator: "/")
    }

    /// 把 PROPFIND 的 href 归一化为相对于挂载根的路径（兼容 Alist/OpenList 的 `/dav/` 前缀）。
    static func relativePath(href: String, basePath: String) -> String {
        var text = href
        if let decoded = href.removingPercentEncoding { text = decoded }
        // 去掉 scheme://host
        if let schemeRange = text.range(of: "://") {
            let afterScheme = text[schemeRange.upperBound...]
            if let slash = afterScheme.firstIndex(of: "/") {
                text = String(afterScheme[slash...])
            }
        }
        // 去掉 query / fragment
        if let q = text.firstIndex(of: "?") { text = String(text[..<q]) }
        if let hash = text.firstIndex(of: "#") { text = String(text[..<hash]) }

        if let davRange = text.range(of: "/dav/") {
            text = String(text[davRange.upperBound...])
        } else {
            let bp = basePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !bp.isEmpty {
                let marker = "/" + bp + "/"
                if let r = text.range(of: marker) {
                    text = String(text[r.upperBound...])
                } else if text == "/" + bp {
                    text = ""
                } else {
                    text = text.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                }
            } else {
                text = text.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            }
        }
        return text
    }

    /// 条目 → MediaItem：去掉目录自身、补全 name/ext/dir。
    static func items(from entries: [WebDAVXMLParser.Entry], requestPath: String, basePath: String = "") -> [MediaItem] {
        let selfPath = normalize(requestPath)
        var out: [MediaItem] = []
        for entry in entries {
            let path = normalize(relativePath(href: entry.href, basePath: basePath))
            if path.isEmpty || path == selfPath { continue }
            let isDir = entry.collection || entry.href.hasSuffix("/")
            let name = entry.displayName.isEmpty ? baseName(path) : entry.displayName
            if name.isEmpty { continue }
            let ext = isDir ? "" : QuarkParsing.extensionOf(name)
            out.append(MediaItem(id: path, name: name, dir: isDir, path: path, size: entry.size, mtime: 0, ext: ext))
        }
        return out
    }

    static func normalize(_ path: String) -> String {
        path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    static func baseName(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let slash = trimmed.lastIndex(of: "/") {
            return String(trimmed[trimmed.index(after: slash)...])
        }
        return trimmed
    }
}
