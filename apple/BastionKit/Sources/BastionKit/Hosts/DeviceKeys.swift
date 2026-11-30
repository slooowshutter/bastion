import CryptoKit
import Foundation
import os
import Security

// Card A702 (lead). The device keys of this device, one for each host
// record (CONTRACTS-7.md 3.1 and 3.5). CryptoKit and Security only; no
// UIKit, no AppKit. No macOS test touches the Keychain (decision D54): the
// tests of other cards use `MemoryDeviceKeys`, and the tests of
// `KeychainDeviceKeys` give it a `KeychainItems` in memory and their own
// maker of a Secure Enclave key.

/// The device keys of this device, one for each host record. Hides whether a
/// key is in the Secure Enclave or a software key in the Keychain.
public protocol DeviceKeys: Sendable {
    /// Makes a new key under `account`, in place of any key it had, and
    /// returns its public key (65 bytes, x963).
    func makeKey(account: String) throws -> Data
    /// The public key (65 bytes), or nil when the account has none.
    func publicKey(account: String) throws -> Data?
    /// A signature (64 bytes, r ‖ s) of `message` with the key of the account.
    func sign(_ message: Data, account: String) throws -> Data
    /// Moves the key of `from` to `to`, in place of the key of `to`. When
    /// `from` has no key and the key of `to` has the public key `expecting`,
    /// it is a success: the move was done before a crash (4.7). Else, with
    /// no key under `from`, it throws `DeviceKeysError.noKey`.
    func promoteKey(from: String, to: String, expecting: Data) throws
    /// Removes the key of the account. No error when it has none.
    func removeKey(account: String) throws
}

/// `sign` and `promoteKey` for an account with no key. Any other failure of
/// the Keychain is a `KeychainError` with its status.
public enum DeviceKeysError: Error, Equatable { case noKey(account: String) }

/// The real one. `makeKey` first tries to make a `SecureEnclave.P256.Signing.PrivateKey`
/// with an access control of `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` and
/// `.privateKeyUsage`, and keeps its `dataRepresentation` (which only this Secure Enclave
/// can use). When that throws, it makes a `P256.Signing.PrivateKey` and keeps its
/// `rawRepresentation`. It never decides by `SecureEnclave.isAvailable` alone: that flag
/// is true in the Simulator. Both are generic passwords of `service`, account = `account`,
/// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, with one byte before the data that
/// says which kind it is. A status that is not success or "not found" is thrown as
/// `KeychainError` with its number, and logged with it. "Not found" is `nil` for
/// `publicKey`, `DeviceKeysError.noKey` for `sign` and `promoteKey`, and no error for
/// `removeKey`. `promoteKey` writes the stored form of `from` under `to` (in place of
/// any item there), then deletes `from`; run again after a crash, it finds `from`
/// gone and `to` holding the key `expecting`, and succeeds.
public struct KeychainDeviceKeys: DeviceKeys {
    /// The kind byte of the stored form.
    enum StoredKind: UInt8, Equatable, Sendable {
        /// The `dataRepresentation` of a Secure Enclave key.
        case secureEnclave = 1
        /// The `rawRepresentation` (32 bytes) of a software key.
        case software = 2
    }

    private let service: String
    private let items: any KeychainItems
    private let makeEnclaveKey: @Sendable () throws -> Data

    /// The one of the app: the real Keychain and the real Secure Enclave.
    public init(service: String) {
        self.init(service: service, items: SystemKeychainItems(), makeEnclaveKey: KeychainDeviceKeys.makeEnclaveKey)
    }

    /// The seam of the tests (D54). `items` does every Keychain call: an
    /// add, a copy, an update and a delete of a generic password, each with
    /// its status. `makeEnclaveKey` makes a Secure Enclave key and gives its
    /// `dataRepresentation`; when it throws, `makeKey` makes a software key.
    init(service: String, items: any KeychainItems, makeEnclaveKey: @escaping @Sendable () throws -> Data) {
        self.service = service
        self.items = items
        self.makeEnclaveKey = makeEnclaveKey
    }

