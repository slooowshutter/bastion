import CryptoKit
import Foundation
import Security
import Testing
import os

@testable import BastionKit

// Extra tests of card A702: the branches of `KeychainDeviceKeys` that the
// acceptance tests do not reach. No test touches the Keychain or the Secure
// Enclave (D54): a Keychain in memory with statuses that a test can force.

/// A Keychain in memory, by account, that records each query and can force
/// the status of each kind of call.
private final class ScriptedItems: KeychainItems {
    struct State: Sendable {
        var items: [String: Data] = [:]
        var accessible: [String: String] = [:]
        var forcedAdd: OSStatus?
        var forcedCopy: OSStatus?
        var forcedUpdate: OSStatus?
        var forcedDelete: OSStatus?
        /// `copy` answers success with no data.
        var copyGivesNoData = false
        var copyQueries: [CopyQuery] = []
        /// The keys of the dictionaries of each add and each update.
        var addKeys: [Set<String>] = []
        var updateKeys: [Set<String>] = []
        /// For each query of any call: whether it asks for the data protection Keychain.
        var dataProtection: [Bool] = []
    }

    struct CopyQuery: Sendable, Equatable {
        var returnsData: Bool
        var limitOne: Bool
    }

    let state = OSAllocatedUnfairLock(initialState: State())

    private static func account(_ query: [String: Any]) -> String {
        query[kSecAttrAccount as String] as? String ?? ""
    }

    private static func dataProtection(_ query: [String: Any]) -> Bool {
        query[kSecUseDataProtectionKeychain as String] as? Bool == true
    }

    func add(_ attributes: [String: Any]) -> OSStatus {
        let account = Self.account(attributes)
        let data = attributes[kSecValueData as String] as? Data
        let accessible = attributes[kSecAttrAccessible as String] as? String
        let keys = Set(attributes.keys)
        let protected = Self.dataProtection(attributes)
        return state.withLock { state in
            state.addKeys.append(keys)
            state.dataProtection.append(protected)
            if let forced = state.forcedAdd { return forced }
            if state.items[account] != nil { return errSecDuplicateItem }
            state.items[account] = data
            state.accessible[account] = accessible
            return errSecSuccess
        }
    }

    func copy(_ query: [String: Any]) -> (status: OSStatus, data: Data?) {
        let account = Self.account(query)
        let asked = CopyQuery(
            returnsData: query[kSecReturnData as String] as? Bool == true,
            limitOne: (query[kSecMatchLimit as String] as? String) == (kSecMatchLimitOne as String))
        let protected = Self.dataProtection(query)
        return state.withLock { state in
            state.copyQueries.append(asked)
            state.dataProtection.append(protected)
            if let forced = state.forcedCopy { return (forced, nil) }
            guard let data = state.items[account] else { return (errSecItemNotFound, nil) }
            return (errSecSuccess, state.copyGivesNoData ? nil : data)
        }
    }

    func update(_ query: [String: Any], _ attributes: [String: Any]) -> OSStatus {
        let account = Self.account(query)
        let data = attributes[kSecValueData as String] as? Data
        let accessible = attributes[kSecAttrAccessible as String] as? String
        let keys = Set(attributes.keys)
        let protected = Self.dataProtection(query)
        return state.withLock { state in
            state.updateKeys.append(keys)
            state.dataProtection.append(protected)
            if let forced = state.forcedUpdate { return forced }
            guard state.items[account] != nil else { return errSecItemNotFound }
            state.items[account] = data
            state.accessible[account] = accessible
            return errSecSuccess
        }
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        let account = Self.account(query)
        let protected = Self.dataProtection(query)
        return state.withLock { state in
            state.dataProtection.append(protected)
            if let forced = state.forcedDelete { return forced }
            return state.items.removeValue(forKey: account) == nil ? errSecItemNotFound : errSecSuccess
        }
    }
}

private struct NoEnclave: Error {}

private func keys(_ items: ScriptedItems) -> KeychainDeviceKeys {
    KeychainDeviceKeys(service: "com.marclamy.bastion.test.extra", items: items, makeEnclaveKey: { throw NoEnclave() })
}

