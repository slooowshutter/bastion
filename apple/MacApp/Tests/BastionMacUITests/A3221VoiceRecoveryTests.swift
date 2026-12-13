import AppKit
import BastionKit
@testable import BastionMacUI
import Testing

@MainActor private final class A3221Host {
    var socket = NSObject()
    var ready = true
    var local = true
    var current = "a"
    let agent = BastionID.make()
    let key = BastionID.make()
    var setups = 0
    var replacements = 0
    var vault = BNVault.with {
        $0.keys = [.with { $0.keyID = "elevenlabs"; $0.name = "ElevenLabs"; $0.use = "Talk, the voice agent"; $0.builtin = true }]
        $0.inactivePools = [.with {
            $0.providerID = "elevenlabs"
            $0.name = "ElevenLabs"
            $0.checkedEdits = true
            $0.keys = [.with { $0.keyID = "alternate"; $0.name = "Other"; $0.masked = "••••" }]
        }]
    }
    var pending: (@MainActor (DashboardCommands.Answer) -> Void)?

    func make() -> VaultFeed {
        let feed = VaultFeed(source: VaultSource(hosts: { [self] in
            [VaultHost(id: "a", name: "This Mac", isReady: ready, localConnection: local && ready ? ObjectIdentifier(socket) : nil),
             VaultHost(id: "b", name: "Other", isReady: true)]
        }, current: { [self] in current }, send: { [self] host, command, done in
            switch command {
            case .listVault: done(.success(.vault(vault)))
            case .readXAccount: done(.success(.xAccount(BNXAccount())))
            case .changeVaultPool(let pool):
                let setup = pool.configureElevenlabs
                let correct = setup.settings.agentID == agent && setup.settings.apiKey == key
                #expect(correct && pool.endpoint.isEmpty && pool.providerID == "elevenlabs" && host == "a")
                #expect(setup.hasInactive == !vault.inactivePools.isEmpty)
                if setup.hasInactive { #expect(setup.inactive == vault.inactivePools.first) }
                setups += 1
                pending = done
            case .setVaultKey(let set):
                #expect(set.keyID == "elevenlabs")
                replacements += 1
                done(.success(.vault(vault)))
            default:
                Issue.record("Unexpected command")
                done(.failure(.unexpected))
            }
        }))
        feed.appeared()
        return feed
    }

    func enter(_ feed: VaultFeed) throws -> VaultVoiceSetup {
        let setup = try #require(feed.facts.voiceSetup)
        feed.typeVoice(" \(agent) ", agent: true, setup: setup)
        feed.typeVoice(" \(key) ", agent: false, setup: setup)
        return setup
    }
}

@MainActor @Test func a3221_onlyMissingLocalKeysUseCheckedSetupAndReentryKeepsItsResult() throws {
    let host = A3221Host()
    let feed = host.make()
    let setup = try host.enter(feed)
    #expect(setup.note.contains("reactivates") && setup.note.contains("access"))
    feed.setUpVoice(setup)
    feed.setUpVoice(setup)
    #expect(host.setups == 1 && feed.drafts.isEmpty)
    feed.disappeared()
    feed.appeared()
    host.vault.keys[0].masked = "••••"
    host.vault.inactivePools = []
    let finish = try #require(host.pending)
    finish(.success(.vault(host.vault)))
    #expect(feed.facts.voiceSetup == nil && feed.facts.row("elevenlabs")?.masked == "••••")
    feed.replace("elevenlabs", hostID: "a")
    feed.type(host.key, row: "elevenlabs", hostID: "a")
    feed.save("elevenlabs", hostID: "a")
    #expect(host.replacements == 1 && host.setups == 1)
}

@MainActor @Test func a3221_localSelectionConnectionAndInactiveKeysMustStillMatch() throws {
    let host = A3221Host()
    let feed = host.make()
    let stale = try host.enter(feed)
    host.socket = NSObject()
    feed.setUpVoice(stale)
    #expect(feed.drafts.isEmpty)
    let changed = try host.enter(feed)
    host.vault.inactivePools = []
    feed.reload()
    feed.setUpVoice(changed)
    #expect(feed.drafts.isEmpty)
    let gone = try host.enter(feed)
    host.current = "b"
    feed.setUpVoice(gone)
    #expect(feed.facts.voiceSetup == nil && feed.drafts.isEmpty && host.setups == 0)
    feed.type(host.key, row: "elevenlabs", hostID: "b")
    feed.save("elevenlabs", hostID: "b")
    #expect(host.replacements == 1)
    host.current = "a"
    feed.hostsChanged()
    let unsent = try host.enter(feed)
    feed.windowWillClose()
    feed.setUpVoice(unsent)
    #expect(feed.drafts.isEmpty && host.setups == 0)
    _ = try host.enter(feed)
    host.ready = false
    feed.hostsChanged()
    #expect(feed.drafts.isEmpty && feed.facts.voiceSetup == nil)
}

@MainActor @Test func a3221_agentRequiredAndNeitherDraftAppearsInErrors() throws {
    let host = A3221Host()
    host.vault.inactivePools = []
    let feed = host.make()
    let setup = try #require(feed.facts.voiceSetup)
    feed.typeVoice(host.key, agent: false, setup: setup)
    feed.setUpVoice(setup)
    #expect(host.setups == 0 && !feed.canSetUpVoice(setup))
    feed.typeVoice("bad id", agent: true, setup: setup)
    feed.setUpVoice(setup)
    #expect(host.setups == 0 && feed.drafts.isEmpty && feed.facts.row("elevenlabs")?.error != nil)
    _ = try host.enter(feed)
    feed.setUpVoice(setup)
    let finish = try #require(host.pending)
    finish(.failure(DashboardCommandFailure("Denied \(host.agent) \(host.key)")))
    #expect(feed.facts.row("elevenlabs")?.error == "Denied •••• ••••")
    #expect(feed.drafts.isEmpty && host.setups == 1 && host.replacements == 0)
}

@MainActor @Test func a3221_localRecoveryShowsTheReactivationWarning() throws {
    _ = NSApplication.shared
    let feed = A3221Host().make()
    let style = StyleModel(defaults: MemoryDefaults())
    style.select("graphite")
    let groups = SettingsPage.groups.map { group in group.map { $0.id == .vault ? SettingsPage.vaultPage { _ in feed } : $0 } }
    let controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
    controller.model.page = .vault
    let size = NSSize(width: SettingsMetrics.width, height: 900)
    controller.window?.setContentSize(size)
    let root = try #require(controller.window?.contentView)
    root.layoutSubtreeIfNeeded()
    let picture = try controller.picture(size: size)
    #expect(!picture.isEmpty && feed.facts.voiceSetup != nil)
    Attachment.record(picture, named: "a3221-setup.png")
}
