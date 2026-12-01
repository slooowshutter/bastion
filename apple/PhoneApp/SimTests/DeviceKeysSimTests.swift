import CryptoKit
import Foundation
import BastionKit
import Security
import XCTest

/// The real Keychain of the Simulator under `KeychainDeviceKeys` (card A702).
/// `swift test` on a Mac may not touch a Keychain, so these lines are proven
/// only here: the app hosts the test, and its ad hoc signature gives it a
/// Keychain. The steps are those that the checker of A702 listed.
final class DeviceKeysSimTests: XCTestCase {
    private let service = "com.marclamy.bastion.simtests"

    private func item(_ account: String) -> [String: Any]? {
        var out: CFTypeRef?
        let status = SecItemCopyMatching([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ] as CFDictionary, &out)
        guard status == errSecSuccess, let items = out as? [[String: Any]] else { return nil }
        XCTAssertEqual(items.count, 1, "one item for \(account)")
        return items.first
    }

    private func assertNoKey(_ account: String, _ body: () throws -> Void, line: UInt = #line) {
        XCTAssertThrowsError(try body(), line: line) { error in
            XCTAssertEqual(error as? DeviceKeysError, .noKey(account: account), line: line)
        }
    }

    func testTheRealKeychainFollowsTheRulesOfDeviceKeys() throws {
        let keys = KeychainDeviceKeys(service: service)
        let account = "chk", new = "chk.new"
        let message = Data("bastion".utf8)
        try keys.removeKey(account: account)
        try keys.removeKey(account: new)
        XCTAssertNil(try keys.publicKey(account: account))
        assertNoKey(account) { _ = try keys.sign(message, account: account) }

        // A key is made, stored for this device only and usable after the first unlock.
        let first = try keys.makeKey(account: account)
        XCTAssertEqual(first.count, 65)
        XCTAssertEqual(first.first, 0x04)
        let stored = try XCTUnwrap(item(account))
        XCTAssertEqual(stored[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        XCTAssertEqual(stored[kSecAttrSynchronizable as String] as? Bool ?? false, false)
        let kind = (stored[kSecValueData as String] as? Data)?.first
        print("BASTION-SIM stored kind byte: \(kind.map(String.init) ?? "none"); Secure Enclave says available: \(SecureEnclave.isAvailable)")
        XCTAssertEqual(try keys.publicKey(account: account), first)

        // A signature is 64 bytes over SHA-256 of the message, and the public key verifies it.
        let signature = try keys.sign(message, account: account)
        XCTAssertEqual(signature.count, 64)
        let key = try P256.Signing.PublicKey(x963Representation: first)
        XCTAssertTrue(key.isValidSignature(try P256.Signing.ECDSASignature(rawRepresentation: signature), for: message))

        // A second make replaces the key and keeps one item with the same access.
        let second = try keys.makeKey(account: account)
        XCTAssertNotEqual(second, first)
        XCTAssertEqual(try XCTUnwrap(item(account))[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)

        // promoteKey moves the expected key, can run twice, and refuses another key.
        let third = try keys.makeKey(account: new)
        try keys.promoteKey(from: new, to: account, expecting: third)
        XCTAssertEqual(try keys.publicKey(account: account), third)
        XCTAssertNil(try keys.publicKey(account: new))
        XCTAssertEqual(try XCTUnwrap(item(account))[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        try keys.promoteKey(from: new, to: account, expecting: third)
        assertNoKey(new) { try keys.promoteKey(from: new, to: account, expecting: second) }
        let fourth = try keys.makeKey(account: new)
        assertNoKey(new) { try keys.promoteKey(from: new, to: account, expecting: first) }
        XCTAssertEqual(try keys.publicKey(account: new), fourth)
        XCTAssertEqual(try keys.publicKey(account: account), third)
        let again = try keys.sign(message, account: account)
        XCTAssertTrue(try P256.Signing.PublicKey(x963Representation: third)
            .isValidSignature(try P256.Signing.ECDSASignature(rawRepresentation: again), for: message))

        // Remove, and remove again.
        try keys.removeKey(account: account)
        try keys.removeKey(account: new)
        XCTAssertNil(try keys.publicKey(account: account))
        try keys.removeKey(account: account)
        XCTAssertNil(item(account))
    }
}
