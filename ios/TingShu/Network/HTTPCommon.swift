import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum TingShuHTTP {
    /// 与 Android `Api.UA` 完全一致（夸克接口做 UA 校验）。
    static let userAgent = "Mozilla/5.0 (Linux; Android 14; PJZ110 Build/UKQ1) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36 Quark/7.5.0"
    static let quarkReferer = "https://pan.quark.cn/"
    static let quarkOrigin = "https://pan.quark.cn"

    static func base64(_ text: String) -> String {
        Data(text.utf8).base64EncodedString()
    }

    static func toString(_ any: Any?) -> String {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    static func toInt(_ any: Any?) -> Int {
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String, let v = Int(s) { return v }
        return 0
    }

    static func toInt64(_ any: Any?) -> Int64 {
        if let n = any as? NSNumber { return n.int64Value }
        if let s = any as? String, let v = Int64(s) { return v }
        return 0
    }

    static func toBool(_ any: Any?) -> Bool {
        if let n = any as? NSNumber { return n.boolValue }
        if let b = any as? Bool { return b }
        if let s = any as? String { return s == "1" || s.lowercased() == "true" }
        return false
    }
}
