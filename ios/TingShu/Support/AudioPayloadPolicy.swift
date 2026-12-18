import Foundation

/// 音频容器魔数识别（防毒化缓存）：用于拒收 HTTP 200 的 JSON/HTML 错误体，
/// 以及冷启动自检已有 `.dat` 缓存是否其实是坏体。
enum AudioMagic {
    enum Container: String, Equatable {
        case mp3, aac, mp4, flac, ogg, wav, aiff, ape, mkv
        case flv, asf, amr, caf, rm, avi
        case wv, mpc, tta, dsf, dff, ac3, ra, mid, mpg
    }

    /// 阶段 C：扫描前 64 字节（跳过前导 0x00 填充再匹配容器/MPEG 帧同步）；不足 4 字节或无法识别返回 nil。
    static func sniff(_ data: Data) -> Container? {
        let bytes = [UInt8](data.prefix(64))
        guard bytes.count >= 4 else { return nil }
        var starts = [0]
        if let firstNonZero = bytes.firstIndex(where: { $0 != 0 }), firstNonZero != 0, firstNonZero + 4 <= bytes.count {
            starts.append(firstNonZero)
        }
        for start in starts {
            if start + 4 <= bytes.count {
                if bytes[start] == 0x49, bytes[start + 1] == 0x44, bytes[start + 2] == 0x33 { return .mp3 } // "ID3"
                if bytes[start] == 0x66, bytes[start + 1] == 0x4C, bytes[start + 2] == 0x61, bytes[start + 3] == 0x43 { return .flac }
                if bytes[start] == 0x4F, bytes[start + 1] == 0x67, bytes[start + 2] == 0x67, bytes[start + 3] == 0x53 { return .ogg } // "OggS"
                if bytes[start] == 0x46, bytes[start + 1] == 0x4F, bytes[start + 2] == 0x52, bytes[start + 3] == 0x4D { return .aiff } // "FORM"
                if bytes[start] == 0x1A, bytes[start + 1] == 0x45, bytes[start + 2] == 0xDF, bytes[start + 3] == 0xA3 { return .mkv } // EBML 0x1A45DFA3
                if bytes[start] == 0x4D, bytes[start + 1] == 0x41, bytes[start + 2] == 0x43, bytes[start + 3] == 0x20 { return .ape } // "MAC "
                // FLV 版本放宽 1...5（此前写死 0x01 会误杀版本 2/4/5 的 flv/f4a/f4v）
                if bytes[start] == 0x46, bytes[start + 1] == 0x4C, bytes[start + 2] == 0x56,
                   bytes[start + 3] >= 1, bytes[start + 3] <= 5 { return .flv }
                if bytes[start] == 0x63, bytes[start + 1] == 0x61, bytes[start + 2] == 0x66, bytes[start + 3] == 0x66 { return .caf } // "caff"
                if bytes[start] == 0x2E, bytes[start + 1] == 0x52, bytes[start + 2] == 0x4D, bytes[start + 3] == 0x46 { return .rm } // ".RMF"
                if bytes[start] == 0x77, bytes[start + 1] == 0x76, bytes[start + 2] == 0x70, bytes[start + 3] == 0x6B { return .wv } // "wvpk" WavPack
                if bytes[start] == 0x4D, bytes[start + 1] == 0x50, bytes[start + 2] == 0x2B { return .mpc } // "MP+" Musepack
                if bytes[start] == 0x4D, bytes[start + 1] == 0x50, bytes[start + 2] == 0x43, bytes[start + 3] == 0x4B { return .mpc } // "MPCK"
                if bytes[start] == 0x54, bytes[start + 1] == 0x54, bytes[start + 2] == 0x41, bytes[start + 3] == 0x31 { return .tta } // "TTA1"
                if bytes[start] == 0x44, bytes[start + 1] == 0x53, bytes[start + 2] == 0x44, bytes[start + 3] == 0x20 { return .dsf } // "DSD "
                if bytes[start] == 0x46, bytes[start + 1] == 0x52, bytes[start + 2] == 0x4D, bytes[start + 3] == 0x38 { return .dff } // "FRM8"
                if bytes[start] == 0x2E, bytes[start + 1] == 0x72, bytes[start + 2] == 0x61, bytes[start + 3] == 0xFD { return .ra } // ".ra\u{FD}"
                if bytes[start] == 0x4D, bytes[start + 1] == 0x54, bytes[start + 2] == 0x68, bytes[start + 3] == 0x64 { return .mid } // "MThd"
                if bytes[start] == 0x0B, bytes[start + 1] == 0x77 { return .ac3 } // AC-3 syncword
                if bytes[start] == 0x00, bytes[start + 1] == 0x00, bytes[start + 2] == 0x01,
                   bytes[start + 3] == 0xBA || bytes[start + 3] == 0xB3 { return .mpg } // MPEG-PS pack / video
            }
            if start + 5 <= bytes.count,
               bytes[start] == 0x23, bytes[start + 1] == 0x21, bytes[start + 2] == 0x41, bytes[start + 3] == 0x4D, bytes[start + 4] == 0x52 { return .amr } // "#!AMR"
            if start + 8 <= bytes.count,
               bytes[start] == 0x30, bytes[start + 1] == 0x26, bytes[start + 2] == 0xB2, bytes[start + 3] == 0x75,
               bytes[start + 4] == 0x8E, bytes[start + 5] == 0x66, bytes[start + 6] == 0xCF, bytes[start + 7] == 0x11 { return .asf }
            if start + 12 <= bytes.count,
               bytes[start] == 0x52, bytes[start + 1] == 0x49, bytes[start + 2] == 0x46, bytes[start + 3] == 0x46,
               bytes[start + 8] == 0x57, bytes[start + 9] == 0x41, bytes[start + 10] == 0x56, bytes[start + 11] == 0x45 { return .wav }
            if start + 12 <= bytes.count,
               bytes[start] == 0x52, bytes[start + 1] == 0x49, bytes[start + 2] == 0x46, bytes[start + 3] == 0x46,
               bytes[start + 8] == 0x41, bytes[start + 9] == 0x56, bytes[start + 10] == 0x49, bytes[start + 11] == 0x20 { return .avi }
            if start + 8 <= bytes.count,
               bytes[start + 4] == 0x66, bytes[start + 5] == 0x74, bytes[start + 6] == 0x79, bytes[start + 7] == 0x70 { return .mp4 }
        }
        if bytes.count >= 8 {
            var i = 4
            while i + 4 <= bytes.count {
                if bytes[i] == 0x66, bytes[i + 1] == 0x74, bytes[i + 2] == 0x79, bytes[i + 3] == 0x70 { return .mp4 }
                i += 1
            }
        }
        // MPEG 帧同步：11 位 1；layer bits == 00 为 ADTS AAC，否则 MP3 帧
        var i = 0
        while i + 1 < bytes.count {
            if bytes[i] == 0xFF, (bytes[i + 1] & 0xE0) == 0xE0 {
                let layer = (bytes[i + 1] >> 1) & 0x03
                return layer == 0 ? .aac : .mp3
            }
            i += 1
        }
        return nil
    }

