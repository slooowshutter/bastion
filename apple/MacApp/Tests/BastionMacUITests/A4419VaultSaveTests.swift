import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private final class VaultHost4419 {
    var ready = true
    var vault = BNVault()
    var reads = 0
    var pending: [@MainActor (DashboardCommands.Answer) -> Void] = []
    let key = BNVaultKey.with {
        $0.keyID = BastionID.make()
        $0.name = "Travel"
        $0.masked = "••••"
        $0.setMs = 1
    }
    var value = String(UUID().uuidString.prefix(8))

    func make() -> VaultFeed {
        VaultFeed(source: .init(hosts: { [self] in
            [.init(id: "a", name: "First", isReady: ready), .init(id: "b", name: "Second", isReady: true)]
        }, current: { "a" }, send: { [self] _, body, done in
            switch body {
            case .listVault:
                reads += 1
                done(.success(.vault(vault)))
            case .readXAccount: done(.success(.xAccount(.init())))
            case .setVaultKey, .changeVaultPool, .removeVaultKey: pending.append(done)
            default:
                Issue.record("Unexpected Vault request")
                done(.failure(.unexpected))
            }
        }))
    }

    func add(_ feed: VaultFeed) {
        feed.add()
        feed.type(key.name, row: VaultFeed.newName, hostID: "a")
        feed.type(value, row: VaultFeed.newValue, hostID: "a")
        feed.saveNew(hostID: "a")
        #expect(feed.facts.savedKeyRow == nil && feed.draft(VaultFeed.newValue).isEmpty)
    }

    func finish(_ answer: DashboardCommands.Answer) throws {
        let reply = try #require(pending.first)
        pending.removeFirst()
        reply(answer)
    }
}

@MainActor @Test func a4419_searchShowsOneAccessibleConfirmationThenClearsIt() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let suite = "a4419-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let owner = VaultHost4419()
    let feed = owner.make()
    let model = SettingsModel(style: StyleModel(defaults: defaults))
    let content = VaultContent(model: model, feed: feed, found: [VaultPageRows.add])
    let root = NSHostingView(rootView: content.frame(width: SettingsMetrics.width).fixedSize(horizontal: false, vertical: true))
    let window = host(root, size: root.fittingSize)
    defer { window.close() }
    @MainActor func confirmations() -> Int {
        root.layoutSubtreeIfNeeded()
        var nodes: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        var count = 0
        while let node = nodes.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            // SwiftUI exposes static text as AXValue on macOS.
            let read: (() -> Any?)? = node.accessibilityValue
            let value = read?()
            if node.accessibilityLabel?() == "Key saved" || value as? String == "Key saved"
                || (value as? NSAttributedString)?.string == "Key saved" { count += 1 }
            nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return count
    }
    try await a923Until("Mounted Vault search") { feed.facts.phase == .shown }
    owner.add(feed)
    #expect(confirmations() == 0)
    try owner.finish(.success(.vault(.with { $0.keys = [owner.key] })))
    #expect(feed.facts.savedKeyRow == VaultPageRows.add)
    let leaked = String(describing: feed.facts).contains(owner.value)
    #expect(!leaked && feed.drafts.isEmpty && owner.reads == 1)
    try await a923Until("One accessible confirmation") { confirmations() == 1 }
    try await a923Until("Confirmation expires") { feed.facts.savedKeyRow == nil && confirmations() == 0 }
}

@MainActor @Test func a4419_replacementRequiresANewerMatchingRowAndClearsOnEdit() throws {
    for valid in [false, true] {
        let owner = VaultHost4419()
        owner.vault.keys = [owner.key]
        let feed = owner.make()
        feed.appeared()
        let id = owner.key.keyID
        feed.replace(id, hostID: "a")
        feed.type(owner.value, row: id, hostID: "a")
        feed.save(id, hostID: "a")
        if valid { owner.vault.keys[0].setMs += 1 }
        try owner.finish(.success(.vault(owner.vault)))
        #expect(feed.facts.savedKeyRow == (valid ? VaultPageRows.key(id) : nil))
        feed.replace(id, hostID: "a")
        #expect(feed.facts.savedKeyRow == nil)
        #expect(owner.reads == 1 && owner.pending.isEmpty)
    }
}

@MainActor @Test func a4419_wrongAmbiguousOrUnmaskedRowsAndRefusalsDoNotConfirm() throws {
    let owner = VaultHost4419()
    var wrong = owner.key
    wrong.name = "Other"
    var malformed = owner.key
    malformed.masked = "invalid"
    var duplicate = owner.key
    duplicate.keyID = BastionID.make()
    for keys in [[], [wrong], [malformed], [owner.key, duplicate], [owner.key, wrong]] {
        let feed = owner.make()
        feed.appeared()
        owner.add(feed)
        try owner.finish(.success(.vault(.with { $0.keys = keys })))
        #expect(feed.facts.savedKeyRow == nil)
    }
    let feed = owner.make()
    feed.appeared()
    owner.add(feed)
    try owner.finish(.failure(DashboardCommandFailure("Refused \(owner.value)")))
    #expect(feed.facts.savedKeyRow == nil && feed.facts.addError == "Refused ••••")
}

