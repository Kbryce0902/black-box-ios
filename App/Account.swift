import Foundation
import Security

enum Vault {
    static var query: [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:(Bundle.main.bundleIdentifier ?? "TheLibrary") + ".realdebrid",
         kSecAttrAccount as String:"personal"]
    }
    static func token(books:Bool = false) -> String {
        var q = query
        if books { q[kSecAttrService as String] = (Bundle.main.bundleIdentifier ?? "TheLibrary") + ".googlebooks" }
        q[kSecReturnData as String] = true
        var output: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &output) == errSecSuccess, let data = output as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
    static func set(_ token: String, books:Bool = false) throws {
        var query = Self.query
        if books { query[kSecAttrService as String] = (Bundle.main.bundleIdentifier ?? "TheLibrary") + ".googlebooks" }
        var status: OSStatus
        if token.isEmpty {
            status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound { return }
        } else {
            let attributes: [String:Any] = [kSecValueData as String:Data(token.utf8),
                kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
            status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            if status == errSecItemNotFound {
                status = SecItemAdd(query.merging(attributes) { _,new in new } as CFDictionary, nil)
            }
        }
        guard status == errSecSuccess else { throw Problem("Keychain error \(status). Check the app’s signing profile.") }
    }
}