    static func isLikelyAudio(_ data: Data) -> Bool {
        sniff(data) != nil
    }

    /// 明显是文本错误体（JSON / HTML / 裸 HTTP 错误文本）的载荷；
    /// 魔数未命中但又不是文本错误体的二进制交给调用方放行，避免误杀未覆盖的冷门音频格式。
    static func looksLikeTextError(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(64))
        guard let first = bytes.first(where: { $0 != 0x20 && $0 != 0x09 && $0 != 0x0A && $0 != 0x0D }) else { return false }
        if first == 0x7B || first == 0x5B || first == 0x3C { return true } // { [ <
        if bytes.count >= 5 {
            let head = String(bytes: bytes.prefix(5), encoding: .ascii)?.uppercased() ?? ""
            if head.hasPrefix("HTTP/") { return true }
        }
        return false
    }

    /// 冷启动自检磁盘缓存文件头。
    static func fileLooksLikeAudio(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 64)) ?? Data()
        return isLikelyAudio(head)
    }
}

/// 响应头 / 重定向的纯策略（可单测）。
enum AudioResponsePolicy {

    /// 拒收明显不属于音频的 Content-Type（text/*、json、xml 等）；空值放行，交给魔数判定。
    /// 阶段 E：所有 video/* 容器 MIME 一律放行（video/x-f4v、video/x-ms-wmv、video/ogg 等冷门标记
    /// 曾被白名单误拒成 502）；真正的非音频由魔数 + 文本错误体识别兜底。
    static func isAcceptableContentType(_ raw: String?) -> Bool {
        guard let raw else { return true }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let type = (trimmed.split(separator: ";").first.map(String.init) ?? trimmed)
            .trimmingCharacters(in: .whitespaces)
            .lowercased()
        if type.hasPrefix("text/") { return false }
        if type.hasPrefix("image/") || type.hasPrefix("font/") { return false }
        // 阶段 C：阿里 OSS/夸克常把 .m4a/.m4b 标为 video/mp4（或 video/quicktime）
        if type.hasPrefix("video/") { return true }
        if type.contains("json") || type.contains("xml") || type.contains("javascript") || type.contains("html") {
            return false
        }
        return true
    }

    /// 206 `Content-Range` 起点是否与本次请求起点不一致（无头/无起点/`*` 不判错）。
    static func contentRangeStartMismatch(contentRange: String?, expectedStart: Int64) -> Bool {
        guard let contentRange,
              let parsed = HTTPRangeParser.parseContentRange(contentRange),
              parsed.start >= 0 else { return false }
        return parsed.start != expectedStart
    }

    static func shouldReresolve(status: Int) -> Bool {
        status == 401 || status == 403 || status == 404 || status == 412
    }

    /// 302 跨跳保头：Cookie / Referer / User-Agent 始终保留；Authorization 仅同 host 保留。
    static func redirectHeaders(from original: [String: String], fromHost: String?, toHost: String?) -> [String: String] {
        var out: [String: String] = [:]
        let crossHost: Bool = {
            guard let from = fromHost?.lowercased(), let to = toHost?.lowercased() else { return false }
            return from != to
        }()
        for (k, v) in original {
            let lower = k.lowercased()
            if lower == "host" || lower == "content-length" { continue }
            if lower == "authorization" && crossHost { continue }
            out[k] = v
        }
        return out
    }
}