@Test func a702_extraKindBytesAtTheirLimits() throws {
    // 1 and 2 are the two kinds; 0 and 3 are one past each end.
    #expect(try KeychainDeviceKeys.decode(Data([1])).kind == .secureEnclave)
    #expect(try KeychainDeviceKeys.decode(Data([2, 9])).kind == .software)
    #expect(try KeychainDeviceKeys.decode(Data([2])).data.isEmpty, "a kind byte alone is an empty key")
    for byte: UInt8 in [0, 3, 0xff] {
        let error = #expect(throws: KeychainError.self) { try KeychainDeviceKeys.decode(Data([byte, 1])) }
        #expect(error?.status == errSecDecode)
    }
}

@Test func a702_extraDecodeOfASlice() throws {
    // A slice keeps its indices: the kind byte is its first byte, not index 0.
    let whole = Data([9, 2, 7, 8])
    let read = try KeychainDeviceKeys.decode(whole.dropFirst())
    #expect(read.kind == .software)
    #expect(read.data == Data([7, 8]))
}

@Test func a702_extraReadAsksForOneItemWithData() throws {
    let items = ScriptedItems()
    _ = try keys(items).publicKey(account: "a")
    #expect(items.state.withLock { $0.copyQueries } == [.init(returnsData: true, limitOne: true)])
}

@Test func a702_extraReplaceKeepsTheAccessClass() throws {
    let items = ScriptedItems()
    let keys = keys(items)
    _ = try keys.makeKey(account: "a")
    _ = try keys.makeKey(account: "a")  // a duplicate: the update path
    #expect(items.state.withLock { $0.accessible["a"] } == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
}

@Test func a702_extraUpdateStatusIsThrown() throws {
    let items = ScriptedItems()
    let keys = keys(items)
    let first = try keys.makeKey(account: "a")
    items.state.withLock { $0.forcedUpdate = errSecInteractionNotAllowed }
    let error = #expect(throws: KeychainError.self) { try keys.makeKey(account: "a") }
    #expect(error?.status == errSecInteractionNotAllowed)
    #expect(try keys.publicKey(account: "a") == first, "the old key stays")
}

@Test func a702_extraDeleteStatusIsThrown() throws {
    let items = ScriptedItems()
    let keys = keys(items)
    _ = try keys.makeKey(account: "a")
    items.state.withLock { $0.forcedDelete = errSecInteractionNotAllowed }
    let error = #expect(throws: KeychainError.self) { try keys.removeKey(account: "a") }
    #expect(error?.status == errSecInteractionNotAllowed)
}

@Test func a702_extraSuccessWithNoDataIsAnError() throws {
    let items = ScriptedItems()
    let keys = keys(items)
    _ = try keys.makeKey(account: "a")
    items.state.withLock { $0.copyGivesNoData = true }
    let error = #expect(throws: KeychainError.self) { try keys.publicKey(account: "a") }
    #expect(error?.status == errSecDecode)
}

/// Stored forms that are there but cannot be used (3.5, decision 1 of the lead).
private let unusable: [Data] = [
    Data(),  // empty
    Data([0, 1, 2]),  // one kind byte before the first
    Data([3, 1, 2]),  // one kind byte past the last
    Data([2]),  // a software kind with no key
    Data([2, 1, 2, 3]),  // a software kind, cut
    Data([2] + [UInt8](repeating: 0xff, count: 32)),  // 32 bytes, not a scalar of the curve
    Data([1]),  // a Secure Enclave kind with no blob
]

@Test func a702_extraStoredFormThatIsNotAKeyIsNoKey() throws {
    for stored in unusable {
        let items = ScriptedItems()
        let keys = keys(items)
        items.state.withLock { $0.items["bad"] = stored }
        #expect(throws: DeviceKeysError.noKey(account: "bad"), "\(stored as NSData)") { try keys.publicKey(account: "bad") }
        #expect(throws: DeviceKeysError.noKey(account: "bad"), "\(stored as NSData)") { try keys.sign(Data("x".utf8), account: "bad") }
        // Nothing is moved or removed.
        let target = try keys.makeKey(account: "r")
        #expect(throws: DeviceKeysError.noKey(account: "bad")) { try keys.promoteKey(from: "bad", to: "r", expecting: target) }
        #expect(try keys.publicKey(account: "r") == target)
        #expect(items.state.withLock { $0.items["bad"] } == stored)
    }
}

@Test func a702_extraPromoteRecoveryOverAnUnusableKey() throws {
    // Nothing under `from`, and a `to` that cannot be used: no key to move.
    for stored in unusable {
        let items = ScriptedItems()
        let keys = keys(items)
        items.state.withLock { $0.items["r"] = stored }
        #expect(throws: DeviceKeysError.noKey(account: "r.new")) {
            try keys.promoteKey(from: "r.new", to: "r", expecting: Data(repeating: 4, count: Limits.p256PublicKeyBytes))
        }
    }
}

