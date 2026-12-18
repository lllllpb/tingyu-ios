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
