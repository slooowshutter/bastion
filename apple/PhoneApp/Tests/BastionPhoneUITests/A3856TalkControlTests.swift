import Foundation
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func running56(_ host: A1101Host, _ temp: PhoneTempFolder) async throws -> VoiceTalk {
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    let talk = VoiceTalk(store: store, permission: { true }, makeSound: { A1101Sound() })
    talk.start()
    await phoneEventually("subscribed") { host.last != nil }
    host.last?.reset()
    await phoneEventually("talk started") { talk.phase == .talking }
    return talk
}

@MainActor @Test func a3856_resumeDoesNotAdoptOldControlsOrAnEarlierReceipt() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1101Host()
    let talk = try await running56(host, temp)
    defer { talk.stop() }
    let id = try #require(talk.talkID)
    let first = try #require(host.last)
    var opened = ""
    let actions = PhoneRoot.ideasActions(ideas: talk.store, talk: talk, open: { opened = $0 })
    let original = try #require(actions.controls)
    #expect(original.running && talk.startedAt != nil && original.receipt == nil)
    var idea = BNIdea()
    idea.ideaID = BastionID.make()
    idea.title = "Offline reading"
    idea.createdMs = 100
    idea.source = PhoneIdea.Source.voice
    idea.talkID = id
    let acknowledged = idea
    host.answer = { body in
        if case .listIdeas = body { return .ideas(BNIdeaList.with { $0.ideas = [acknowledged] }) }
        return A1101Host.lists(body)
    }
    first.send(.event(.ideaSaved(idea)))
    await phoneEventually("host acknowledged the saved idea") { talk.savedIdeaID == acknowledged.ideaID }
    #expect(original.receipt == nil)
    actions.stop()
    #expect(talk.phase == .idle && talk.startedAt == nil)
    let receipt = try #require(original.receipt)
    #expect(receipt.title == acknowledged.title)
    original.openIdea(receipt)
    #expect(opened == acknowledged.ideaID)
    opened = ""
    talk.resume(talkID: id, title: "")
    await phoneEventually("resume subscribed") { host.lines.count == 2 }
    host.last?.reset(part: 2)
    await phoneEventually("resume started") { talk.phase == .talking }
    original.openIdea(receipt)
    original.mute(true)
    actions.stop()
    #expect(opened.isEmpty && !talk.isMuted && talk.phase == .talking)
    #expect(original.receipt == nil && !original.current)
    let resumed = TalkControls(talk, open: { _ in })
    let next = try #require(resumed)
    next.end()
    #expect(talk.phase == .idle && next.receipt == nil)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3856_expandedTalkMutesAndEndsWithoutClaimingAnIdeaWasSaved() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1101Host()
    let talk = try await running56(host, temp)
    defer { talk.stop() }
    let link = try #require(host.last)
    link.line(1, "owner", "First thought")
    link.line(2, "agent", "Tell me more.")
    link.line(3, "owner", "I'd like a new reading list.")
    link.line(4, "agent", "For short pieces?")
    link.line(4, "agent", "For long reads?")
    await phoneEventually("correction applied") { talk.lines.count == 4 && talk.lines.last?.text == "For long reads?" }
    var finished = false
    let active = TalkControls(talk, open: { _ in Issue.record("No idea was saved") })
    let controls = try #require(active)
    let screen = TalkControlsScreen(controls: controls, done: { finished = $0 == nil })
    let (window, view) = PhoneSnapshot.laidOutView(of: screen.frame(width: 320, height: 660), dynamicTypeSize: .large)
    defer { withExtendedLifetime(window) {} }
    func node(_ id: String) async throws -> A3012Node {
        await phoneEventually(id) {
            view.layoutSubtreeIfNeeded()
            return a3012Nodes(view).contains { $0.id == id }
        }
        return try #require(a3012Nodes(view).first { $0.id == id })
    }
    _ = try await node("talk.elapsed")
    let mute = try await node("talk.mute")
    #expect(mute.press())
    await phoneEventually("muted") { talk.isMuted }
    if let folder = ProcessInfo.processInfo.environment["A3119_SHOTS"], !folder.isEmpty {
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent("talk-muted.png"))
    }
    let end = try await node("talk.endNow")
    #expect(end.press())
    await phoneEventually("talk ended") { talk.phase == .idle }
    #expect(controls.receipt == nil)
    #expect(!a3012Nodes(view).contains { $0.id == "talk.openSaved" })
    let close = try await node("talk.dismiss")
    #expect(close.press())
    await phoneEventually("closed with no saved idea") { finished }
}
#endif
