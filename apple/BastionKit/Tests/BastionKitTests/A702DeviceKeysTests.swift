import CryptoKit
import Foundation
import Security
import Testing
import os

@testable import BastionKit

// Acceptance tests of card A702: the device keys (CONTRACTS-7.md 3.1, 3.5).
// No test here touches the Keychain (decision D54): the rules run on
// `MemoryDeviceKeys`, the fake that the tests of other cards use, and on
// `KeychainDeviceKeys` over a Keychain in memory (`KeychainItems`). The
// real Keychain and Secure Enclave are tested in the Simulator (card A718).

private func verifies(_ signature: Data, _ message: Data, _ publicKey: Data) throws -> Bool {
    let key = try P256.Signing.PublicKey(x963Representation: publicKey)
    return key.isValidSignature(try P256.Signing.ECDSASignature(rawRepresentation: signature), for: message)
}

@Test func a702_memoryKeysSign() throws {
    let keys = MemoryDeviceKeys()
    let account = BastionID.make()
    let publicKey = try keys.makeKey(account: account)
    let message = Data("bastion-v2-device-proof".utf8)
    let signature = try keys.sign(message, account: account)
    #expect(signature.count == Limits.p256SignatureBytes)
    #expect(try verifies(signature, message, publicKey))
    #expect(try !verifies(signature, Data("another message".utf8), publicKey))
    #expect(throws: DeviceKeysError.noKey(account: "nobody")) { try keys.sign(message, account: "nobody") }
}

@Test func a702_publicKeyIsX963() throws {
    let keys = MemoryDeviceKeys()
    let account = BastionID.make()
    #expect(try keys.publicKey(account: account) == nil)
    let made = try keys.makeKey(account: account)
    #expect(made.count == Limits.p256PublicKeyBytes)
    #expect(made.first == 0x04, "SEC1 uncompressed: 0x04 ‖ X ‖ Y")
    #expect(try keys.publicKey(account: account) == made)
    // A new key replaces the old one.
    let again = try keys.makeKey(account: account)
    #expect(again != made)
    #expect(try keys.publicKey(account: account) == again)
    try keys.removeKey(account: account)
    #expect(try keys.publicKey(account: account) == nil)
    try keys.removeKey(account: account)  // to remove nothing is no error
}

@Test func a702_promoteKeyReplaces() throws {
    let keys = MemoryDeviceKeys()
    let record = BastionID.make()
    let old = try keys.makeKey(account: record)
    let new = try keys.makeKey(account: "\(record).new")
    try keys.promoteKey(from: "\(record).new", to: record, expecting: new)
    #expect(try keys.publicKey(account: record) == new)
    #expect(try keys.publicKey(account: "\(record).new") == nil)
    #expect(try keys.publicKey(account: record) != old)
    let message = Data("after the move".utf8)
    #expect(try verifies(try keys.sign(message, account: record), message, new))
}

@Test func a702_promoteKeyAfterCrash() throws {
    let keys = MemoryDeviceKeys()
    let record = BastionID.make()
    let new = try keys.makeKey(account: "\(record).new")
    try keys.promoteKey(from: "\(record).new", to: record, expecting: new)
    // The app ended after the move and before pairing.json went: the same step again is a success.
    try keys.promoteKey(from: "\(record).new", to: record, expecting: new)
    #expect(try keys.publicKey(account: record) == new)
    // A key under `to` that is not the one expected, and nothing under `from`: no key to move.
    let other = BastionID.make()
    _ = try keys.makeKey(account: other)
    #expect(throws: DeviceKeysError.noKey(account: "\(other).new")) {
        try keys.promoteKey(from: "\(other).new", to: other, expecting: new)
    }
    #expect(throws: DeviceKeysError.noKey(account: "nobody.new")) { try keys.promoteKey(from: "nobody.new", to: "nobody", expecting: new) }
}

@Test func a702_storedFormRoundTrip() throws {
    let software = P256.Signing.PrivateKey().rawRepresentation
    let enclave = Data((0..<97).map { UInt8($0) })
    for (kind, data) in [(KeychainDeviceKeys.StoredKind.software, software), (.secureEnclave, enclave)] {
        let stored = KeychainDeviceKeys.encode(kind, data)
        #expect(stored.count == data.count + 1, "one kind byte, then the data")
        #expect(stored.first == kind.rawValue)
        let read = try KeychainDeviceKeys.decode(stored)
        #expect(read.kind == kind)
        #expect(read.data == data)
    }
}

