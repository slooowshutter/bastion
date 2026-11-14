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
        notBuilt("A702")
    }

    public func makeKey(account: String) throws -> Data {
        notBuilt("A702")
    }

    public func publicKey(account: String) throws -> Data? {
        notBuilt("A702")
    }

    public func sign(_ message: Data, account: String) throws -> Data {
        notBuilt("A702")
    }

    public func promoteKey(from: String, to: String, expecting: Data) throws {
        notBuilt("A702")
    }

    public func removeKey(account: String) throws {
        notBuilt("A702")
    }

    /// The stored form: the kind byte, then `data`.
    static func encode(_ kind: StoredKind, _ data: Data) -> Data {
        notBuilt("A702")
    }

    /// Reads the stored form. An empty value or an unknown kind byte throws
    /// `KeychainError` with the status `errSecDecode`.
    static func decode(_ stored: Data) throws -> (kind: StoredKind, data: Data) {
        notBuilt("A702")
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
        notBuilt("A702")
    }

    func copy(_ query: [String: Any]) -> (status: OSStatus, data: Data?) {
        notBuilt("A702")
    }

    func update(_ query: [String: Any], _ attributes: [String: Any]) -> OSStatus {
        notBuilt("A702")
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        notBuilt("A702")
    }
}

/// The fake for tests: software keys in memory, with the same rules as the
/// real one. Checked `Sendable`: its one shared state is behind a lock.
public final class MemoryDeviceKeys: DeviceKeys {
    /// The `rawRepresentation` of each key, by account.
    private let keys = OSAllocatedUnfairLock(initialState: [String: Data]())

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
        let moved = keys.withLock { keys -> Bool in
            guard let raw = keys.removeValue(forKey: from) else { return false }
            keys[to] = raw
            return true
        }
        if moved { return }
        // The move happened before a crash: `to` holds the key that was expected.
        if try publicKey(account: to) == expecting { return }
        throw DeviceKeysError.noKey(account: from)
    }

    public func removeKey(account: String) throws {
        keys.withLock { $0[account] = nil }
    }

    private func key(_ account: String) throws -> P256.Signing.PrivateKey? {
        guard let raw = keys.withLock({ $0[account] }) else { return nil }
        return try P256.Signing.PrivateKey(rawRepresentation: raw)
    }
}
