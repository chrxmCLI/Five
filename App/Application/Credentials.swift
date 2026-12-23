import Foundation
import Security

/// Store the origin and token as a single device-only Keychain item.
struct Credentials: Codable {
    let server: URL
    let token: String

    private static let key: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: Bundle.main.bundleIdentifier!,
        kSecAttrAccount as String: "read-session"
    ]

    struct UnreadableSession: Error {}

    static func load() throws -> Credentials? {
        var query = key
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        if status == errSecDecode { throw UnreadableSession() }
        guard status == errSecSuccess else { throw failure(status) }
        guard let bytes = item as? Data,
              let session = try? JSONDecoder().decode(Self.self, from: bytes) else { throw UnreadableSession() }
        return session
    }

    func save() throws {
        var add = Self.key
        add[kSecValueData as String] = try JSONEncoder().encode(self)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw Self.failure(status) }
    }

    static func remove() throws {
        let status = SecItemDelete(key as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failure(status) }
    }

    private static func failure(_ status: OSStatus) -> NSError {
        NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [
            NSLocalizedDescriptionKey: String(localized: "Kein Zugriff auf den Schlüsselbund. Bitte iPhone entsperren und erneut versuchen.")
        ])
    }
}