@Test func a702_storedFormRefusesWhatItDoesNotKnow() {
    for stored in [Data(), Data([0x7f, 1, 2, 3]), Data([0, 1])] {
        let error = #expect(throws: KeychainError.self) { try KeychainDeviceKeys.decode(stored) }
        #expect(error?.status == errSecDecode, "\(stored as NSData)")
    }
}

// MARK: - The logic of the Keychain type, on a Keychain in memory (D54)

/// One generic password as the fake keeps it: the attributes that the
/// contract names, and the data.
private struct Item: Equatable, Sendable {
    var itemClass: String
    var service: String
    var account: String
    var accessible: String?
    var data: Data
}

/// A Keychain in memory: generic passwords by service and account. A status
/// can be forced for each kind of call, to play a locked phone.
private final class MemoryKeychainItems: KeychainItems {
    private let state = OSAllocatedUnfairLock(initialState: State())

    struct State: Sendable {
        var items: [Item] = []
        var forcedCopy: OSStatus?
        var forcedAdd: OSStatus?
    }

    var items: [Item] { state.withLock { $0.items } }
    func force(copy: OSStatus?) { state.withLock { $0.forcedCopy = copy } }
    func force(add: OSStatus?) { state.withLock { $0.forcedAdd = add } }

    private static func text(_ query: [String: Any], _ key: CFString) -> String? { query[key as String] as? String }

    /// What a query names, read before the lock: a dictionary of `Any` is not `Sendable`.
    private struct Match: Sendable {
        var itemClass: String?
        var service: String?
        var account: String?

        init(_ query: [String: Any]) {
            itemClass = MemoryKeychainItems.text(query, kSecClass)
            service = MemoryKeychainItems.text(query, kSecAttrService)
            account = MemoryKeychainItems.text(query, kSecAttrAccount)
        }

        func holds(_ item: Item) -> Bool {
            (itemClass ?? item.itemClass) == item.itemClass && (service ?? item.service) == item.service && (account ?? item.account) == item.account
        }
    }

    func add(_ attributes: [String: Any]) -> OSStatus {
        guard let itemClass = Self.text(attributes, kSecClass), let service = Self.text(attributes, kSecAttrService),
            let account = Self.text(attributes, kSecAttrAccount), let data = attributes[kSecValueData as String] as? Data
        else { return errSecParam }
        let item = Item(itemClass: itemClass, service: service, account: account, accessible: Self.text(attributes, kSecAttrAccessible), data: data)
        let match = Match(attributes)
        return state.withLock { state in
            if let forced = state.forcedAdd { return forced }
            if state.items.contains(where: match.holds) { return errSecDuplicateItem }
            state.items.append(item)
            return errSecSuccess
        }
    }

    func copy(_ query: [String: Any]) -> (status: OSStatus, data: Data?) {
        let match = Match(query)
        return state.withLock { state in
            if let forced = state.forcedCopy { return (forced, nil) }
            guard let item = state.items.first(where: match.holds) else { return (errSecItemNotFound, nil) }
            return (errSecSuccess, item.data)
        }
    }

    func update(_ query: [String: Any], _ attributes: [String: Any]) -> OSStatus {
        let match = Match(query)
        let data = attributes[kSecValueData as String] as? Data
        let accessible = Self.text(attributes, kSecAttrAccessible)
        return state.withLock { state in
            guard let index = state.items.firstIndex(where: match.holds) else { return errSecItemNotFound }
            if let data { state.items[index].data = data }
            if let accessible { state.items[index].accessible = accessible }
            return errSecSuccess
        }
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        let match = Match(query)
        return state.withLock { state in
            let before = state.items.count
            state.items.removeAll(where: match.holds)
            return state.items.count == before ? errSecItemNotFound : errSecSuccess
        }
    }
}

private struct NoEnclave: Error {}
private let service = "com.marclamy.bastion.test.keys"

/// The Keychain type on the memory Keychain, with no Secure Enclave.
private func softwareKeys(_ items: MemoryKeychainItems) -> KeychainDeviceKeys {
    KeychainDeviceKeys(service: service, items: items, makeEnclaveKey: { throw NoEnclave() })
}

