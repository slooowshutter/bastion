import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

@MainActor private final class VaultHost4412 {
    let id = BastionID.make()
    let backup = BastionID.make()
    let primaryLabel = BastionID.make()
    let inactiveLabel = BastionID.make()
    let region = BastionID.make().replacingOccurrences(of: "-", with: "")
    var writes = 0

    func open(owner: String = "Azure Speech") -> VaultFeed {
        let original = BNVaultKey.with {
            $0.keyID = id; $0.name = owner; $0.masked = "••••"; $0.setMs = 1
        }
        let vault = BNVault.with {
            $0.checkedOriginalEdits = true
            $0.keys = [original]
            $0.pools = [.with {
                $0.providerID = id; $0.name = owner; $0.checkedEdits = true
                $0.keys = [
                    .with { $0.keyID = "primary"; $0.name = primaryLabel; $0.builtin = true; $0.masked = "••••"; $0.setMs = 1 },
                    .with { $0.keyID = backup; $0.name = "Spare"; $0.masked = "••••"; $0.setMs = 2 }
                ]
            }]
            $0.inactivePools = [.with {
                $0.providerID = "openrouter"; $0.name = "OpenRouter"
                $0.keys = [.with { $0.keyID = BastionID.make(); $0.name = inactiveLabel; $0.masked = "••••"; $0.setMs = 1 }]
            }]
        }
        let feed = VaultFeed(source: .init(hosts: { [VaultHost(id: "a", name: "First", isReady: true)] },
            current: { "a" }, send: { [self] _, command, done in
                switch command {
                case .listVault: done(.success(.vault(vault)))
                case .readXAccount: done(.success(.xAccount(.init())))
                case .setVaultKey, .changeVaultPool:
                    writes += 1
                    done(.success(.vault(vault)))
                default: Issue.record("Unexpected Vault request")
                }
            }))
        feed.appeared()
        return feed
    }
}

@MainActor @Test func a4412_speechBackupClearsTheExposedNameAndAllowsCorrection() throws {
    let host = VaultHost4412()
    let feed = host.open(owner: "AZURE SPEECH")
    let pool = try #require(feed.facts.pools.first)
    feed.editPool(.add, in: pool, hostID: "a")
    let edit = try #require(feed.facts.poolEdit)
    let key = BastionID.make() + ":" + String(BastionID.make().prefix(while: { $0 != "-" }))
    let value = host.region + ":" + key
    feed.typePool(" " + key.uppercased() + " ", secure: false, edit: edit)
    feed.typePool(value + "\n", secure: true, edit: edit)
    feed.savePoolEdit(edit)
    let safe = feed.drafts.isEmpty && feed.facts.poolErrors[host.id] == "A public name can’t match the key. Choose a different name or key."
    #expect(safe && host.writes == 0)
    feed.typePool("Office", secure: false, edit: edit)
    feed.typePool(value, secure: true, edit: edit)
    feed.savePoolEdit(edit)
    #expect(host.writes == 1 && feed.drafts.isEmpty)
}

@MainActor @Test func a4412_originalAndBackupRespectTheOtherDisplayedLabels() throws {
    let host = VaultHost4412()
    let feed = host.open()
    feed.replace(host.id, hostID: "a")
    feed.type(host.region + ":" + host.inactiveLabel, row: host.id, hostID: "a")
    feed.save(host.id, hostID: "a")
    #expect(host.writes == 0 && feed.drafts.isEmpty && feed.facts.row(host.id)?.editing == true)
    feed.cancelEdit(host.id, hostID: "a")
    let pool = try #require(feed.facts.pools.first)
    feed.editPool(.replace, keyID: host.backup, in: pool, hostID: "a")
    let edit = try #require(feed.facts.poolEdit)
    feed.typePool(host.region + ":" + host.primaryLabel, secure: true, edit: edit)
    feed.savePoolEdit(edit)
    #expect(host.writes == 0 && feed.drafts.isEmpty && feed.facts.poolEdit != nil)
    feed.typePool(host.region + ":" + BastionID.make(), secure: true, edit: edit)
    feed.savePoolEdit(edit)
    #expect(host.writes == 1)
}

