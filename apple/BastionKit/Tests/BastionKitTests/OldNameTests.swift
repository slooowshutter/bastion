import Foundation
import Testing

@testable import BastionKit

// The one move from the old name (OldName.swift).

@Test func oldName_movesTheOldFolderOnlyWhenTheNewOneIsMissing() throws {
    let parent = FileManager.default.temporaryDirectory.appendingPathComponent("old-name-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: parent) }
    let old = parent.appendingPathComponent(OldName.word)
    let new = parent.appendingPathComponent("Bastion")
    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    try Data("records".utf8).write(to: old.appendingPathComponent("hosts.json"))

    #expect(try OldName.moveFolder(to: new))
    #expect(try Data(contentsOf: new.appendingPathComponent("hosts.json")) == Data("records".utf8))
    #expect(!FileManager.default.fileExists(atPath: old.path))
    #expect(try !OldName.moveFolder(to: new), "nothing left to move")

    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    #expect(try !OldName.moveFolder(to: new), "a new folder is never replaced")
    #expect(FileManager.default.fileExists(atPath: old.path))
}

// The sandbox of a builder cannot reach the Keychain: there the test is left out.
@Test(.enabled(if: ProcessInfo.processInfo.environment["BASTION_SANDBOX"] != "1"))
func oldName_movesTheTokensToTheNewService() throws {
    let id = UUID().uuidString
    let old = KeychainTokenStore(service: "\(OldName.prefix).tests.\(id)")
    let newService = "com.marclamy.bastion.tests.\(id)"
    let new = KeychainTokenStore(service: newService)
    defer {
        for host in ["a", "b"] {
            try? old.setToken(nil, forHost: host)
            try? new.setToken(nil, forHost: host)
        }
    }
    try old.setToken("token-a", forHost: "a")
    try old.setToken("token-b", forHost: "b")
    try new.setToken("kept-b", forHost: "b")

    #expect(try OldName.moveKeychainItems(from: "\(OldName.prefix).tests.\(id)", to: newService, dataProtection: false) == 2)
    #expect(try new.token(forHost: "a") == "token-a")
    #expect(try new.token(forHost: "b") == "kept-b", "an item of the new service is kept")
    #expect(try old.token(forHost: "a") == nil)
    #expect(try old.token(forHost: "b") == nil)
    #expect(try OldName.moveKeychainItems(from: "\(OldName.prefix).tests.\(id)", to: newService, dataProtection: false) == 0)
}
