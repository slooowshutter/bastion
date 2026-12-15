import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor
private func shortcutTalk(_ host: A1101Host, _ temp: PhoneTempFolder, sound: A1101Sound = A1101Sound()) -> VoiceTalk {
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    return VoiceTalk(store: store, permission: { true }, makeSound: { sound })
}

#if os(macOS)
@MainActor @Test func a1101_voiceShortcutReachesTheFirstSceneOnColdLaunch() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let mac = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    try temp.records.save([try await pairedRecord(host: mac, keys: keys)])
    let model = phoneModel(temp, host: mac, keys: keys)
    model.loadRecords()
    let agent = A1101Host()
    var host = IdeasHost.firstRecord(of: model)
    host.talk = agent.seam.talk
    let ideas = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host)
    let talk = VoiceTalk(store: ideas, permission: { true }, makeSound: { A1101Sound() })
    model.recordsChanged = { [weak talk, weak ideas] records in
        ideas?.x.selectHost(records.first?.id)
        talk?.ownerChanged()
    }
    let flow = PairingFlow(phoneName: model.phoneName, actions: PhoneRoot.pairingActions(of: model))
    let notifier = LocalNotifier(model: model, bundleIdentifier: nil, makeCenter: { nil })
    let previous = PhoneLauncher.atStart
    defer { PhoneLauncher.atStart = previous }
    PhoneLauncher.atStart = (.fixture, .ready(
        model: model, life: SystemPhoneLife(), flow: flow, notifier: notifier,
        ideas: ideas, talk: talk, dictation: PhoneRoot.dictation(of: talk)))

    try await PhoneRoot.toggleVoiceAgent {}
    #expect(!ideas.hostReady && talk.phase == .connecting)
    let root = PhoneRoot(arguments: ["--fixture"]).environment(\.scenePhase, .active)
    let (window, _) = PhoneSnapshot.laidOutView(of: root, dynamicTypeSize: .large)
    defer { withExtendedLifetime(window) {} }
    await phoneEventually("the scene connected the pending talk") { agent.lines.count == 1 }
    agent.last?.reset()
    await phoneEventually("the same talk is live") { talk.phase == .talking }
    let part = try #require(talk.part)
    talk.setMuted(true, part: part)
    #expect(talk.isMuted)
    try await PhoneRoot.toggleVoiceAgent { Issue.record("Stop should not reopen the app") }
    #expect(!talk.isRunning && !talk.isMuted && agent.last?.box.stops == 1)
    await model.stop()
}
#endif

@MainActor @Test func a1101_voiceShortcutCancelsIfTheWaitingMacIsUnpaired() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1101Host()
    host.ready = false
    let talk = shortcutTalk(host, temp)
    talk.store.x.selectHost("mac")
    try await talk.toggleFromShortcut(hostID: "mac") {}
    talk.connectShortcut(on: "mac")
    talk.store.x.selectHost(nil)
    talk.ownerChanged()
    #expect(!talk.isRunning && talk.shortcutHostID == nil && talk.talkID == nil)
    #expect(host.lines.isEmpty)
}

@MainActor @Test func a1101_voiceShortcutStartsOnReconnectAndStopsWithoutOpeningTheApp() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1101Host()
    host.ready = false
    let sound = A1101Sound()
    let talk = shortcutTalk(host, temp, sound: sound)
    var openings = 0
    try await talk.toggleFromShortcut(hostID: "mac") { openings += 1 }
    talk.connectShortcut(on: "mac")
    #expect(talk.phase == .connecting && host.lines.isEmpty)
    host.ready = true
    talk.connectShortcut(on: "mac")
    talk.connectShortcut(on: "mac")
    await phoneEventually("one new talk") { host.lines.count == 1 }
    let line = try #require(host.last)
    line.reset()
    await phoneEventually("the microphone started") { talk.phase == .talking }

    try await talk.toggleFromShortcut(hostID: nil) { openings += 1 }
    #expect(openings == 1)
    #expect(talk.phase == .idle && sound.stopped)
    #expect(line.box.stops == 1 && host.lines.count == 1)
}

@MainActor @Test func a1101_voiceShortcutCanCancelBeforeTheMacOrTheAgentAnswers() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1101Host()
    host.ready = false
    let talk = shortcutTalk(host, temp)
    try await talk.toggleFromShortcut(hostID: "mac") {}
    try await talk.toggleFromShortcut(hostID: "mac") {}
    host.ready = true
    talk.connectShortcut(on: "mac")
    #expect(!talk.isRunning && talk.shortcutHostID == nil)

    talk.resume(talkID: "previous", title: "From the app")
    await phoneEventually("the resumed subscription") { host.last != nil }
    let line = try #require(host.last)
    try await talk.toggleFromShortcut(hostID: "mac") { Issue.record("Stop should stay in the background") }
    line.reset()
    #expect(talk.phase == .idle && line.box.stops == 1)
    #expect(host.talkIDs == ["previous"])

    try await talk.toggleFromShortcut(hostID: "mac") {}
    talk.connectShortcut(on: "mac")
    await phoneEventually("a fresh talk") { host.lines.count == 2 }
    #expect(talk.talkID != "previous")
    talk.stop()
    #expect(host.last?.box.stops == 1)
}

@MainActor @Test func a1101_voiceShortcutNeverStartsOnAnotherHostOrDuringDictation() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1101Host()
    let talk = shortcutTalk(host, temp)
    await #expect(throws: VoiceShortcutError.self) {
        try await talk.toggleFromShortcut(hostID: nil) {}
    }
    try await talk.toggleFromShortcut(hostID: "mac") {}
    talk.connectShortcut(on: "different")
    #expect(!talk.isRunning)
    talk.micInUse = { true }
    await #expect(throws: VoiceShortcutError.self) {
        try await talk.toggleFromShortcut(hostID: "mac") {}
    }
    #expect(!talk.isRunning && host.lines.isEmpty)
}

@MainActor @Test func a1101_voiceShortcutDoesNotRestartAfterStopDuringUnlock() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1101Host()
    let talk = shortcutTalk(host, temp)
    try await talk.toggleFromShortcut(hostID: "mac") {
        try await talk.toggleFromShortcut(hostID: "mac") {}
    }
    talk.connectShortcut(on: "mac")
    #expect(!talk.isRunning && talk.shortcutHostID == nil)
    await #expect(throws: PhoneTestFailure.self) {
        try await talk.toggleFromShortcut(hostID: "mac") { throw PhoneTestFailure("Could not open") }
    }
    #expect(!talk.isRunning && host.lines.isEmpty)
}