@MainActor @Test func a4412_onlyLegacySpeechSplitsAStoredValueAndMasksItsCredential() {
    let host = VaultHost4412()
    let feed = host.open(owner: "Translation")
    let value = host.region + ":" + host.primaryLabel
    let echo = value + " " + host.primaryLabel.uppercased()
    let masked = VaultFeed.redactedFailure(echo, value: value, owner: "Azure Speech") == "•••• ••••"
    let opaque = VaultFeed.redactedFailure(echo, value: value, owner: "Translation") == "•••• " + host.primaryLabel.uppercased()
    #expect(masked && opaque)
    feed.add()
    feed.type("Azure Speech", row: VaultFeed.newName, hostID: "a")
    feed.type(value, row: VaultFeed.newValue, hostID: "a")
    feed.saveNew(hostID: "a")
    #expect(host.writes == 0 && feed.facts.adding)
    feed.type("Other", row: VaultFeed.newName, hostID: "a")
    feed.type(value, row: VaultFeed.newValue, hostID: "a")
    feed.saveNew(hostID: "a")
    #expect(host.writes == 1)
}

@MainActor @Test func a4412_headerNamesProtectRecognizedCredentialsOnAddAndReplace() throws {
    for (header, scheme) in [("Authorization", "Custom-Scheme"), ("PROXY-AUTHORIZATION", "App+Login"),
                             ("X-Auth", "bEaReR"), ("X-Auth", "Basic"), ("X-Auth", "Token"),
                             ("X-Auth", "ApiKey"), ("X-Auth", "Api-Key"), ("X-Auth", "Key")] {
        let key = BastionID.make()
        let draft = McpHeaderKeyDraft()
        let list = BNMcpHeaderList.with {
            $0.target.headerName = header; $0.revision = BastionID.make()
            $0.keys = [.with { $0.keyID = "primary"; $0.name = "Original" },
                       .with { $0.keyID = BastionID.make(); $0.name = key.uppercased() }]
        }
        var sent = 0
        let submit: McpHeaderKeyDraft.Submit = { _, _ in sent += 1 }
        draft.present(list)
        draft.begin(.replace, keyID: "primary", visit: draft.visit)
        let replace = try #require(draft.form)
        draft.field(replace, secure: true).wrappedValue = scheme + "   " + key
        draft.save(replace, submit: submit)
        #expect(sent == 0)
        draft.cancel(replace)
        draft.begin(.add, visit: draft.visit)
        let add = try #require(draft.form)
        let fresh = BastionID.make()
        draft.field(add, secure: true).wrappedValue = scheme + "  " + fresh
        for label in [fresh.uppercased(), scheme.lowercased() + " " + fresh] {
            draft.field(add, secure: false).wrappedValue = label
            let safe = draft.problem(add) == "Use a different public label and header value."
            draft.save(add, submit: submit)
            #expect(safe && sent == 0)
        }
        draft.field(add, secure: false).wrappedValue = "Office"
        draft.save(add, submit: submit)
        #expect(sent == 1 && draft.form == nil)
    }
}

@MainActor @Test func a4412_unrecognizedCustomHeaderValuesRemainOpaque() throws {
    let key = BastionID.make()
    for prefix in ["ordinary ", "Bearer:", "part/"] {
        let draft = McpHeaderKeyDraft()
        draft.present(BNMcpHeaderList.with { $0.target.headerName = "X-Auth"; $0.revision = BastionID.make() })
        draft.begin(.add, visit: draft.visit)
        let edit = try #require(draft.form)
        draft.field(edit, secure: false).wrappedValue = key
        draft.field(edit, secure: true).wrappedValue = prefix + key
        var accepted = false
        draft.save(edit) { _, action in
            if case .add(let add) = action { accepted = add.name == key && add.value == prefix + key }
        }
        #expect(accepted)
    }
}