@Test func a702_extraLockedIsNeverNoKey() throws {
    // An unusable item behind a lock: the lock wins, it is a status.
    let items = ScriptedItems()
    let keys = keys(items)
    items.state.withLock {
        $0.items["bad"] = Data([7])
        $0.forcedCopy = errSecInteractionNotAllowed
    }
    let read = #expect(throws: KeychainError.self) { try keys.publicKey(account: "bad") }
    #expect(read?.status == errSecInteractionNotAllowed)
    let signed = #expect(throws: KeychainError.self) { try keys.sign(Data("x".utf8), account: "bad") }
    #expect(signed?.status == errSecInteractionNotAllowed)
}

@Test func a702_extraPromoteToItself() throws {
    let items = ScriptedItems()
    let keys = keys(items)
    let key = try keys.makeKey(account: "r")
    try keys.promoteKey(from: "r", to: "r", expecting: key)
    #expect(try keys.publicKey(account: "r") == key)
    #expect(items.state.withLock { $0.items.keys.sorted() } == ["r"])
    let memory = MemoryDeviceKeys()
    let kept = try memory.makeKey(account: "r")
    try memory.promoteKey(from: "r", to: "r", expecting: kept)
    #expect(try memory.publicKey(account: "r") == kept)
}

@Test func a702_extraPromoteOnlyTheExpectedKey() throws {
    // `from` holds a key that the host did not allow: nothing changes.
    let items = ScriptedItems()
    let keys = keys(items)
    let old = try keys.makeKey(account: "r")
    let new = try keys.makeKey(account: "r.new")
    let allowed = try keys.makeKey(account: "other")
    #expect(throws: DeviceKeysError.noKey(account: "r.new")) { try keys.promoteKey(from: "r.new", to: "r", expecting: allowed) }
    #expect(try keys.publicKey(account: "r") == old)
    #expect(try keys.publicKey(account: "r.new") == new)
    // The same with `from == to`.
    #expect(throws: DeviceKeysError.noKey(account: "r")) { try keys.promoteKey(from: "r", to: "r", expecting: new) }
    #expect(try keys.publicKey(account: "r") == old)

    let memory = MemoryDeviceKeys()
    let memoryOld = try memory.makeKey(account: "r")
    let memoryNew = try memory.makeKey(account: "r.new")
    #expect(throws: DeviceKeysError.noKey(account: "r.new")) { try memory.promoteKey(from: "r.new", to: "r", expecting: memoryOld) }
    #expect(try memory.publicKey(account: "r") == memoryOld)
    #expect(try memory.publicKey(account: "r.new") == memoryNew)
    #expect(throws: DeviceKeysError.noKey(account: "r")) { try memory.promoteKey(from: "r", to: "r", expecting: memoryNew) }
    #expect(try memory.publicKey(account: "r") == memoryOld)
}

@Test func a702_extraAddAttributesAreExactly() throws {
    let items = ScriptedItems()
    let keys = keys(items)
    _ = try keys.makeKey(account: "a")
    _ = try keys.makeKey(account: "a")  // a duplicate: the update path
    let query = Set([kSecClass, kSecAttrService, kSecAttrAccount, kSecUseDataProtectionKeychain].map { $0 as String })
    let stored: Set<String> = [kSecValueData as String, kSecAttrAccessible as String]
    // Nothing more: no `kSecAttrSynchronizable`, no access group.
    #expect(items.state.withLock { $0.addKeys } == [query.union(stored), query.union(stored)])
    #expect(items.state.withLock { $0.updateKeys } == [stored])
}

@Test func a702_extraEveryQueryUsesDataProtection() throws {
    let items = ScriptedItems()
    let keys = keys(items)
    let first = try keys.makeKey(account: "r")
    _ = try keys.makeKey(account: "r")
    let new = try keys.makeKey(account: "r.new")
    _ = try keys.sign(Data("x".utf8), account: "r")
    try keys.promoteKey(from: "r.new", to: "r", expecting: new)
    try keys.removeKey(account: "r")
    #expect(throws: DeviceKeysError.noKey(account: "r.new")) { try keys.promoteKey(from: "r.new", to: "r", expecting: first) }
    let seen = items.state.withLock { $0.dataProtection }
    #expect(seen.count > 8)
    #expect(seen.allSatisfy { $0 })
}