    /// A `SecureEnclave.P256.Signing.PrivateKey` with an access control of
    /// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` and
    /// `.privateKeyUsage`: its `dataRepresentation`. Throws where there is
    /// no Secure Enclave that works (a Mac with none, some Simulators).
    static func makeEnclaveKey() throws -> Data {
        var cause: Unmanaged<CFError>?
        guard
            let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, &cause)
        else {
            let error: Error = cause?.takeRetainedValue() ?? KeychainError(status: errSecParam)
            logger.error("no access control for a Secure Enclave key: \(String(describing: error), privacy: .public)")
            throw error
        }
        return try SecureEnclave.P256.Signing.PrivateKey(accessControl: access).dataRepresentation
    }

    public func makeKey(account: String) throws -> Data {
        let stored: Data
        do {
            stored = Self.encode(.secureEnclave, try self.makeEnclaveKey())
        } catch {
            // Making the key is the only test of a Secure Enclave that works
            // (`isAvailable` is true in the Simulator), so a failure falls back.
            // Logged at notice so that it is kept: later it says why this key is a software key.
            Self.logger.notice("no Secure Enclave key, a software key instead: \(String(describing: error), privacy: .public)")
            stored = Self.encode(.software, P256.Signing.PrivateKey().rawRepresentation)
        }
        let publicKey = try Key(stored).publicKey
        try write(stored, account: account)
        return publicKey
    }

    public func publicKey(account: String) throws -> Data? {
        try storedKey(account: account)?.key.publicKey
    }

    public func sign(_ message: Data, account: String) throws -> Data {
        guard let (_, key) = try storedKey(account: account) else { throw DeviceKeysError.noKey(account: account) }
        do {
            return try key.sign(message)
        } catch {
            // A key that the Secure Enclave refuses is no key (3.5): the owner pairs again.
            Self.logger.error("device keys: a stored key refused to sign, read as no key: \(String(describing: error), privacy: .public)")
            throw DeviceKeysError.noKey(account: account)
        }
    }

    // A public key is no secret, so `==` on it is fine here.
    public func promoteKey(from: String, to: String, expecting: Data) throws {
        if let (stored, key) = try storedKey(account: from) {
            // Only the key that the host allowed may take the place of the record's key.
            guard key.publicKey == expecting else { throw DeviceKeysError.noKey(account: from) }
            if from == to { return }
            try write(stored, account: to)
            try removeKey(account: from)
            return
        }
        // The move happened before a crash: `to` holds the key that was expected.
        let found: Data?
        do {
            found = try storedKey(account: to)?.key.publicKey
        } catch DeviceKeysError.noKey {
            found = nil
        }
        if found == expecting { return }
        throw DeviceKeysError.noKey(account: from)
    }

    public func removeKey(account: String) throws {
        let status = items.delete(query(account: account))
        if status == errSecSuccess || status == errSecItemNotFound { return }
        throw Self.failure(status, "delete")
    }

    /// The stored form: the kind byte, then `data`.
    static func encode(_ kind: StoredKind, _ data: Data) -> Data {
        Data([kind.rawValue]) + data
    }

    /// Reads the stored form. An empty value or an unknown kind byte throws
    /// `KeychainError` with the status `errSecDecode`.
    static func decode(_ stored: Data) throws -> (kind: StoredKind, data: Data) {
        guard let first = stored.first, let kind = StoredKind(rawValue: first) else {
            throw failure(errSecDecode, "decode")
        }
        return (kind, Data(stored.dropFirst()))
    }

    private static let logger = Logger(subsystem: "bastion", category: "device-keys")

    /// Logs the status and the call, never a key, and gives the error to throw.
    private static func failure(_ status: OSStatus, _ call: StaticString) -> KeychainError {
        logger.error("device keys: \(call, privacy: .public) answered status \(status, privacy: .public)")
        return KeychainError(status: status)
    }

    private func query(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            // The Keychain of iOS on every platform: on a Mac it keeps the access class.
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    /// The stored form and its key under the account, or nil when there is no
    /// item. A stored form that cannot be used is `noKey` (3.5); a status of
    /// the Keychain stays a `KeychainError`, so a lock is never "no key".
    private func storedKey(account: String) throws -> (stored: Data, key: Key)? {
        guard let stored = try read(account: account) else { return nil }
        do {
            return (stored, try Key(stored))
        } catch {
            Self.logger.error("device keys: a stored key cannot be used, read as no key: \(String(describing: error), privacy: .public)")
            throw DeviceKeysError.noKey(account: account)
        }
    }

    /// The stored form under the account, or nil when there is none.
    private func read(account: String) throws -> Data? {
        var query = query(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, data) = items.copy(query)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data else {
            throw Self.failure(status == errSecSuccess ? errSecDecode : status, "copy")
        }
        return data
    }

    /// Writes the stored form under the account, in place of any item there.
    private func write(_ stored: Data, account: String) throws {
        let accessible = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String
        var add = query(account: account)
        add[kSecValueData as String] = stored
        add[kSecAttrAccessible as String] = accessible
        let added = items.add(add)
        if added == errSecSuccess { return }
        guard added == errSecDuplicateItem else { throw Self.failure(added, "add") }
        let attributes: [String: Any] = [kSecValueData as String: stored, kSecAttrAccessible as String: accessible]
        let updated = items.update(query(account: account), attributes)
        guard updated == errSecSuccess else { throw Self.failure(updated, "update") }
    }

    /// A stored key, read back into the CryptoKit type of its kind.
    private enum Key {
        case secureEnclave(SecureEnclave.P256.Signing.PrivateKey)
        case software(P256.Signing.PrivateKey)

        init(_ stored: Data) throws {
            let (kind, data) = try KeychainDeviceKeys.decode(stored)
            switch kind {
            // CryptoKit can trap here on a damaged Secure Enclave blob, not throw.
            // Only damage to the stored item gets there; a peer cannot write it.
            case .secureEnclave: self = .secureEnclave(try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: data))
            case .software: self = .software(try P256.Signing.PrivateKey(rawRepresentation: data))
            }
        }

        var publicKey: Data {
            switch self {
            case .secureEnclave(let key): key.publicKey.x963Representation
            case .software(let key): key.publicKey.x963Representation
            }
        }

        func sign(_ message: Data) throws -> Data {
            switch self {
            case .secureEnclave(let key): try key.signature(for: message).rawRepresentation
            case .software(let key): try key.signature(for: message).rawRepresentation
            }
        }
    }
}

