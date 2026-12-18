import Foundation

/// HTTP Range / Content-Range 纯解析（无网络依赖，可单测）。
enum HTTPRangeParser {

    /// `bytes=0-1` / `bytes=100-` / `bytes=100-200` → (start, end)
    static func parseRangeHeader(_ value: String) -> (start: Int64?, end: Int64?) {
        guard let eq = value.firstIndex(of: "=") else { return (nil, nil) }
        let spec = value[value.index(after: eq)...]
            .split(separator: ",").first.map(String.init) ?? ""
        let pieces = spec.split(separator: "-", omittingEmptySubsequences: false).map { String($0).trimmingCharacters(in: .whitespaces) }
        guard pieces.count == 2 else { return (nil, nil) }
        let start = Int64(pieces[0])
        let end = pieces[1].isEmpty ? nil : Int64(pieces[1])
        if pieces[0].isEmpty && pieces[1].isEmpty { return (nil, nil) }
        return (start, end)
    }

    /// 将客户端 Range 头解析结果换算成确定区间（M1.1）：
    /// - 无 `Range` 头 → `.full`（应返回 200，不带 Content-Range）；
    /// - 后缀 `bytes=-500` → `[max(0, total-500), total-1]`（AVPlayer 读 m4a/m4b 尾部 moov 常用）；
    /// - 开区间 `bytes=100-` → `[100, total-1]`；闭区间越界裁剪；越界/倒置 → `.unsatisfiable`（416）。
    enum RangeResolution: Equatable {
        case full
        case partial(start: Int64, end: Int64)
        case unsatisfiable
    }

    static func resolveRange(start: Int64?, end: Int64?, hasRange: Bool, total: Int64) -> RangeResolution {
        guard total > 0 else { return .unsatisfiable }
        guard hasRange else { return .full }
        if start == nil && end == nil { return .full } // 语法无效的 Range 按规范忽略 → 200
        if start == nil, let suffixLength = end {
            guard suffixLength > 0 else { return .unsatisfiable }
            let from = max(0, total - suffixLength)
            guard from < total else { return .unsatisfiable }
            return .partial(start: from, end: total - 1)
        }
        guard let s = start, s >= 0 else { return .unsatisfiable }
        guard s < total else { return .unsatisfiable }
        let rawEnd = end ?? (total - 1)
        let e = min(rawEnd, total - 1)
        guard e >= s else { return .unsatisfiable }
        return .partial(start: s, end: e)
    }

    /// `bytes 0-1/12345` → (start: 0, end: 1, total: 12345)
    static func parseContentRange(_ value: String) -> (start: Int64, end: Int64, total: Int64)? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        // 兼容 `bytes */12345`
        if let star = trimmed.range(of: "*/") {
            let total = Int64(trimmed[star.upperBound...]) ?? -1
            return (-1, -1, total)
        }
        guard let space = trimmed.firstIndex(of: " ") else { return nil }
        let spec = trimmed[trimmed.index(after: space)...]
        let parts = spec.split(separator: "/").map(String.init)
        guard parts.count == 2, let total = Int64(parts[1]) else { return nil }
        let bounds = parts[0].split(separator: "-").map(String.init)
        guard bounds.count == 2, let start = Int64(bounds[0]), let end = Int64(bounds[1]) else { return nil }
        return (start, end, total)
    }

    static func totalFromContentRange(_ value: String) -> Int64? {
        guard let parsed = parseContentRange(value), parsed.total > 0 else { return nil }
        return parsed.total
    }
}