@Test func a702_extraTriesTheEnclaveFirst() throws {
    let calls = OSAllocatedUnfairLock(initialState: 0)
    let items = ScriptedItems()
    let keys = KeychainDeviceKeys(service: "com.marclamy.bastion.test.extra", items: items) {
        calls.withLock { $0 += 1 }
        throw NoEnclave()
    }
    _ = try keys.makeKey(account: "a")
    #expect(calls.withLock { $0 } == 1)
    _ = try keys.makeKey(account: "b")
    #expect(calls.withLock { $0 } == 2)
}

@Test func a702_extraEnclavePath() throws {
    // CryptoKit's Secure Enclave, with no Keychain call: the items are in memory.
    // A Mac with no Secure Enclave that works (or a test binary that may not use it)
    // has nothing to prove here.
    do {
        _ = try KeychainDeviceKeys.makeEnclaveKey()
    } catch {
        return
    }
    let items = ScriptedItems()
    let keys = KeychainDeviceKeys(service: "com.marclamy.bastion.test.extra", items: items, makeEnclaveKey: KeychainDeviceKeys.makeEnclaveKey)
    let made = try keys.makeKey(account: "a")
    #expect(made.count == Limits.p256PublicKeyBytes && made.first == 0x04)
    #expect(items.state.withLock { $0.items["a"]?.first } == KeychainDeviceKeys.StoredKind.secureEnclave.rawValue)
    #expect(try keys.publicKey(account: "a") == made)
    let message = Data("bastion-v2-device-proof".utf8)
    let signature = try keys.sign(message, account: "a")
    #expect(signature.count == Limits.p256SignatureBytes)
    let key = try P256.Signing.PublicKey(x963Representation: made)
    #expect(key.isValidSignature(try P256.Signing.ECDSASignature(rawRepresentation: signature), for: message))
}

@Test func a702_extraPromoteToAnEmptyAccount() throws {
    let items = ScriptedItems()
    let keys = keys(items)
    let new = try keys.makeKey(account: "r.new")
    try keys.promoteKey(from: "r.new", to: "r", expecting: new)
    #expect(try keys.publicKey(account: "r") == new)
    #expect(items.state.withLock { $0.items.keys.sorted() } == ["r"])
}

@Test func a702_extraPromoteCrashBeforeDelete() throws {
    // The write under `to` passed and the delete of `from` failed: an error,
    // and the next run (the delete works again) finishes the move.
    let items = ScriptedItems()
    let keys = keys(items)
    _ = try keys.makeKey(account: "r")
    let new = try keys.makeKey(account: "r.new")
    items.state.withLock { $0.forcedDelete = errSecIO }
    let error = #expect(throws: KeychainError.self) { try keys.promoteKey(from: "r.new", to: "r", expecting: new) }
    #expect(error?.status == errSecIO)
    #expect(try keys.publicKey(account: "r") == new)
    items.state.withLock { $0.forcedDelete = nil }
    try keys.promoteKey(from: "r.new", to: "r", expecting: new)
    #expect(try keys.publicKey(account: "r.new") == nil)
    #expect(try keys.publicKey(account: "r") == new)
}

@Test func a702_extraPromoteLockedIsAStatus() throws {
    let items = ScriptedItems()
    let keys = keys(items)
    let new = try keys.makeKey(account: "r.new")
    items.state.withLock { $0.forcedCopy = errSecInteractionNotAllowed }
    let error = #expect(throws: KeychainError.self) { try keys.promoteKey(from: "r.new", to: "r", expecting: new) }
    #expect(error?.status == errSecInteractionNotAllowed, "a locked phone is never noKey")
}

@Test func a702_extraPromoteWriteFailsKeepsFrom() throws {
    let items = ScriptedItems()
    let keys = keys(items)
    _ = try keys.makeKey(account: "r")
    let new = try keys.makeKey(account: "r.new")
    items.state.withLock { $0.forcedUpdate = errSecNotAvailable }
    let error = #expect(throws: KeychainError.self) { try keys.promoteKey(from: "r.new", to: "r", expecting: new) }
    #expect(error?.status == errSecNotAvailable)
    #expect(try keys.publicKey(account: "r.new") == new, "the new key is not lost")
}

@Test func a702_extraKeychainErrorTextHasNoKey() throws {
    // The error text names the status only.
    #expect(String(describing: KeychainError(status: errSecDecode)) == "the Keychain answered with status \(errSecDecode)")
}
