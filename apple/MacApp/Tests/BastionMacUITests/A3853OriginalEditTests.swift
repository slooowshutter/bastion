import BastionKit
import Foundation
import Testing

@testable import BastionMacUI

@MainActor private final class OriginalHost3853 {
    let id: String
    var vault: BNVault
    var reads = 0
    var checked = 0
    var legacy = 0
    var matches = false
    var connection = NSObject()
    var remote = false
    var pending: (@MainActor (DashboardCommands.Answer) -> Void)?
    private let sample = UUID().uuidString

    init(voice: Bool = false) {
        let key = BNVaultKey.with {
            $0.keyID = voice ? "elevenlabs" : BastionID.make()
            $0.builtin = voice
            $0.name = voice ? "ElevenLabs" : "Translation"
            $0.use = voice ? "Talk, the voice agent" : "Added by you"
            $0.masked = "••••"
            $0.setMs = 5
        }
        id = key.keyID
        var primary = key
        primary.keyID = "primary"
        primary.name = "Personal"
        primary.use = key.name
        primary.builtin = true
        let pool = BNVaultPool.with {
            $0.providerID = key.keyID
            $0.name = key.name
            $0.checkedEdits = true
            $0.keys = [
                .with { $0.keyID = BastionID.make(); $0.name = "Second"; $0.masked = "••••"; $0.setMs = 2; $0.use = key.name },
                primary,
            ]
        }
        vault = .with { $0.keys = [key]; $0.pools = [pool]; $0.checkedOriginalEdits = true }
    }

    func make() -> VaultFeed {
        let feed = VaultFeed(source: .init(hosts: { [self] in
            [VaultHost(id: "a", name: "First", isReady: true, localConnection: remote ? nil : ObjectIdentifier(connection)),
             VaultHost(id: "b", name: "Second", isReady: true)]
        }, current: { "a" }, send: { [self] host, body, done in
            switch body {
            case .listVault:
                reads += 1
                done(.success(.vault(vault)))
            case .readXAccount:
                done(.success(.xAccount(.init())))
            case .changeVaultPool(let change):
                checked += 1
                if case .replaceOriginal(let edit) = change.action {
                    matches = host == "a" && change.endpoint.isEmpty && change.providerID == id &&
                        edit.expected == vault.pools.first && edit.replacement.keyID == id &&
                        edit.replacement.name.isEmpty && edit.replacement.value == sample
                }
                pending = done
            case .setVaultKey(let set):
                legacy += 1
                matches = host == "a" && set.name.isEmpty && set.keyID == id && set.value == sample
                pending = done
            default:
                Issue.record("Unexpected request")
                done(.failure(.unexpected))
            }
        }))
        feed.appeared()
        return feed
    }

    func enter(_ feed: VaultFeed) {
        feed.replace(id, hostID: "a")
        feed.type(sample, row: id, hostID: "a")
    }

    func advance() {
        vault.keys[0].setMs += 1
        vault.pools[0].keys[1].setMs += 1
    }

    func refuse() {
        pending?(.failure(DashboardCommandFailure(sample)))
        pending = nil
    }
}

@MainActor @Test func a3853_checkedOwnerAndVoiceSendTheReviewedOrderAndOnlyAcceptANewerOriginal() throws {
    for voice in [false, true] {
        let host = OriginalHost3853(voice: voice)
        let feed = host.make()
        host.enter(feed)
        #expect(feed.facts.row(host.id)?.editing == true)
        let old = try #require(feed.facts.row(host.id)?.visit)
        feed.save(host.id, hostID: "a")
        #expect(host.checked == 1 && host.matches && host.legacy == 0)
        #expect(feed.drafts.isEmpty && feed.facts.row(host.id)?.busy != nil)
        host.advance()
        host.pending?(.success(.vault(host.vault)))
        #expect(feed.facts.row(host.id)?.editing == false && feed.facts.row(host.id)?.busy == nil)
        #expect(feed.facts.pools == host.vault.pools && host.reads == 1)
        feed.replace(host.id, hostID: "a")
        feed.during(old) {
            feed.type(UUID().uuidString, row: host.id, hostID: "a")
            feed.save(host.id, hostID: "a")
        }
        #expect(feed.drafts.isEmpty && host.checked == 1 && host.legacy == 0)
    }
}

