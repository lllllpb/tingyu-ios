import Foundation
import Security

/// Keychain 存取（不设 access group；换签证书后可能读不到，因此必须配合原生 JSON 双写与备份导出）。
final class KeychainHelper {
    let service: String

    init(service: String) {
        self.service = service
    }

    private func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    @discardableResult
    func set(_ value: String, for account: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }
        let base = baseQuery(account)
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    func get(_ account: String) -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    func remove(_ account: String) -> Bool {
        SecItemDelete(baseQuery(account) as CFDictionary) == errSecSuccess
    }

    /// 夸克 Cookie：双写 Keychain + Application Support JSON（后者由 AppStore.sources 持久化）。
    func setQuarkCookie(_ cookie: String, sourceId: String) -> Bool {
        set(cookie, for: "quark_cookie_\(sourceId)")
    }

    func quarkCookie(sourceId: String) -> String? {
        get("quark_cookie_\(sourceId)")
    }
}
