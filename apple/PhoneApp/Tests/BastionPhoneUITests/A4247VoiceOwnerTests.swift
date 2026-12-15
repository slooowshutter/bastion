import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class VoiceMac4247 {
    var name = "First"
    var generation = 1
    var online = true
    var stored = true
    var refuse = false
    var held: Set<String> = []
    var pending: [CheckedContinuation<Void, Never>] = []
    var calls: [String] = []

    var machine: PhoneMachineLink.ID? {
        guard online else { return nil }
        return .init(source: .init(recordID: "mac", hostID: name, connection: ObjectIdentifier(self),
                                   generation: generation),
                     commandGeneration: generation, device: "phone", epoch: 1)
    }

    var host: IdeasHost {
        IdeasHost(
            run: { _ in
                Issue.record("A real pairing must never use unbound commands")
                throw IdeasError.unexpected
            },
            isReady: { self.online }, name: { self.name }, wake: {},
            retryMachine: { self.machine },
            runVoiceSettings: { id, command in
                guard id == self.machine else {
                    Issue.record("A stale command reached a different connection")
                    throw ConnectionError.stopped
                }
                return try await self.reply(command)
            })
    }

    func release() {
        held = []
        let calls = pending
        pending = []
        for call in calls { call.resume() }
    }

    private func reply(_ command: BNCommand.OneOf_Body) async throws -> BNCommandResult {
        var result = BNCommandResult()
        let operation: String
        switch command {
        case .readVoiceSettings:
            operation = "read"
            result.voiceSettings.voiceID = name
            result.voiceSettings.voiceName = name
            result.voiceSettings.music = MusicDuck.keep.rawValue
            result.voiceSettings.stored = stored
        case .setVoiceSettings(let set):
            operation = "set"
            result.voiceSettings.voiceID = set.voiceID
            result.voiceSettings.voiceName = set.voiceName
            result.voiceSettings.music = set.music
            result.voiceSettings.stored = true
        case .listVoices:
            operation = "voices"
            result.voices.voices = [.with { $0.voiceID = name; $0.name = name }]
        case .readVoiceAgent, .setVoiceAgent:
            if case .setVoiceAgent(let set) = command {
                operation = "choose"
                result.voiceAgent.dictation = set.dictation
            } else {
                operation = "agent"
                result.voiceAgent.dictation = name
            }
            result.voiceAgent.dictationChoices = [name, "Other"].map { id in .with { $0.id = id } }
        default: throw IdeasError.unexpected
        }
        let reject = refuse && (operation == "set" || operation == "choose")
        calls.append("\(name) \(operation)")
        if held.contains(operation) { await withCheckedContinuation { pending.append($0) } }
        if reject { throw IdeasError.refused("Declined") }
        return result
    }
}

@MainActor @Test func a4247_newOwnerReadsWhileOldReadWaitsAndNeverMigratesItsStep() async throws {
    let mac = VoiceMac4247()
    let suite = "a4247.\(BastionID.make())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(MusicDuck.most.rawValue, forKey: MusicDuck.key)
    let store = VoiceSettingsStore(host: mac.host, defaults: defaults)
    mac.stored = false
    mac.held = ["read"]
    let old = Task { await store.connected() }
    await phoneEventually("First Mac is still replying") { mac.pending.count == 1 }
    mac.held = []
    mac.name = "Next"
    await store.connected()
    #expect(store.read && store.settings.voiceName == mac.name)
    mac.release()
    await old.value
    #expect(mac.calls == ["First read", "Next read"])
    #expect(store.settings.voiceName == mac.name && store.settings.music == .keep)
    #expect(defaults.string(forKey: MusicDuck.key) == MusicDuck.most.rawValue)
}

