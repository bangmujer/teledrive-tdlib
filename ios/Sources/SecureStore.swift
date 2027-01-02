import Foundation
import Security

/// Penyimpanan kredensial di Keychain iOS.
/// Item hanya bisa dibaca saat perangkat tidak terkunci dan tidak ikut
/// pindah ke perangkat lain (ThisDeviceOnly).
enum SecureStore {
    private static let service = "com.bangmujer.teledrive"

    @discardableResult
    static func set(_ value: String, for key: String) -> Bool {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        if SecItemAdd(add as CFDictionary, nil) == errSecSuccess, get(key) == value {
            return true
        }
        // Fallback: app unsigned/TrollStore bisa ditolak Keychain
        // (errSecMissingEntitlement). Simpan di sandbox terproteksi
        // completeUntilFirstUserAuthentication supaya login tetap jalan.
        return fallbackSet(value, for: key)
    }

    private static func fallbackURL(_ key: String) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = support.appendingPathComponent("secure", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(key)
    }

    private static func fallbackSet(_ value: String, for key: String) -> Bool {
        let url = fallbackURL(key)
        do {
            #if os(iOS)
            try Data(value.utf8).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try Data(value.utf8).write(to: url, options: [.atomic])
            #endif
            return fallbackGet(key) == value
        } catch { return false }
    }

    private static func fallbackGet(_ key: String) -> String? {
        guard let data = try? Data(contentsOf: fallbackURL(key)) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
           let data = item as? Data {
            return String(data: data, encoding: .utf8)
        }
        return fallbackGet(key)
    }

    static func remove(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        try? FileManager.default.removeItem(at: fallbackURL(key))
    }

    /// Kunci enkripsi database TDLib: dibuat sekali, acak 32 byte,
    /// disimpan di Keychain, dikirim ke TDLib sebagai base64.
    static func databaseEncryptionKey() -> String {
        if let existing = get("td_db_key"), !existing.isEmpty {
            return existing
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let encoded = Data(bytes).base64EncodedString()
        set(encoded, for: "td_db_key")
        return encoded
    }
}