@MainActor @Test func a3853_changesWhileEditingDiscardTheFieldAndStaleCallbacks() throws {
    for change in 0...3 {
        let host = OriginalHost3853()
        let feed = host.make()
        host.enter(feed)
        let old = try #require(feed.facts.row(host.id)?.visit)
        switch change {
        case 0: host.vault.pools[0].keys.reverse()
        case 1: host.advance()
        case 2: host.vault.keys = []; host.vault.pools = []
        default: host.vault.pools[0].keys[0].name = "Different"
        }
        feed.reload()
        feed.during(old) { feed.type(UUID().uuidString, row: host.id, hostID: "a") }
        feed.save(host.id, hostID: "a")
        #expect(feed.drafts.isEmpty && host.checked == 0 && host.legacy == 0)
    }
}

@MainActor @Test func a3853_invalidListsAndCapabilityLossCannotFallBack() {
    for change in 0...7 {
        let host = OriginalHost3853(voice: true)
        let feed = host.make()
        switch change {
        case 0: host.vault.checkedOriginalEdits = false
        case 1: host.vault.inactivePools = host.vault.pools; host.vault.pools = []
        case 2: host.vault.keys += host.vault.keys
        case 3: host.vault.pools += host.vault.pools
        case 4: host.vault.pools[0].keys[1].setMs += 1
        case 5: host.vault.pools[0].keys[0].masked = ""
        case 6: host.vault.pools[0].keys[0].keyID = "primary"
        default: host.vault.pools[0].keys.removeLast()
        }
        feed.reload()
        host.enter(feed)
        feed.save(host.id, hostID: "a")
        #expect(feed.drafts.isEmpty && host.checked == 0 && host.legacy == 0)
    }
}

@MainActor @Test func a3853_refusalOrUnverifiableReplyRequiresNewReviewWithNoAutomaticRetry() {
    for refusal in [true, false] {
        let host = OriginalHost3853()
        let feed = host.make()
        host.enter(feed)
        feed.save(host.id, hostID: "a")
        if refusal {
            host.refuse()
        } else {
            // The same masked original with the old revision cannot confirm a write.
            host.pending?(.success(.vault(host.vault)))
        }
        #expect(feed.facts.row(host.id)?.error == VaultOriginalEdit.review)
        #expect(host.reads == 2 && feed.drafts.isEmpty && feed.facts.row(host.id)?.editing == false)
        feed.save(host.id, hostID: "a")
        #expect(host.checked == 1 && host.legacy == 0)
    }
}

@MainActor @Test func a3853_delayedReplyAndChangedConnectionDoNotApplyToANewEditor() {
    let host = OriginalHost3853()
    let feed = host.make()
    host.enter(feed)
    host.connection = NSObject()
    feed.save(host.id, hostID: "a")
    #expect(host.checked == 0 && feed.drafts.isEmpty)
    feed.hostsChanged()
    host.enter(feed)
    feed.save(host.id, hostID: "a")
    #expect(host.checked == 1 && host.legacy == 0)
    feed.chooseHost("b")
    feed.replace(host.id, hostID: "b")
    feed.type(UUID().uuidString, row: host.id, hostID: "b")
    host.refuse()
    #expect(feed.facts.hostID == "b" && feed.facts.row(host.id)?.error == nil)
    #expect(!feed.drafts.isEmpty && host.checked == 1 && host.legacy == 0)
    feed.disappeared()
    #expect(feed.drafts.isEmpty)
}

@MainActor @Test func a3853_legacyReplacementAndFirstSetupStaySeparateFromDelayedInitialSave() throws {
    let old = OriginalHost3853()
    old.vault.checkedOriginalEdits = false
    old.vault.pools = []
    let legacy = old.make()
    old.enter(legacy)
    legacy.save(old.id, hostID: "a")
    #expect(old.matches && old.legacy == 1 && old.checked == 0 && legacy.drafts.isEmpty)

    let host = OriginalHost3853(voice: true)
    host.remote = true
    let saved = host.vault
    host.vault.keys[0].masked = ""
    host.vault.keys[0].setMs = 0
    host.vault.pools = []
    let feed = host.make()
    let first = try #require(feed.facts.row(host.id))
    #expect(first.editing && !first.isSet)
    feed.type(UUID().uuidString, row: host.id, hostID: "a")
    feed.save(host.id, hostID: "a")
    #expect(host.legacy == 1 && host.checked == 0)
    host.vault = saved
    feed.chooseHost("b")
    feed.replace(host.id, hostID: "b")
    feed.during(first.visit) {
        feed.type(UUID().uuidString, row: host.id, hostID: "b")
        feed.save(host.id, hostID: "b")
    }
    host.pending?(.success(.vault(saved)))
    #expect(feed.facts.hostID == "b" && feed.facts.row(host.id)?.editing == true)
    #expect(feed.drafts.isEmpty && host.legacy == 1 && host.checked == 0)
}
