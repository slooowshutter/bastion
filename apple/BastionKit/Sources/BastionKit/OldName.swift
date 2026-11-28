import Foundation
import Security
import os

/// The one move from the old name of the project to Bastion (28 Nov 2026):
/// the data folder of the phone and the Keychain items of the two apps keep
/// their content under the new names, so nothing has to be paired again.
///
/// The old name is spelled in parts, so that a search for it finds only this
/// file and `scripts/rename-to-bastion.py`. Delete both once the phone and
/// every Mac ran a build that has this file.
public enum OldName {
    /// The old word, as folders were named.
    public static let word = "Pit" + "wall"
    /// The old prefix of reverse-DNS names (Keychain services, labels).
    public static let prefix = "dev." + "pit" + "wall"

    private static let logger = Logger(subsystem: "bastion", category: "old-name")

    /// Moves the folder of the old word beside `new` to `new`, when the old
    /// one exists and `new` does not. Says whether it moved.
    @discardableResult
    public static func moveFolder(to new: URL) throws -> Bool {
        let old = new.deletingLastPathComponent().appendingPathComponent(word, isDirectory: true)
        let files = FileManager.default
        guard files.fileExists(atPath: old.path), !files.fileExists(atPath: new.path) else { return false }
        try files.moveItem(at: old, to: new)
        logger.notice("moved the folder \(old.path, privacy: .public) to \(new.lastPathComponent, privacy: .public)")
        return true
    }

    /// Moves every generic password of `oldService` to `newService`, with the
    /// same account, data, access group and access class. An account that the
    /// new service holds already keeps its item. The old item is deleted.
    /// Says how many items moved.
    @discardableResult
    public static func moveKeychainItems(from oldService: String, to newService: String, dataProtection: Bool) throws -> Int {
        // macOS refuses data with kSecMatchLimitAll in its file Keychain: the
        // accounts first, then the data of each.
        var find = base(oldService, dataProtection)
        find[kSecMatchLimit as String] = kSecMatchLimitAll
        find[kSecReturnAttributes as String] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(find as CFDictionary, &found)
        if status == errSecItemNotFound { return 0 }
        guard status == errSecSuccess else { throw failure(status, "find") }
        var moved = 0
        for item in found as? [[String: Any]] ?? [] {
            guard let account = item[kSecAttrAccount as String] as? String else { continue }
            var read = base(oldService, dataProtection)
            read[kSecAttrAccount as String] = account
            read[kSecReturnData as String] = true
            read[kSecMatchLimit as String] = kSecMatchLimitOne
            var data: CFTypeRef?
            let readStatus = SecItemCopyMatching(read as CFDictionary, &data)
            guard readStatus == errSecSuccess, let data = data as? Data else { throw failure(readStatus, "read") }
            var add = base(newService, dataProtection)
            add[kSecAttrAccount as String] = account
            add[kSecValueData as String] = data
            if let group = item[kSecAttrAccessGroup as String] { add[kSecAttrAccessGroup as String] = group }
            // An item has an access control or an access class, never both.
            if let control = item[kSecAttrAccessControl as String] {
                add[kSecAttrAccessControl as String] = control
            } else if let access = item[kSecAttrAccessible as String] {
                add[kSecAttrAccessible as String] = access
            }
            let added = SecItemAdd(add as CFDictionary, nil)
            guard added == errSecSuccess || added == errSecDuplicateItem else { throw failure(added, "add") }
            var delete = base(oldService, dataProtection)
            delete[kSecAttrAccount as String] = account
            let deleted = SecItemDelete(delete as CFDictionary)
            guard deleted == errSecSuccess || deleted == errSecItemNotFound else { throw failure(deleted, "delete") }
            moved += 1
        }
        logger.notice("moved \(moved, privacy: .public) Keychain items to \(newService, privacy: .public)")
        return moved
    }

    private static func base(_ service: String, _ dataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        if dataProtection { query[kSecUseDataProtectionKeychain as String] = true }
        return query
    }

    private static func failure(_ status: OSStatus, _ call: StaticString) -> KeychainError {
        logger.error("old name: the Keychain \(call, privacy: .public) answered status \(status, privacy: .public)")
        return KeychainError(status: status)
    }
}
