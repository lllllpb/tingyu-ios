import Foundation

enum FLVRemuxError: Error, Equatable, CustomStringConvertible {
    case invalidHeader
    case unsupportedCodec
    case noAudioFrames
    case ioFailed

    var description: String {
        switch self {
        case .invalidHeader: return "invalidHeader"
        case .unsupportedCodec: return "unsupportedCodec"
        case .noAudioFrames: return "noAudioFrames"
        case .ioFailed: return "ioFailed"
        }
    }
}

/// FLV / F4A / F4V 音频解包（纯 Swift，无 FFmpeg / 无 Apple 私有依赖）。
/// 有声书 FLV 里绝大多数是 AAC 或 MP3 音轨，剥掉容器壳后仍交给系统原生 `AVPlayer` 播：
/// - `SoundFormat == 10`（AAC）：解析 AudioSpecificConfig，每帧 raw AAC 前加 7 字节 ADTS 头 → `.remux.aac`
/// - `SoundFormat == 2` / `14`（MP3 / MPEG audio 8kHz）：直提裸帧 → `.remux.mp3`
/// - 其它编码（Speex / Nellymoser / G.711 等）→ `.unsupportedCodec`，由调用方回落 VLC 兜底。
enum FLVAudioRemuxer {

    static let flvHeaderSignature: [UInt8] = [0x46, 0x4C, 0x56]

    enum Output: Equatable {
        case aac(Data)
        case mp3(Data)

        var ext: String {
            switch self {
            case .aac: return "aac"
            case .mp3: return "mp3"
            }
        }

        var data: Data {
            switch self {
            case .aac(let data), .mp3(let data): return data
            }
        }
    }

    struct RemuxResult: Equatable {
        var url: URL
        var ext: String
    }

    // MARK: - 解包

    static func remux(_ data: Data) throws -> Output {
        let bytes = [UInt8](data)
        guard bytes.count >= 13 else { throw FLVRemuxError.invalidHeader }
        guard bytes[0] == flvHeaderSignature[0],
              bytes[1] == flvHeaderSignature[1],
              bytes[2] == flvHeaderSignature[2] else {
            throw FLVRemuxError.invalidHeader
        }
        let dataOffset = Int(be32(bytes, 5))
        guard dataOffset >= 9 else { throw FLVRemuxError.invalidHeader }
        var pos = dataOffset + 4 // 跳过 PreviousTagSize0
        guard pos <= bytes.count else { throw FLVRemuxError.invalidHeader }

        var aacConfig: AACConfig?
        var aacFrames: [Data] = []
        var mp3 = Data()
        var sawAudio = false
        var sawUnsupportedFormat = false

        while pos + 11 <= bytes.count {
            let tagType = bytes[pos]
            let dataSize = Int(bytes[pos + 1]) << 16 | Int(bytes[pos + 2]) << 8 | Int(bytes[pos + 3])
            let payloadStart = pos + 11
            let payloadEnd = payloadStart + dataSize
            guard payloadEnd <= bytes.count else { break }
            pos = payloadEnd + 4 // PreviousTagSize
            guard tagType == 0x08 else { continue } // 只看 audio tag
            guard dataSize >= 1 else { continue }
            sawAudio = true
            let soundFormat = Int(bytes[payloadStart] >> 4)
            switch soundFormat {
            case 10:
                // AAC: [sound byte][AACPacketType][payload]
                guard dataSize >= 2 else { continue }
                let packetType = bytes[payloadStart + 1]
                let bodyStart = payloadStart + 2
                if packetType == 0 {
                    aacConfig = parseAudioSpecificConfig(Array(bytes[bodyStart..<payloadEnd]))
                } else if packetType == 1, payloadEnd > bodyStart, let config = aacConfig {
                    let raw = Data(bytes[bodyStart..<payloadEnd])
                    aacFrames.append(adtsFrame(config: config, raw: raw))
                }
            case 2, 14:
                // MP3 / MPEG audio 8kHz：sound byte 之后即裸 MPEG 音频帧
                guard dataSize >= 2 else { continue }
                mp3.append(Data(bytes[(payloadStart + 1)..<payloadEnd]))
            default:
                sawUnsupportedFormat = true
            }
        }

        if !aacFrames.isEmpty {
            var out = Data()
            out.reserveCapacity(aacFrames.reduce(0) { $0 + $1.count })
            for frame in aacFrames { out.append(frame) }
            return .aac(out)
        }
        if !mp3.isEmpty {
            return .mp3(mp3)
        }
        if sawUnsupportedFormat {
            throw FLVRemuxError.unsupportedCodec
        }
        if !sawAudio {
            throw FLVRemuxError.noAudioFrames
        }
        throw FLVRemuxError.noAudioFrames
    }