@Test func a702_keychainAttributes() throws {
    let items = MemoryKeychainItems()
    let keys = softwareKeys(items)
    let account = BastionID.make()
    let publicKey = try keys.makeKey(account: account)
    let item = try #require(items.items.first)
    #expect(items.items.count == 1)
    #expect(item.itemClass == kSecClassGenericPassword as String)
    #expect(item.service == service)
    #expect(item.account == account)
    #expect(item.accessible == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String, "usable after the first unlock, on this device only")
    #expect(try keys.publicKey(account: account) == publicKey)
    // A new key under the same account replaces the item.
    let again = try keys.makeKey(account: account)
    #expect(items.items.count == 1)
    #expect(try keys.publicKey(account: account) == again)
    try keys.removeKey(account: account)
    #expect(items.items.isEmpty)
    #expect(try keys.publicKey(account: account) == nil)
    try keys.removeKey(account: account)
}

@Test func a702_keychainSoftwareWhenEnclaveFails() throws {
    let items = MemoryKeychainItems()
    let keys = softwareKeys(items)
    let account = BastionID.make()
    let publicKey = try keys.makeKey(account: account)
    #expect(publicKey.count == Limits.p256PublicKeyBytes && publicKey.first == 0x04)
    let stored = try #require(items.items.first?.data)
    #expect(stored.first == KeychainDeviceKeys.StoredKind.software.rawValue, "kind byte 2")
    #expect(stored.count == 1 + 32, "the raw representation of a software key")
    let raw = try P256.Signing.PrivateKey(rawRepresentation: stored.dropFirst())
    #expect(raw.publicKey.x963Representation == publicKey)
    let message = Data("bastion-v2-device-proof".utf8)
    let signature = try keys.sign(message, account: account)
    #expect(signature.count == Limits.p256SignatureBytes)
    #expect(try verifies(signature, message, publicKey))
}

@Test func a702_keychainPromoteAfterCrash() throws {
    let items = MemoryKeychainItems()
    let keys = softwareKeys(items)
    let record = BastionID.make()
    let old = try keys.makeKey(account: record)
    let new = try keys.makeKey(account: "\(record).new")
    try keys.promoteKey(from: "\(record).new", to: record, expecting: new)
    #expect(try keys.publicKey(account: record) == new)
    #expect(try keys.publicKey(account: record) != old)
    #expect(try keys.publicKey(account: "\(record).new") == nil)
    #expect(items.items.map(\.account) == [record], "one item for the record, none for the request")
    // The same step again after a crash is a success.
    try keys.promoteKey(from: "\(record).new", to: record, expecting: new)
    #expect(try keys.publicKey(account: record) == new)
    let message = Data("after the move".utf8)
    #expect(try verifies(try keys.sign(message, account: record), message, new))
    // Nothing under `from`, and another key under `to`: no key to move.
    #expect(throws: DeviceKeysError.noKey(account: "\(record).new")) {
        try keys.promoteKey(from: "\(record).new", to: record, expecting: old)
    }
}

@Test func a702_keychainStatusIsThrown() throws {
    let items = MemoryKeychainItems()
    let keys = softwareKeys(items)
    let account = BastionID.make()
    _ = try keys.makeKey(account: account)
    items.force(copy: errSecInteractionNotAllowed)
    let error = #expect(throws: KeychainError.self) { try keys.sign(Data("x".utf8), account: account) }
    #expect(error?.status == errSecInteractionNotAllowed, "a locked phone is a status, never noKey")
    let read = #expect(throws: KeychainError.self) { try keys.publicKey(account: account) }
    #expect(read?.status == errSecInteractionNotAllowed)
    items.force(copy: nil)
    items.force(add: errSecNotAvailable)
    let made = #expect(throws: KeychainError.self) { try keys.makeKey(account: BastionID.make()) }
    #expect(made?.status == errSecNotAvailable)
}

@Test func a702_keychainNoKeyIsNoKey() throws {
    let keys = softwareKeys(MemoryKeychainItems())
    #expect(throws: DeviceKeysError.noKey(account: "nobody")) { try keys.sign(Data("x".utf8), account: "nobody") }
    #expect(try keys.publicKey(account: "nobody") == nil)
    #expect(throws: DeviceKeysError.noKey(account: "nobody.new")) {
        try keys.promoteKey(from: "nobody.new", to: "nobody", expecting: Data(repeating: 4, count: 65))
    }
}
