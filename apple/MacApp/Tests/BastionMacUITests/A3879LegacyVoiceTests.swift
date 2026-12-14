import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

@MainActor private final class A3879Setup {
    let socket = NSObject()
    var vault = BNVault.with {
        $0.keys = [.with { $0.keyID = "elevenlabs"; $0.name = "ElevenLabs"; $0.builtin = true }]
        $0.inactivePools = [.with {
            $0.providerID = "elevenlabs"
            $0.checkedEdits = true
            $0.name = "ElevenLabs"
            $0.keys = [.with { $0.keyID = BastionID.make(); $0.name = "Alternative"; $0.masked = "••••" }]
        }]
    }
    var installs = 0

    func configured() {
        vault.inactivePools = []
        vault.keys[0].masked = "••••"
        vault.keys[0].setMs = 7
    }

    func open() -> VaultFeed {
        let feed = VaultFeed(source: VaultSource(
            hosts: { [self] in [VaultHost(id: "m", name: "Mac", isReady: true, localConnection: ObjectIdentifier(socket))] },
            current: { "m" },
            send: { [self] _, action, reply in
                switch action {
                case .listVault: reply(.success(.vault(vault)))
                case .readXAccount: reply(.success(.xAccount(BNXAccount())))
                case .changeVaultPool(let command):
                    guard case .configureElevenlabs? = command.action else {
                        Issue.record("Unexpected key edit")
                        reply(.failure(.unexpected))
                        return
                    }
                    installs += 1
                    configured()
                    reply(.success(.vault(vault)))
                default:
                    Issue.record("Unexpected Vault write")
                    reply(.failure(.unexpected))
                }
            }))
        feed.appeared()
        return feed
    }

    func install(_ feed: VaultFeed) throws {
        let setup = try #require(feed.facts.voiceSetup)
        #expect(setup.inactive != nil)
        feed.typeVoice(BastionID.make(), agent: true, setup: setup)
        feed.typeVoice(BastionID.make(), agent: false, setup: setup)
        feed.setUpVoice(setup)
        #expect(installs == 1)
    }
}

@MainActor @Test func a3879_legacySetupOnlyAllowsOneCurrentConfiguredOriginal() throws {
    let host = A3879Setup()
    let feed = host.open()
    try host.install(feed)
    #expect(!feed.canRemove("elevenlabs", hostID: "m"))
    feed.replace("elevenlabs", hostID: "m")
    #expect(feed.facts.row("elevenlabs")?.editing == true)
    host.vault.keys[0].setMs += 1
    feed.reload()
    feed.replace("elevenlabs", hostID: "m")
    #expect(feed.facts.row("elevenlabs")?.editing == false)
}

@MainActor @Test func a3879_anUnrequestedLegacyListCannotAuthorizeReplacement() {
    let host = A3879Setup()
    let feed = host.open()
    host.configured()
    feed.reload()
    feed.replace("elevenlabs", hostID: "m")
    #expect(feed.facts.row("elevenlabs")?.editing == false)
}

@MainActor @Test(arguments: [true, false]) func a3879_aPriorActiveOrCheckedListNeverDowngrades(_ active: Bool) throws {
    let host = A3879Setup()
    let dormant = host.vault
    if active {
        host.vault.pools = [.with {
            $0.providerID = "openrouter"
            $0.keys = [.with { $0.keyID = "primary"; $0.builtin = true; $0.name = "First"; $0.masked = "••••" }]
        }]
    } else {
        host.vault.checkedOriginalEdits = true
    }
    let feed = host.open()
    host.vault = dormant
    feed.reload()
    try host.install(feed)
    feed.replace("elevenlabs", hostID: "m")
    #expect(feed.facts.row("elevenlabs")?.editing == false)
    #expect(!feed.canRemove("elevenlabs", hostID: "m"))
}
