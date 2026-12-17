import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private let mac4666 = "rec-box"

private struct Vault4666: Sendable {
    let listed = Shared(BNVault.with {
        $0.checkedOrder = true
        $0.pools = [.with {
            $0.providerID = "azure"
            $0.endpoint = "https://east.example.test"
            $0.name = "Azure"
            $0.checkedEdits = true
            $0.keys = [
                .with { $0.keyID = BastionID.make(); $0.name = "Café"; $0.setMs = 2; $0.masked = "••••" },
                .with { $0.keyID = "primary"; $0.name = "Main"; $0.setMs = 3; $0.masked = "••••"; $0.builtin = true }
            ]
        }]
        $0.inactivePools = [.with {
            $0.providerID = "azure"
            $0.endpoint = "https://west.example.test"
            $0.name = "Azure"
            $0.checkedEdits = true
            $0.keys = [.with { $0.keyID = BastionID.make(); $0.name = "Old"; $0.setMs = 1; $0.masked = "••••" }]
        }]
    })
    let reads = Shared(0)
    let writes = Shared<[BNChangeVaultPool]>([])
    let reply = Shared<BNCommandResult.OneOf_Result?>(nil)

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .listVault:
            reads.change { $0 += 1 }
            return .vault(listed.value)
        case .readXAccount: return .xAccount(.init())
        case .changeVaultPool(let change):
            writes.change { $0.append(change) }
            return reply.value
        default: return nil
        }
    }

    @MainActor func run(
        reviewed: Bool = true, _ test: @MainActor (AppModel, VaultFeed) async throws -> Void
    ) async throws {
        let snapshot = BNHostSnapshot.with { $0.supportsReviewedVaultEdits = reviewed }
        try await withFixApp(snapshot: snapshot, answer: { self.answer($0) }) { app, _ in
            try await a35Until("the verified Vault host snapshot") { app.hosts[mac4666]?.state.epoch != nil }
            let feed = VaultFeed(source: .app(app))
            feed.appeared()
            defer { feed.disappeared() }
            try await a35Until("the live priority list") { feed.facts.poolEnabled }
            try await test(app, feed)
        }
    }
}

