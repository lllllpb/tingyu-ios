import Foundation

/// 纯 Swift MD5（与 Java `MessageDigest.getInstance("MD5")` 输出一致）。
/// 不引 CryptoKit / CommonCrypto：缓存键只需与 Android 端 `md5(title|sub)` 逐字节一致，
/// 自实现便于跨平台单测（Linux 上也能跑）。
enum MD5 {

    private static let shift: [UInt32] = [
        7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
        5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
        4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
        6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21
    ]

    private static let kTable: [UInt32] = (0..<64).map { i in
        UInt32(abs(sin(Double(i + 1))) * 4294967296.0)
    }

    static func digest(_ data: Data) -> [UInt8] {
        var message = [UInt8](data)
        let bitLength = UInt64(message.count) * 8
        message.append(0x80)
        while message.count % 64 != 56 {
            message.append(0)
        }
        for i in 0..<8 {
            message.append(UInt8((bitLength >> UInt64(8 * i)) & 0xff))
        }

        var a0: UInt32 = 0x67452301
        var b0: UInt32 = 0xefcdab89
        var c0: UInt32 = 0x98badcfe
        var d0: UInt32 = 0x10325476

        var chunkStart = 0
        while chunkStart < message.count {
            var m = [UInt32](repeating: 0, count: 16)
            for j in 0..<16 {
                let o = chunkStart + j * 4
                m[j] = UInt32(message[o])
                    | (UInt32(message[o + 1]) << 8)
                    | (UInt32(message[o + 2]) << 16)
                    | (UInt32(message[o + 3]) << 24)
            }

            var a = a0
            var b = b0
            var c = c0
            var d = d0

            for i in 0..<64 {
                var f: UInt32
                var g: Int
                switch i {
                case 0..<16:
                    f = (b & c) | (~b & d)
                    g = i
                case 16..<32:
                    f = (d & b) | (~d & c)
                    g = (5 * i + 1) % 16
                case 32..<48:
                    f = b ^ c ^ d
                    g = (3 * i + 5) % 16
                default:
                    f = c ^ (b | ~d)
                    g = (7 * i) % 16
                }
                let sum = a &+ f &+ kTable[i] &+ m[g]
                let rot = (sum << shift[i]) | (sum >> (32 - shift[i]))
                let previous = d
                d = c
                c = b
                b = b &+ rot
                a = previous
            }

            a0 = a0 &+ a
            b0 = b0 &+ b
            c0 = c0 &+ c
            d0 = d0 &+ d
            chunkStart += 64
        }

        var out = [UInt8]()
        out.reserveCapacity(16)
        for value in [a0, b0, c0, d0] {
            out.append(UInt8(value & 0xff))
            out.append(UInt8((value >> 8) & 0xff))
            out.append(UInt8((value >> 16) & 0xff))
            out.append(UInt8((value >> 24) & 0xff))
        }
        return out
    }

    static func hex(_ data: Data) -> String {
        digest(data).map { String(format: "%02x", $0) }.joined()
    }

    static func hex(_ string: String) -> String {
        hex(Data(string.utf8))
    }
}
