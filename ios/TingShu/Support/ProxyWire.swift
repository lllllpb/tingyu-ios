import Foundation

/// 本地代理的纯 HTTP 报头解析 / 响应头策略（无 Network 依赖，可 Linux 单测）。
enum ProxyWire {

    struct ParsedRequest: Equatable {
        var method: String
        var path: String
        var headers: [String: String]
        var rangeStart: Int64?
        var rangeEnd: Int64?
    }

    static func parseRequest(_ head: String) -> ParsedRequest? {
        let lines = head.components(separatedBy: "\r\n")
        guard let first = lines.first else { return nil }
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        var rangeStart: Int64?
        var rangeEnd: Int64?
        if let rangeHeader = headers["range"] {
            let parsed = HTTPRangeParser.parseRangeHeader(rangeHeader)
            rangeStart = parsed.start
            rangeEnd = parsed.end
        }
        return ParsedRequest(method: String(parts[0]).uppercased(), path: String(parts[1]), headers: headers, rangeStart: rangeStart, rangeEnd: rangeEnd)
    }

    /// 透传给上游的 Range：客户端带什么就转发什么（含 `bytes=0-1`、`bytes=-500`）。
    static func passthroughRange(_ request: ParsedRequest) -> String? {
        guard let value = request.headers["range"] else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 是否跳过顺序泵等待、直接向上游 `directFetch` 该区间：
    /// 跨区随机读（如 M4A/M4B 尾部 `moov`、长音频直接拖进度条）或泵已结束但未覆盖时不再傻等 30 s。
    static func shouldDirectFetch(cursor: Int64, cacheEnd: Int64, finished: Bool, gapThreshold: Int64 = 512 * 1024) -> Bool {
        if cursor > cacheEnd + gapThreshold { return true }
        if finished && cursor >= cacheEnd { return true }
        return false
    }

    /// 响应头拼装（固定 `Connection: close` 后接 body；发完用 finalMessage 发 FIN 优雅关闭）。
    static func headerText(status: String, headers: [(String, String)]) -> String {
        var out = "HTTP/1.1 \(status)\r\n"
        for (k, v) in headers {
            out += "\(k): \(v)\r\n"
        }
        out += "Connection: close\r\n\r\n"
        return out
    }

    static func contentType(for ext: String) -> String {
        switch ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "mp3", "mp2", "mp1", "mpa": return "audio/mpeg"
        case "aac": return "audio/aac"
        case "m4a", "m4b", "m4r", "m4p", "mp4", "m4v", "f4a", "alac": return "audio/mp4"
        case "mov": return "video/quicktime"
        case "flac": return "audio/flac"
        case "wav": return "audio/wav"
        case "aif", "aiff", "aifc": return "audio/aiff"
        case "caf": return "audio/x-caf"
        case "ogg", "oga", "opus", "spx": return "audio/ogg"
        case "weba": return "audio/webm"
        case "webm": return "video/webm"
        case "wma": return "audio/x-ms-wma"
        case "asf": return "audio/x-ms-asf"
        case "flv": return "video/x-flv"
        case "mkv": return "video/x-matroska"
        case "mka": return "audio/x-matroska"
        case "ape": return "audio/x-ape"
        case "wv": return "audio/x-wavpack"
        case "mpc": return "audio/x-musepack"
        case "tta": return "audio/x-tta"
        case "amr", "awb": return "audio/amr"
        case "ac3": return "audio/ac3"
        case "eac3", "ec3": return "audio/eac3"
        case "dsf", "dff": return "audio/x-dsf"
        case "ra": return "audio/x-realaudio"
        case "rm", "rmvb": return "application/vnd.rn-realmedia"
        case "pcm": return "audio/pcm"
        case "mid", "midi": return "audio/midi"
        case "f4v": return "video/mp4"
        case "avi": return "video/x-msvideo"
        case "3gp": return "video/3gpp"
        case "3g2": return "video/3gpp2"
        case "ts", "m2ts": return "video/mp2t"
        case "mpg", "mpeg": return "video/mpeg"
        default: return "application/octet-stream"
        }
    }

    /// 上游 Content-Type 可接受就原样用（不再强行按扩展名），空值才回退本地映射。
    static func preferredContentType(upstream: String?, ext: String) -> String {
        if let upstream, !upstream.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return upstream
        }
        return contentType(for: ext)
    }
}