@MainActor @Test func a4666_mountedSavesAndRemovalsSendTheExactMaskedPoolToThePinnedMac() async throws {
    let fixture = Vault4666()
    try await fixture.run { app, feed in
        #expect(app.hosts[mac4666]?.record.firstHostID == "host-box")
        let application: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = application.perform(set, with: NSNumber(value: true), with: key)
        defer { _ = application.perform(set, with: NSNumber(value: previous), with: key) }

        let rows = VaultPools(feed: feed, hostID: mac4666, tokens: Theme.defaultStyle)
        let root = NSHostingView(rootView: rows.frame(width: VaultMetrics.fieldWidth * 2).fixedSize(horizontal: false, vertical: true))
        let window = host(root, size: root.fittingSize)
        defer { window.close() }
        @MainActor func button(_ label: String) -> AnyObject? {
            root.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [root]
            var seen = Set<ObjectIdentifier>()
            while let node = stack.popLast() {
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                if node.accessibilityRole?() == NSAccessibility.Role.button, node.accessibilityLabel?() == label { return node }
                stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        var current = fixture.listed.value
        let cases: [(VaultPoolEdit.Mode, Int)] = [(.add, 0), (.rename, 0), (.replace, 0), (.rename, 1), (.remove, 0), (.removeInactive, 0)]
        for (index, operation) in cases.enumerated() {
            let (mode, position) = operation
            let pool = mode == .removeInactive ? current.inactivePools[0] : current.pools[0]
            let id = mode == .add ? "" : pool.keys[position].keyID
            feed.poolEditAction(mode, keyID: id, in: pool, hostID: mac4666, shown: feed.facts)()
            let edit = try #require(feed.facts.poolEdit)
            let label = edit.needsName ? "New \(index)" : edit.name
            let value = edit.needsValue ? BastionID.make() : ""
            if edit.needsName { feed.typePool(label, secure: false, edit: edit) }
            if edit.needsValue { feed.typePool(value, secure: true, edit: edit) }
            var wanted = BNReviewedVaultEdit()
            wanted.expected = pool
            switch mode {
            case .remove:
                wanted.removeID = id
                current.pools[0].keys.remove(at: position)
            case .removeInactive:
                wanted.removeInactiveID = id
                current.inactivePools = []
            case .add, .rename, .replace:
                wanted.save = .with { $0.keyID = id; $0.value = value; $0.name = label }
                if mode == .rename {
                    current.pools[0].keys[position].name = label
                } else {
                    var key = mode == .add ? BNVaultKey.with { $0.keyID = BastionID.make() } : pool.keys[position]
                    key.name = label
                    key.masked = String(value.prefix(4)) + "••••" + String(value.suffix(4))
                    key.setMs = Int64(index + 4)
                    if mode == .add { current.pools[0].keys.append(key) }
                    else { current.pools[0].keys[position] = key }
                }
            }
            fixture.reply.value = .vault(current)
            let title = mode == .remove || mode == .removeInactive ? "Remove" : "Save"
            try await a923Until("a ready Vault confirmation") { button(title)?.isAccessibilityEnabled?() == true }
            try #require(button(title)?.accessibilityPerformPress?() == true)
            try await a35Until("one reviewed action") { fixture.writes.value.count > index && feed.facts.poolBusy == nil }
            let change = try #require(fixture.writes.value.last)
            let exact = try change.reviewedEdit.serializedData() == wanted.serializedData()
            #expect(exact)
            #expect(change.providerID == pool.providerID && change.endpoint == pool.endpoint)
            #expect(feed.facts.poolErrors.isEmpty && feed.facts.poolEdit == nil && feed.drafts.isEmpty)
            #expect(feed.facts.pools == current.pools && feed.facts.inactivePools == current.inactivePools)
            feed.savePoolEdit(edit)
            #expect(fixture.writes.value.count == index + 1 && fixture.reads.value == 1)
        }
        #expect(!window.isVisible)
    }
}

@MainActor @Test func a4666_lossOfReviewSupportRetiresSecureFieldsBeforeDispatchAndNeverDowngrades() async throws {
    let fixture = Vault4666()
    try await fixture.run { app, feed in
        var pool = try #require(feed.facts.pools.first)
        let add = feed.poolEditAction(.add, in: pool, hostID: mac4666, shown: feed.facts)
        pool.keys[0].name = "Cafe\u{301}"
        feed.editPool(.add, in: pool, hostID: mac4666)
        #expect(feed.facts.poolEdit == nil)
        add()
        let edit = try #require(feed.facts.poolEdit)
        feed.typePool("Another", secure: false, edit: edit)
        feed.typePool(BastionID.make(), secure: true, edit: edit)
        #expect(feed.canSavePoolEdit(edit))
        app.hosts[mac4666]?.work.supportsReviewedVaultEdits = false
        feed.savePoolEdit(edit)
        feed.hostsChanged()
        add()
        #expect(feed.facts.phase == .notConnected && feed.drafts.isEmpty && feed.facts.poolEdit == nil)
        app.hosts[mac4666]?.work.supportsReviewedVaultEdits = true
        feed.hostsChanged()
        try await a35Until("fresh Vault after review support returns") { feed.facts.poolEnabled }
        add()
        feed.savePoolEdit(edit)
        #expect(feed.facts.poolEdit == nil && fixture.writes.value.isEmpty)
    }
}

@MainActor @Test func a4666_refusedReplacementRedactsItsValueAndRefreshesWithoutRetry() async throws {
    let fixture = Vault4666()
    try await fixture.run { _, feed in
        let pool = try #require(feed.facts.pools.first)
        let open = feed.poolEditAction(.replace, keyID: pool.keys[0].keyID, in: pool, hostID: mac4666, shown: feed.facts)
        open()
        let edit = try #require(feed.facts.poolEdit)
        let value = BastionID.make()
        feed.typePool(value, secure: true, edit: edit)
        fixture.listed.change { $0.pools[0].keys[1].setMs += 1 }
        fixture.reply.value = .error(.with { $0.code = .failedPrecondition; $0.message = "Rejected \(value)" })
        feed.savePoolEdit(edit)
        try await a35Until("only a fresh masked list after refusal") { fixture.reads.value == 2 && feed.facts.poolEnabled }
        open()
        feed.savePoolEdit(edit)
        #expect(feed.facts.pools == fixture.listed.value.pools && feed.facts.poolEdit == nil)
        #expect(feed.facts.poolErrors[pool.statusID] == "Rejected ••••")
        #expect(fixture.writes.value.count == 1 && feed.drafts.isEmpty)
    }
}

@MainActor @Test func a4666_anOriginalLegacyHostKeepsItsOldCheckedEditButAnUpgradeRetiresIt() async throws {
    let fixture = Vault4666()
    try await fixture.run(reviewed: false) { app, feed in
        let pool = try #require(feed.facts.pools.first)
        let open = feed.poolEditAction(.rename, keyID: pool.keys[0].keyID, in: pool, hostID: mac4666, shown: feed.facts)
        open()
        let edit = try #require(feed.facts.poolEdit)
        feed.typePool("Changed", secure: false, edit: edit)
        fixture.listed.change { $0.pools[0].keys[0].name = "Changed" }
        fixture.reply.value = .vault(fixture.listed.value)
        feed.savePoolEdit(edit)
        try await a35Until("old host confirmed") { fixture.writes.value.count == 1 && feed.facts.poolEnabled }
        guard case .checked(let legacy) = fixture.writes.value.first?.action else {
            Issue.record("The original host did not receive its existing checked action")
            return
        }
        #expect(legacy.previousName == pool.keys[0].name && legacy.save.name == "Changed")
        let newPool = try #require(feed.facts.pools.first)
        feed.editPool(.remove, keyID: newPool.keys[0].keyID, in: newPool, hostID: mac4666)
        let removal = try #require(feed.facts.poolEdit)
        app.hosts[mac4666]?.work.supportsReviewedVaultEdits = true
        feed.savePoolEdit(removal)
        #expect(feed.facts.phase == .notConnected && fixture.writes.value.count == 1)
    }
}

@MainActor @Test(arguments: [false, true])
func a4666_queuedEditRejectsAChangedCapabilityOrPin(_ changePin: Bool) async throws {
    let fixture = Vault4666()
    try await fixture.run { app, feed in
        let pool = try #require(feed.facts.pools.first)
        feed.editPool(.remove, keyID: pool.keys[0].keyID, in: pool, hostID: mac4666)
        feed.savePoolEdit(try #require(feed.facts.poolEdit))
        #expect(feed.facts.poolBusy != nil)
        if changePin { app.hosts[mac4666]?.record.firstHostID = BastionID.make() }
        else { app.hosts[mac4666]?.work.supportsReviewedVaultEdits = false }
        try await a35Until("the queued edit was discarded") { feed.facts.phase == .notConnected }
        #expect(fixture.writes.value.isEmpty && feed.facts.pools.isEmpty)
    }
}

@MainActor @Test func a4666_aReplyCannotConfirmAnEditAfterTheCapabilityDisappears() async throws {
    let fixture = Vault4666()
    try await fixture.run { app, feed in
        let original = try #require(app.hosts[mac4666])
        let local = A923Host()
        await local.set { fixture.answer($0) }
        await local.hold { if case .changeVaultPool = $0.body { true } else { false } }
        let socket = try await a923Connect(local)
        defer { app.hosts[mac4666] = original }
        var machine = original
        machine.connection = socket
        machine.record.endpoint = .local(socketPath: "fixture")
        machine.record.firstHostID = nil
        machine.welcomeHostID = ""
        app.hosts[mac4666] = machine
        feed.hostsChanged()
        do {
            try await a35Until("the new local listing") { feed.facts.poolEnabled && fixture.reads.value == 2 }
            let pool = try #require(feed.facts.inactivePools.first)
            feed.editPool(.removeInactive, keyID: pool.keys[0].keyID, in: pool, hostID: mac4666)
            feed.savePoolEdit(try #require(feed.facts.poolEdit))
            try await a35Until("a reviewed edit waiting on the host") {
                await local.commands.contains { if case .reviewedEdit = $0.command.changeVaultPool.action { true } else { false } }
            }
            var reply = fixture.listed.value
            reply.inactivePools = []
            fixture.reply.value = .vault(reply)
            app.hosts[mac4666]?.work.supportsReviewedVaultEdits = false
            await local.release()
            try await a35Until("the answer was discarded") { feed.facts.phase == .notConnected }
            #expect(fixture.writes.value.count == 1 && feed.facts.poolBusy == nil && feed.facts.pools.isEmpty)
        } catch {
            await socket.stop()
            throw error
        }
        await socket.stop()
    }
}