    /// 读本地 FLV 文件 → 写到 `outputDir/<baseName>.remux.<ext>`（原子写）；返回输出 URL 与扩展名。
    static func remuxFile(input: URL, outputDir: URL, baseName: String) throws -> RemuxResult {
        let data: Data
        do {
            data = try Data(contentsOf: input)
        } catch {
            throw FLVRemuxError.ioFailed
        }
        let output = try remux(data)
        do {
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
            let url = outputDir.appendingPathComponent("\(baseName).remux.\(output.ext)")
            // 同一 key 只保留一份解包结果（AAC ↔ MP3 不并存）
            let other = output.ext == "aac" ? "mp3" : "aac"
            try? FileManager.default.removeItem(at: outputDir.appendingPathComponent("\(baseName).remux.\(other)"))
            try output.data.write(to: url, options: [.atomic])
            return RemuxResult(url: url, ext: output.ext)
        } catch {
            throw FLVRemuxError.ioFailed
        }
    }

    // MARK: - AAC → ADTS

    struct AACConfig: Equatable {
        /// MPEG-4 Audio Object Type（AAC-LC = 2）。
        var audioObjectType: Int = 2
        /// ADTS sampling_frequency_index（4 = 44100Hz）。
        var samplingIndex: Int = 4
        var channelConfig: Int = 2
    }

    /// 解析 AudioSpecificConfig（5 bits AOT + 4 bits sampling + 4 bits channel，含 31/15 转义）。
    static func parseAudioSpecificConfig(_ bytes: [UInt8]) -> AACConfig {
        let fallback = AACConfig()
        guard !bytes.isEmpty else { return fallback }
        var bits = BitReader(bytes)
        guard var aot = bits.read(5) else { return fallback }
        if aot == 31 {
            guard let ext = bits.read(6) else { return fallback }
            aot = 32 + ext
        }
        guard let freqIndex = bits.read(4) else { return fallback }
        var samplingIndex = freqIndex
        if freqIndex == 15 {
            guard bits.read(24) != nil else { return fallback }
            samplingIndex = 4 // 显式频率（罕见）：按 44.1kHz 兜底
        }
        guard let channel = bits.read(4) else { return fallback }
        // HE-AAC(SBR=5)/PS(29) 的核心层仍是 AAC-LC。
        var profileAot = aot
        if profileAot == 5 || profileAot == 29 { profileAot = 2 }
        if profileAot < 1 || profileAot > 4 { profileAot = 2 }
        guard samplingIndex >= 0, samplingIndex <= 12, channel >= 1, channel <= 7 else { return fallback }
        return AACConfig(audioObjectType: profileAot, samplingIndex: samplingIndex, channelConfig: channel)
    }

    /// 7 字节 ADTS 头（无 CRC，protection_absent=1）+ raw AAC 帧。
    static func adtsFrame(config: AACConfig, raw: Data) -> Data {
        let frameLength = min(7 + raw.count, 0x1FFF)
        let profile = max(0, min(3, config.audioObjectType - 1))
        let sr = max(0, min(12, config.samplingIndex))
        let ch = max(0, min(7, config.channelConfig))
        var out = Data(capacity: 7 + raw.count)
        out.append(0xFF)
        out.append(0xF1)
        out.append(UInt8((profile << 6) | (sr << 2) | ((ch >> 2) & 0x01)))
        out.append(UInt8(((ch & 0x03) << 6) | ((frameLength >> 11) & 0x03)))
        out.append(UInt8((frameLength >> 3) & 0xFF))
        out.append(UInt8(((frameLength & 0x07) << 5) | 0x1F))
        out.append(0xFC)
        out.append(raw)
        return out
    }

    // MARK: - 字节读取

    private static func be32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) << 24
            | UInt32(bytes[offset + 1]) << 16
            | UInt32(bytes[offset + 2]) << 8
            | UInt32(bytes[offset + 3])
    }

    private struct BitReader {
        let bytes: [UInt8]
        var bitPos = 0

        init(_ bytes: [UInt8]) {
            self.bytes = bytes
        }

        mutating func read(_ count: Int) -> Int? {
            guard count > 0, count <= 32 else { return nil }
            guard bitPos + count <= bytes.count * 8 else { return nil }
            var value = 0
            for _ in 0..<count {
                let byte = bytes[bitPos >> 3]
                let bit = (byte >> (7 - (bitPos & 7))) & 1
                value = (value << 1) | Int(bit)
                bitPos += 1
            }
            return value
        }
    }
}