/// The Keychain calls of `KeychainDeviceKeys`, so that a test can run its
/// logic with no Keychain (D54). Keys of the dictionaries are the `kSec...`
/// constants as `String`. Each call answers the status of its `SecItem`
/// function; `copy` also the data (`kSecReturnData`), or `nil`.
protocol KeychainItems: Sendable {
    /// `SecItemAdd`.
    func add(_ attributes: [String: Any]) -> OSStatus
    /// `SecItemCopyMatching` with `kSecReturnData`.
    func copy(_ query: [String: Any]) -> (status: OSStatus, data: Data?)
    /// `SecItemUpdate`.
    func update(_ query: [String: Any], _ attributes: [String: Any]) -> OSStatus
    /// `SecItemDelete`.
    func delete(_ query: [String: Any]) -> OSStatus
}

/// The real Keychain of this device.
struct SystemKeychainItems: KeychainItems {
    func add(_ attributes: [String: Any]) -> OSStatus {
        SecItemAdd(attributes as CFDictionary, nil)
    }

    func copy(_ query: [String: Any]) -> (status: OSStatus, data: Data?) {
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        return (status, item as? Data)
    }

    func update(_ query: [String: Any], _ attributes: [String: Any]) -> OSStatus {
        SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        SecItemDelete(query as CFDictionary)
    }
}

/// The fake for tests: software keys in memory, with the same rules as the
/// real one. Checked `Sendable`: its one shared state is behind a lock.
public final class MemoryDeviceKeys: DeviceKeys {
    /// The `rawRepresentation` of each key, by account.
    private let keys = OSAllocatedUnfairLock(initialState: [String: Data]())

    private static let logger = Logger(subsystem: "bastion", category: "device-keys")

    public init() {}

    public func makeKey(account: String) throws -> Data {
        let key = P256.Signing.PrivateKey()
        keys.withLock { $0[account] = key.rawRepresentation }
        return key.publicKey.x963Representation
    }

    public func publicKey(account: String) throws -> Data? {
        try key(account)?.publicKey.x963Representation
    }

    public func sign(_ message: Data, account: String) throws -> Data {
        guard let key = try key(account) else { throw DeviceKeysError.noKey(account: account) }
        return try key.signature(for: message).rawRepresentation
    }

    public func promoteKey(from: String, to: String, expecting: Data) throws {
        if let key = try key(from) {
            guard key.publicKey.x963Representation == expecting else { throw DeviceKeysError.noKey(account: from) }
            if from == to { return }
            keys.withLock { keys in
                if let raw = keys.removeValue(forKey: from) { keys[to] = raw }
            }
            return
        }
        // The move happened before a crash: `to` holds the key that was expected.
        let found: Data?
        do {
            found = try publicKey(account: to)
        } catch DeviceKeysError.noKey {
            found = nil
        }
        if found == expecting { return }
        throw DeviceKeysError.noKey(account: from)
    }

    public func removeKey(account: String) throws {
        keys.withLock { $0[account] = nil }
    }

    private func key(_ account: String) throws -> P256.Signing.PrivateKey? {
        guard let raw = keys.withLock({ $0[account] }) else { return nil }
        do {
            return try P256.Signing.PrivateKey(rawRepresentation: raw)
        } catch {
            // The same rule as the real one: a key that cannot be used is no key.
            Self.logger.error("memory device keys: a stored key cannot be used, read as no key: \(String(describing: error), privacy: .public)")
            throw DeviceKeysError.noKey(account: account)
        }
    }
}
