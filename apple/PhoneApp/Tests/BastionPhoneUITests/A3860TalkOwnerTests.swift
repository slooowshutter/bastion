import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class A3860Pause {
    private var waiting: CheckedContinuation<Void, Never>?
    private(set) var returned = false
    var started: Bool { waiting != nil }

    func wait() async {
        await withCheckedContinuation { waiting = $0 }
        returned = true
    }

    func release() {
        waiting?.resume()
        waiting = nil
    }
}

@MainActor @Test func a3860_permissionAfterUnpairingCannotStartATalk() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1101Host()
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    store.x.selectHost("primary")
    let pause = A3860Pause()
    let talk = VoiceTalk(store: store, permission: { await pause.wait(); return true }, makeSound: { A1101Sound() })
    talk.start()
    await phoneEventually("asking permission") { pause.started }
    store.x.selectHost(nil)
    talk.ownerChanged()
    #expect(!talk.isRunning && talk.lastPart == nil && talk.talkID == nil)
    store.x.selectHost("primary")
    pause.release()
    await phoneEventually("late permission returned") { pause.returned }
    await Task.yield()
    #expect(host.lines.isEmpty && host.commands.isEmpty && talk.end == nil)
}

@MainActor @Test func a3860_lateSubscriptionClosesWithoutStartingAudio() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1101Host()
    let pause = A3860Pause()
    let link = A1101Line()
    var seam = host.seam
    seam.talk = { _ in
        await pause.wait()
        return link.link
    }
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: seam)
    let sound = A1101Sound()
    let talk = VoiceTalk(store: store, permission: { true }, makeSound: { sound })
    talk.start()
    await phoneEventually("subscribing") { pause.started }
    store.x.selectHost("second")
    talk.ownerChanged()
    link.reset()
    pause.release()
    await phoneEventually("unadopted link closed") { link.box.stops == 1 }
    #expect(sound.formats == nil && host.commands.isEmpty && !talk.resumable)
}

@MainActor @Test func a3860_liveInputAndBufferedIdeaCannotCrossOwners() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1101Host()
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    store.x.selectHost("one")
    let firstSound = A1101Sound()
    let nextSound = A1101Sound()
    let talk = VoiceTalk(store: store, permission: { true }, makeSound: { firstSound.stopped ? nextSound : firstSound })
    defer { talk.stop() }
    talk.resume(talkID: BastionID.make(), title: "A private talk")
    await phoneEventually("subscribed") { host.last != nil }
    let first = try #require(host.last)
    first.reset()
    first.line(1, "owner", "First thought")
    await phoneEventually("live") { talk.phase == .talking && talk.lines.count == 1 }
    let controls = TalkControls(talk, open: { _ in Issue.record("Obsolete idea opened") })
    let old = try #require(controls)
    let chunk = try #require(firstSound.chunk)
    store.x.selectHost("one")
    talk.ownerChanged()
    #expect(old.running && !firstSound.stopped)
    var idea = BNIdea()
    idea.ideaID = BastionID.make()
    idea.source = PhoneIdea.Source.voice
    idea.talkID = try #require(talk.talkID)
    first.send(.event(.ideaSaved(idea)))
    first.line(2, "agent", "Late line")
    var idled = false
    talk.onIdle { idled = true }
    store.x.selectHost("two")
    talk.ownerChanged()
    chunk(Data([1, 2]))
    #expect(idled && !old.current && firstSound.stopped && first.box.stops == 1)
    #expect(first.box.pieces.isEmpty && talk.lines.isEmpty && !talk.resumable)
    #expect(talk.title == nil && talk.talkID == nil && talk.savedIdeaID == nil)
    talk.start()
    await phoneEventually("subscribed on new owner") { host.lines.count == 2 }
    host.last?.reset()
    await phoneEventually("live on new owner") { talk.phase == .talking }
    old.mute(true)
    old.end()
    firstSound.ended?(.lost)
    #expect(talk.isRunning && !talk.isMuted && !nextSound.stopped)
    #expect(talk.lines.isEmpty && talk.end == nil && store.all.isEmpty && host.commands.isEmpty)
    talk.stop()
    store.x.selectHost(nil)
    talk.ownerChanged()
    await Task.yield()
    #expect(host.commands.isEmpty && talk.lastPart == nil && talk.talkID == nil)
}