@MainActor @Test func a4419_lateSavesNeverFollowAChangedVisitOrCompetingEdit() throws {
    for change in 0...5 {
        let owner = VaultHost4419()
        var earlier = owner.key
        earlier.keyID = BastionID.make()
        earlier.name = "Earlier"
        owner.vault.keys = [earlier]
        let feed = owner.make()
        feed.appeared()
        owner.add(feed)
        switch change {
        case 0: feed.disappeared(); feed.appeared()
        case 1: feed.chooseHost("b"); feed.chooseHost("a")
        case 2: feed.windowWillClose()
        case 3: owner.ready = false; feed.hostsChanged()
        case 4: feed.cancelAdd(); feed.add()
        default: feed.reload()
        }
        try owner.finish(.success(.vault(.with { $0.keys = [earlier, owner.key] })))
        #expect(feed.facts.savedKeyRow == nil)
    }
}

@MainActor @Test func a4419_rejectsEchoedMaterialBeforeInstallingAnAddOrReplacementReply() throws {
    for replacing in [false, true] {
        for field in ["masked", "use", "other"] {
            let owner = VaultHost4419()
            if replacing { owner.vault.keys = [owner.key] }
            let feed = owner.make()
            feed.appeared()
            if replacing {
                feed.replace(owner.key.keyID, hostID: "a")
                feed.type(owner.value, row: owner.key.keyID, hostID: "a")
                feed.save(owner.key.keyID, hostID: "a")
            } else {
                owner.add(feed)
            }
            var reply = BNVault.with { $0.keys = [owner.key] }
            reply.keys[0].setMs += 1
            switch field {
            case "masked": reply.keys[0].masked = owner.value
            case "use": reply.keys[0].use = owner.value
            default:
                reply.keys.append(.with { $0.keyID = BastionID.make(); $0.name = "Other"; $0.masked = owner.value })
            }
            try owner.finish(.success(.vault(reply)))
            let leaked = String(describing: feed.facts).contains(owner.value)
            #expect(!leaked && feed.facts.savedKeyRow == nil)
            #expect(feed.facts.keys.count == (replacing ? 1 : 0))
            #expect(replacing ? feed.facts.row(owner.key.keyID)?.error != nil : feed.facts.addError != nil)
        }
    }
}

@MainActor @Test func a4419_matchesExactUnicodeScalarMaskAndTreatsLegacyRedactionAsUnverified() throws {
    let first = "e\u{301}🧭é"
    let last = "近🗺界é"
    let expected = first + "••••" + last
    for mask in [expected, "••••", "test••••" + last, "é🧭éx••••" + last] {
        let owner = VaultHost4419()
        owner.value = first + owner.value + last
        let feed = owner.make()
        feed.appeared()
        owner.add(feed)
        var key = owner.key
        key.masked = mask
        try owner.finish(.success(.vault(.with { $0.keys = [key] })))
        #expect((feed.facts.savedKeyRow != nil) == (mask == expected))
        #expect(feed.facts.keys.isEmpty == (mask != expected && mask != "••••"))
    }
}

@MainActor @Test func a4419_pendingAddLocksBothInputsAndCannotEraseAnotherDraft() throws {
    let owner = VaultHost4419()
    let otherRow = BNVaultKey.with { $0.keyID = VaultX.keyID; $0.name = "X"; $0.builtin = true }
    owner.vault.keys = [otherRow]
    let feed = owner.make()
    feed.appeared()
    owner.add(feed)
    feed.type("Different", row: VaultFeed.newName, hostID: "a")
    feed.type(UUID().uuidString, row: VaultFeed.newValue, hostID: "a")
    #expect(feed.draft(VaultFeed.newName) == owner.key.name && feed.draft(VaultFeed.newValue).isEmpty)
    feed.cancelAdd()
    feed.add()
    feed.type("Different", row: VaultFeed.newName, hostID: "a")
    #expect(!feed.facts.adding && feed.drafts.isEmpty)
    let other = UUID().uuidString
    feed.type(other, row: VaultX.keyID, hostID: "a")
    try owner.finish(.success(.vault(.with { $0.keys = [otherRow, owner.key] })))
    let retained = feed.draft(VaultX.keyID) == other
    #expect(retained && feed.facts.savedKeyRow == nil)
    feed.add()
    feed.type("Different", row: VaultFeed.newName, hostID: "a")
    #expect(feed.draft(VaultFeed.newName) == "Different")
    feed.cancelAdd()
    #expect(!feed.facts.adding && feed.draft(VaultFeed.newName).isEmpty)
}
