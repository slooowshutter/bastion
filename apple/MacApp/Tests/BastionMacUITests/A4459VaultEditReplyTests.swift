import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class Host4459 {
    var vault = BNVault()
    var answer: DashboardCommands.Answer = .failure(.unexpected)
    var edits = 0
    var reads = 0

    init(checked: Bool) {
        func backup(_ label: String) -> BNVaultKey {
            .with {
                $0.keyID = checked ? BastionID.make() : label
                $0.name = label
                $0.setMs = checked ? 3 : 0
                $0.masked = "••••"
            }
        }
        vault.pools = [.with {
            $0.checkedEdits = checked
            $0.providerID = "azure"
            $0.endpoint = "https://east.example.com"
            $0.name = "Microsoft Azure"
            $0.keys = [backup("City"), backup("Work"), .with {
                $0.keyID = "primary"
                $0.builtin = true
                $0.name = "Home"
                $0.masked = "••••"
                $0.setMs = 7
            }]
        }]
        var inactive = vault.pools[0]
        inactive.endpoint = "https://west.example.com"
        inactive.keys = [backup("Work"), backup("Guest")]
        vault.inactivePools = [inactive]
    }

    func open() -> VaultFeed {
        let feed = VaultFeed(source: .init(
            hosts: { [.init(id: "one", name: "First", isReady: true)] }, current: { "one" },
            send: { [self] _, command, done in
                switch command {
                case .listVault:
                    reads += 1
                    done(.success(.vault(vault)))
                case .readXAccount: done(.success(.xAccount(.init())))
                case .changeVaultPool(let change):
                    edits += 1
                    #expect((change.checked.action != nil) == vault.pools[0].checkedEdits)
                    done(answer)
                default:
                    Issue.record("Unexpected read")
                    done(.failure(.unexpected))
                }
            }))
        feed.appeared()
        return feed
    }

    func edit(_ mode: VaultPoolEdit.Mode, on feed: VaultFeed, label: String = "Café", index: Int = 1) throws {
        let list = mode == .removeInactive ? vault.inactivePools[0] : vault.pools[0]
        feed.editPool(mode, keyID: list.keys[index].keyID, in: list, hostID: "one")
        let edit = try #require(feed.facts.poolEdit)
        if mode == .rename { feed.typePool(label, secure: false, edit: edit) }
        feed.savePoolEdit(edit)
    }
}

@MainActor @Test(arguments: [true, false])
func a4459_checkedAndLegacyEditsKeepOtherRowsAndOrder(_ checked: Bool) throws {
    let host = Host4459(checked: checked)
    for mode in [VaultPoolEdit.Mode.rename, .remove, .removeInactive] {
        let feed = host.open()
        var expected = host.vault
        switch mode {
        case .rename: expected.pools[0].keys[1].name = "Café"
        case .remove: expected.pools[0].keys.remove(at: 1)
        case .removeInactive: expected.inactivePools[0].keys.remove(at: 1)
        default: Issue.record("Unexpected mode")
        }
        host.answer = .success(.vault(expected))
        try host.edit(mode, on: feed)
        #expect(feed.facts.pools == expected.pools && feed.facts.inactivePools == expected.inactivePools)
        #expect(feed.facts.poolErrors.isEmpty && feed.facts.poolEdit == nil && feed.drafts.isEmpty)
    }
    host.vault.inactivePools[0].keys.removeFirst()
    let feed = host.open()
    var expected = host.vault
    expected.inactivePools = []
    host.answer = .success(.vault(expected))
    try host.edit(.removeInactive, on: feed, index: 0)
    #expect(feed.facts.inactivePools.isEmpty && feed.facts.poolErrors.isEmpty)
    #expect(host.reads == 4 && host.edits == 4)
}

@MainActor @Test(arguments: [true, false])
func a4459_staleAliasedOrUnrelatedEditsCannotPublishOrTriggerReads(_ checked: Bool) throws {
    let host = Host4459(checked: checked)
    let feed = host.open()
    let marker = BastionID.make()
    var edits = 0
    func reject(_ mode: VaultPoolEdit.Mode, _ answer: BNVault, label: String = "Café") throws {
        host.answer = .success(.vault(answer))
        try host.edit(mode, on: feed, label: label)
        edits += 1
        let target = mode == .removeInactive ? host.vault.inactivePools[0] : host.vault.pools[0]
        #expect(feed.facts.poolErrors[target.statusID] == "This Mac didn’t confirm the change. Refresh the Vault.")
        let kept = feed.facts.pools == host.vault.pools && feed.facts.inactivePools == host.vault.inactivePools
        #expect(kept && !String(describing: feed.facts).contains(marker))
        #expect(feed.facts.poolEdit == nil && feed.facts.poolBusy == nil && feed.drafts.isEmpty)
        #expect(feed.facts.savedKeyRow == nil)
    }
    for mode in [VaultPoolEdit.Mode.rename, .remove, .removeInactive] { try reject(mode, host.vault) }
    var renamed = host.vault
    renamed.pools[0].keys[1].name = "Cafe\u{301}"
    try reject(.rename, renamed)
    renamed.pools[0].keys[1].name = "CITY"
    try reject(.rename, renamed, label: "CITY")
    renamed.pools[0].keys[1].name = "Café"
    renamed.pools[0].keys[1].setMs += 1
    try reject(.rename, renamed)
    var removed = host.vault
    removed.pools[0].keys.remove(at: 1)
    removed.pools[0].keys.reverse()
    try reject(.remove, removed)
    removed.pools[0].keys.reverse()
    removed.keys = [.with { $0.masked = marker }]
    try reject(.remove, removed)
    var inactive = host.vault
    inactive.inactivePools[0].keys.remove(at: 1)
    inactive.inactivePools[0].keys[0].keyID = host.vault.inactivePools[0].keys[1].keyID
    try reject(.removeInactive, inactive)
    inactive.inactivePools = []
    try reject(.removeInactive, inactive)
    host.vault.inactivePools[0].keys.removeFirst()
    let last = host.open()
    var aliased = host.vault
    aliased.inactivePools[0].endpoint = "https://south.example.com"
    host.answer = .success(.vault(aliased))
    try host.edit(.removeInactive, on: last, index: 0)
    #expect(last.facts.inactivePools == host.vault.inactivePools && !last.facts.poolErrors.isEmpty)
    #expect(host.reads == 2 && host.edits == edits + 1)
}