@MainActor @Test func a4247_oldSheetCannotSendOrPlayChoicesOnReplacement() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let mac = VoiceMac4247()
    let ideas = IdeasStore(file: PendingIdeasFile(folder: folder.folder), host: mac.host)
    let talk = VoiceTalk(store: ideas)
    let store = talk.settings
    await store.connected()
    let old = PhoneRoot.voiceSheetActions(talk: talk)
    await old.load()
    await old.loadDictation()
    let voice = try #require(store.voices.first)
    old.music(.most)
    old.chooseDictation("Other")
    #expect(store.settings.music == .most && store.dictation.chosen == "Other")
    // Switch before the tasks can start. Neither command belongs to the new Mac.
    mac.name = "Next"
    store.ownerChanged(nil)
    #expect(!store.read && store.settings == .defaults && store.voices.isEmpty && store.dictation.choices.isEmpty)
    await store.connected()
    await store.loadVoices()
    await store.loadDictation()
    old.music(.little)
    old.choose(voice)
    old.chooseDictation("Other")
    await old.loadDictation()
    await old.load()
    #expect(store.settings.voiceName == "Next" && store.settings.music == .keep && store.dictation.chosen == "Next")
    #expect(mac.calls == ["First read", "First voices", "First agent", "Next read", "Next voices", "Next agent"])
}

@MainActor @Test func a4247_offlineKeepsTheSameMacAndFreshListsCanPassOldReads() async {
    let mac = VoiceMac4247()
    let store = VoiceSettingsStore(host: mac.host)
    await store.connected()
    await store.loadVoices()
    await store.loadDictation()
    mac.online = false
    store.setMusic(.most)
    #expect(store.settings.music == .keep && store.voices.first?.name == "First" && store.dictation.chosen == "First")
    mac.online = true
    mac.held = ["voices", "agent"]
    let oldList = Task { await store.loadVoices() }
    let oldAgent = Task { await store.loadDictation() }
    await phoneEventually("Both first-host requests are in flight") { mac.pending.count == 2 }
    mac.name = "Next"
    mac.held = []
    await store.connected()
    await store.loadVoices()
    await store.loadDictation()
    mac.release()
    await oldList.value
    await oldAgent.value
    #expect(store.voices.first?.name == "Next" && store.dictation.chosen == "Next")
    #expect(store.voicesList == .loaded && store.dictationList == .loaded)
}

@MainActor @Test func a4247_lateWriteFailuresAndOldRestoreCannotChangeNewSelection() async {
    let mac = VoiceMac4247()
    let store = VoiceSettingsStore(host: mac.host)
    await store.connected()
    await store.loadDictation()
    mac.refuse = true
    mac.held = ["read", "choose"]
    store.setMusic(.little)
    store.chooseDictation("Other")
    await phoneEventually("Voice restore and dictation refusal pending") { mac.pending.count == 2 }
    #expect(store.failure != nil)
    mac.name = "Next"
    mac.held = []
    mac.refuse = false
    await store.connected()
    await store.loadDictation()
    #expect(store.failure == nil)
    mac.release()
    store.setMusic(.most)
    await phoneEventually("New Mac receives only its own change") { mac.calls.last == "Next set" }
    #expect(store.failure == nil && store.settings.voiceName == "Next" && store.settings.music == .most)
    #expect(store.dictation.chosen == "Next")
}

@MainActor @Test func a4247_oldGenerationAndAmbiguousFirstRecordCannotSend() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let host = IdeasHost.firstRecord(of: setup.model)
    let first = try #require(host.retryMachine?())
    let send = try #require(host.runVoiceSettings)
    let query = BNCommand.OneOf_Body.readVoiceSettings(BNReadVoiceSettings())
    _ = try await send(first, query)
    await setup.host.dropAll()
    await phoneEventually("New generation has a host snapshot") {
        guard let next = host.retryMachine?() else { return false }
        return next.commandGeneration != first.commandGeneration
    }
    let next = try #require(host.retryMachine?())
    await #expect(throws: ConnectionError.stopped) { try await send(first, query) }
    var duplicate = setup.record
    duplicate.id = BastionID.make()
    duplicate.deviceID = BastionID.make()
    setup.model.add(duplicate)
    #expect(host.retryMachine?() == nil)
    await #expect(throws: ConnectionError.stopped) { try await send(next, query) }
    let sent = await setup.host.commands.filter { if case .readVoiceSettings = $0 { true } else { false } }
    #expect(sent.count == 1)
}
