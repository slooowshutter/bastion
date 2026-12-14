import Foundation
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

// Synthetic signed 16-bit little-endian samples. No recording or audio session.
private let quiet05 = Data([0, 2, 0, 2])
private let loud05 = Data([0, 128, 0, 128])

@Test func a4105_outerInputConsumesOnlyThePeakOfUnmutedForwardedAudio() async {
    let box = A1101Box()
    let input = TalkInput(send: box.add, metered: true)
    let route = TalkInput(send: input.chunk)
    let silence = Data(count: loud05.count)
    route.chunk(silence)
    #expect(input.takeLevel() == 0)
    await Task.detached {
        route.chunk(quiet05)
        route.chunk(loud05)
        route.chunk(quiet05)
        route.chunk(silence)
    }.value
    #expect(route.takeLevel() == 0)
    #expect(input.takeLevel() == 1)
    #expect(input.takeLevel() == 0)
    route.chunk(loud05)
    input.setMuted(true)
    #expect(input.takeLevel() == 0)
    route.chunk(loud05)
    input.setMuted(false)
    #expect(input.takeLevel() == 0)
    route.chunk(quiet05)
    let quiet = input.takeLevel()
    #expect(quiet > 0 && quiet < 1 && quiet == Dictation.level(of: quiet05))
    route.chunk(loud05)
    input.close()
    route.chunk(loud05)
    #expect(input.takeLevel() == 0)
    #expect(box.pieces == [silence, quiet05, loud05, quiet05, silence, loud05, silence, quiet05, loud05])
}

@MainActor private func a4105Running(_ folder: PhoneTempFolder, _ host: A1101Host, _ sound: A1101Sound) async -> VoiceTalk {
    let store = IdeasStore(file: PendingIdeasFile(folder: folder.folder), host: host.seam)
    store.x.selectHost("first")
    let talk = VoiceTalk(store: store, permission: { true }, makeSound: { sound })
    talk.start()
    await phoneEventually("subscribed") { host.last != nil }
    host.last?.reset()
    await phoneEventually("talk started") { talk.phase == .talking }
    return talk
}

@MainActor @Test func a4105_partMuteResumeAndOwnerChangesCannotCarryLevelsForward() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = A1101Host()
    let sound = A1101Sound()
    let talk = await a4105Running(folder, host, sound)
    defer { talk.stop() }
    let first = try #require(talk.part)
    let id = try #require(talk.talkID)
    let old = try #require(sound.chunk)
    let bars = TalkLevelBars(talk: talk, part: first)
    #expect(bars.animates(reduceMotion: false))
    #expect(!bars.animates(reduceMotion: true))
    host.last?.send(.event(.audio(loud05)))
    await phoneEventually("speaker played") { sound.played == [loud05] }
    #expect(talk.takeLevel(part: first) == 0)
    old(loud05)
    talk.setMuted(true, part: first)
    #expect(!bars.animates(reduceMotion: false))
    old(loud05)
    talk.setMuted(false, part: first)
    #expect(talk.takeLevel(part: first) == 0)
    old(loud05)
    #expect(talk.takeLevel(part: first) == 1)
    old(loud05)
    host.last?.ended(.replaced)
    await phoneEventually("replaced") { talk.phase == .idle }
    #expect(talk.takeLevel(part: first) == 0)
    #expect(!bars.animates(reduceMotion: false))
    talk.resume(talkID: id, title: "")
    await phoneEventually("resumed") { host.lines.count == 2 }
    host.last?.reset(part: 2)
    await phoneEventually("resumed sound") { talk.phase == .talking }
    let second = try #require(talk.part)
    let current = try #require(sound.chunk)
    #expect(second != first && talk.talkID == id)
    #expect(!bars.animates(reduceMotion: false))
    old(loud05)
    current(quiet05)
    #expect(talk.takeLevel(part: first) == 0)
    #expect(talk.takeLevel(part: second) == Dictation.level(of: quiet05))
    #expect(talk.takeLevel(part: second) == 0)
    current(loud05)
    talk.store.x.selectHost("second")
    talk.ownerChanged()
    current(loud05)
    #expect(talk.takeLevel(part: second) == 0 && talk.part == nil)
    #expect(host.last?.box.pieces == [quiet05, loud05])
}

#if os(macOS)
import AppKit

@MainActor @Test func a4105_expandedTalkAnnouncesCurrentInputAndRetiresBarsOnEnd() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = A1101Host()
    let sound = A1101Sound()
    let talk = await a4105Running(folder, host, sound)
    defer { talk.stop() }
    let shown = TalkControls(talk, open: { _ in Issue.record("No idea was saved") })
    let controls = try #require(shown)
    let screen = TalkControlsScreen(controls: controls, done: { _ in })
    let (window, root) = PhoneSnapshot.laidOutView(of: screen.frame(width: 320, height: 660), dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }
    }
    func status() -> String? {
        guard let level = node("talk.level") else { return nil }
        let value: (() -> Any?)? = level.object.accessibilityValue
        return value?() as? String ?? level.object.accessibilityLabel?()
    }
    await phoneEventually("active meter") { status() == "Microphone on" }
    sound.chunk?(loud05)
    #expect(node("talk.mute")?.press() == true)
    await phoneEventually("muted meter") { talk.isMuted && status() == "Microphone muted" }
    sound.chunk?(loud05)
    #expect(talk.takeLevel(part: controls.part) == 0)
    #expect(node("talk.mute")?.press() == true)
    await phoneEventually("unmuted meter") { !talk.isMuted && status() == "Microphone on" }
    sound.chunk?(quiet05)
    #expect(node("talk.endNow")?.press() == true)
    await phoneEventually("meter removed") { talk.phase == .idle && node("talk.level") == nil }
    #expect(talk.takeLevel(part: controls.part) == 0)
    #expect(host.last?.box.pieces == [loud05, Data(count: loud05.count), quiet05])
}
#endif
