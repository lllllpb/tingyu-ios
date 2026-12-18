import Foundation

/// 夸克接口返回的纯解析逻辑（无网络依赖，可单测）。
enum QuarkParsing {

    static func statusCode(_ data: Data) -> Int? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let status = obj["status"] { return TingShuHTTP.toInt(status) }
        if let code = obj["code"] { return TingShuHTTP.toInt(code) }
        return nil
    }

    static func message(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let msg = obj["message"] as? String, !msg.isEmpty { return msg }
        if let code = fieldInt(data, key: "code"), code != 0 { return "code=\(code)" }
        if let status = fieldInt(data, key: "status"), status != 200 && status != 0 { return "status=\(status)" }
        return nil
    }

    /// 读取指定顶层字段（缺失 / null / 非数字 → nil，避免 `toInt` 的 0 值掩盖缺失）。
    static func fieldInt(_ data: Data, key: String) -> Int? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = obj[key], !(raw is NSNull) else { return nil }
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String { return Int(s) }
        return nil
    }

    /// 业务成功判定（M1.1）：`status`（若存在需为 200/0）与 `code`（若存在需为 0）必须同时通过。
    /// 修复 `{"status":200,"code":31004}` 被漏判成功的缺陷。
    static func isBusinessSuccess(_ data: Data) -> Bool {
        if let status = fieldInt(data, key: "status"), status != 200 && status != 0 { return false }
        if let code = fieldInt(data, key: "code"), code != 0 { return false }
        return true
    }

    /// `/file/sort` → 条目列表 + 总数。
    static func parseList(_ data: Data) -> (items: [MediaItem], total: Int)? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataDict = obj["data"] as? [String: Any],
              let list = dataDict["list"] as? [[String: Any]] else {
            return nil
        }
        var items: [MediaItem] = []
        for raw in list {
            let name = firstNonEmpty(TingShuHTTP.toString(raw["file_name"]), TingShuHTTP.toString(raw["name"]))
            guard !name.isEmpty else { continue }
            let fid = TingShuHTTP.toString(raw["fid"])
            let fileType = TingShuHTTP.toInt(raw["file_type"])
            let isDir = fileType == 0 || TingShuHTTP.toBool(raw["dir"])
            let size = TingShuHTTP.toInt64(raw["size"])
            let mtime = TingShuHTTP.toInt64(raw["updated_at"])
            // 扩展名优先取文件名后缀；`format_type` 常见为 MIME（audio/mpeg），不能当后缀用
            var ext = extensionOf(name)
            if ext.isEmpty {
                let rawExt = TingShuHTTP.toString(raw["format_type"]).lowercased()
                if !rawExt.isEmpty && !rawExt.contains("/") { ext = rawExt }
            }
            items.append(MediaItem(id: fid, name: name, dir: isDir, path: "", size: size, mtime: mtime, ext: ext))
        }
        let metadata = dataDict["metadata"] as? [String: Any]
        let total = TingShuHTTP.toInt(metadata?["_total"])
        return (items, total)
    }

    /// `/file/download` → download_url。
    static func parseDownloadURL(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataList = obj["data"] as? [[String: Any]] else { return nil }
        for raw in dataList {
            let url = TingShuHTTP.toString(raw["download_url"])
            if !url.isEmpty { return url }
        }
        return nil
    }

    /// 合并 `Set-Cookie` 头到现有 Cookie（同键覆盖；空值视为删除；新键按出现顺序追加）。
    static func mergeSetCookie(baseCookie: String, setCookieHeaders: [String]) -> String {
        var order: [String] = []
        var values: [String: String] = [:]
        func apply(name: String, value: String) {
            guard !name.isEmpty else { return }
            if value.isEmpty {
                values.removeValue(forKey: name)
                order.removeAll { $0 == name }
                return
            }
            if values[name] == nil { order.append(name) }
            values[name] = value
        }
        for segment in baseCookie.split(separator: ";") {
            let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let name = trimmed[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
            let value = trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            if values[String(name)] == nil { order.append(String(name)) }
            values[String(name)] = value
        }
        for header in setCookieHeaders {
            for line in splitSetCookieHeader(header) {
                let first = line.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
                let trimmed = first.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let eq = trimmed.firstIndex(of: "=") else { continue }
                let name = trimmed[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
                let value = trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
                apply(name: String(name), value: value)
            }
        }
        return order.compactMap { name in values[name].map { "\(name)=\($0)" } }.joined(separator: "; ")
    }

    /// 兼容 Foundation 将多条 Set-Cookie 合并在同一字段里（逗号分隔）；不误切 Expires 里的日期逗号。
    private static func splitSetCookieHeader(_ header: String) -> [String] {
        var out: [String] = []
        for rawLine in header.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = String(rawLine)
            var start = line.startIndex
            var cursor = line.startIndex
            while cursor < line.endIndex {
                if line[cursor] == "," {
                    let afterComma = line.index(after: cursor)
                    let rest = line[afterComma...].drop(while: { $0 == " " || $0 == "\t" })
                    let nameChars = rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == "." }
                    let afterName = rest.dropFirst(nameChars.count)
                    if !nameChars.isEmpty, afterName.first == "=" {
                        out.append(String(line[start..<cursor]))
                        start = afterComma
                    }
                }
                cursor = line.index(after: cursor)
            }
            out.append(String(line[start...]))
        }
        return out.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static func extensionOf(_ name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "" }
        let suffix = String(name[name.index(after: dot)...]).lowercased()
        return suffix.count <= 5 ? suffix : ""
    }

    private static func firstNonEmpty(_ values: String...) -> String {
        for v in values where !v.isEmpty { return v }
        return ""
    }
}
