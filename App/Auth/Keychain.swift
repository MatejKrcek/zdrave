import Foundation
import Security

/// Keychain string store, ported from Aera (`Shared/Keychain.swift`) with three changes:
/// 1. Items live in the shared access group (`ZDKeychainGroup` in Info.plist) so app + widget extension share them.
/// 2. Items are `AfterFirstUnlock`, so BGAppRefreshTask can refresh tokens while the phone is locked.
/// 3. Misses are NOT cached. Aera cached "not found", so a background launch on a locked device remembered
///    "no token" for the whole process and treated Google as disconnected.
enum Keychain {
    private static let service = "com.matejkrcek.Zdrave"

    enum Key {
        static let googleRefreshToken = "google.refreshToken"
        static let googleAccountEmail = "google.accountEmail"
        static let openAIKey = "openai.apiKey"
    }

    private static var accessGroup: String? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "ZDKeychainGroup") as? String,
              !group.isEmpty, !group.hasPrefix("$(") else { return nil }
        return group
    }

    private static func baseQuery(_ key: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }

    @discardableResult
    static func set(_ value: String?, for key: String) -> Bool {
        guard let value, !value.isEmpty else { return delete(key) }
        let data = Data(value.utf8)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let status = SecItemUpdate(baseQuery(key) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var insert = baseQuery(key)
            insert.merge(attributes) { $1 }
            return SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    /// Distinguishes "no item" from "can't read right now" (device locked before first unlock).
    enum ReadResult: Equatable {
        case value(String)
        case notFound
        case unavailable(OSStatus)
    }

    static func read(_ key: String) -> ReadResult {
        var query = baseQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data, let string = String(data: data, encoding: .utf8) else { return .notFound }
            return .value(string)
        case errSecItemNotFound:
            return .notFound
        default:
            return .unavailable(status)
        }
    }

    static func get(_ key: String) -> String? {
        if case let .value(v) = read(key) { return v }
        return nil
    }

    @discardableResult
    static func delete(_ key: String) -> Bool {
        let status = SecItemDelete(baseQuery(key) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
