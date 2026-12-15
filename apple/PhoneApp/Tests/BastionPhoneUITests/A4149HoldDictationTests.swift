import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class A4149Editor {
    let setup: A710Setup
    let mic: A1101Sound
    let dictation: Dictation
    let hold = PhoneHoldDictation()
    var live: ChatLive
    var editor = UUID()
    var composer = ChatComposer()
    var visible = true
    var hasFiles = false
    var blocked = false

    private init(_ setup: A710Setup, values: ChatValues, permission: @escaping @MainActor () async -> Bool) {
        self.setup = setup
        let sound = A1101Sound()
        mic = sound
        dictation = Dictation(permission: permission, denied: "Mic unavailable", makeMic: {
            DictationSound(music: { .keep }, makeSound: { _ in sound })
        })
        live = ChatLive(values: values, actions: PhoneRoot.chatActions(
            of: setup.model, recordID: setup.record.id, workspaceID: values.workspace.id,
            back: {}, openTerminal: {}, dictation: dictation))
    }

    static func make(permission: @escaping @MainActor () async -> Bool = { true }) async throws -> A4149Editor {
        var snapshot = phoneSnapshot()
        snapshot.projects[0].kind = .git
        snapshot.workspaces[0].createdMs = 10
        snapshot.chats[0].agent = "claude"
        snapshot.chats[0].createdMs = 20
        var reset = phoneSession()
        reset.chat = snapshot.chats[0]
        let setup = try await A710Setup.make(session: reset, bundle: nil, inFront: true, start: false)
        await setup.host.set(snapshot: snapshot)
        let model = setup.model
        model.start()
        model.setActive(true, chatID: nil)
        await phoneEventually("paired Mac") { model.agentSource(on: setup.record.id) != nil }
        model.watchChat(reset.chat.chatID, on: setup.record.id)
        await phoneEventually("idle chat") { !model.chatCatchingUp && model.chat?.state.chat.chatID == reset.chat.chatID }
        let values = try #require(PhoneRoot.chatValues(of: model, recordID: setup.record.id, workspaceID: reset.chat.workspaceID))
        return A4149Editor(setup, values: values, permission: permission)
    }

    var target: PhoneHoldDictation.Target? {
        .init(live, editor: editor, model: visible ? setup.model : nil, blocked: blocked, hasFiles: hasFiles)
    }

    func press(_ shown: PhoneHoldDictation.Target, held: Bool = true) -> UUID? {
        let binding = Binding(get: { self.composer }, set: { self.composer = $0 })
        return hold.start(shown, current: { [weak self] in self?.target }, live: live, composer: binding, held: held)
    }

    func listen() async throws -> UInt32 {
        let host = setup.host
        await phoneEventually("dictation stream") { await host.subscribes.contains { $0.hasPrefix("dictate:") } }
        let stream = try #require(await host.subscribes.first { $0.hasPrefix("dictate:") })
        let handle = try #require(await host.handles.values.compactMap { $0[stream] }.first)
        try await host.push(.with {
            $0.resumeReset.handle = handle
            $0.resumeReset.talk = BNTalkReset()
        })
        await phoneEventually("listening") { self.dictation.phase == .listening }
        return handle
    }

    func words(_ text: String, on handle: UInt32, final: Bool = false) async throws {
        try await setup.host.push(.with {
            $0.talkEvent.handle = handle
            $0.talkEvent.line.seq = 1
            $0.talkEvent.line.part = 1
            $0.talkEvent.line.who = final ? "owner" : "partial"
            $0.talkEvent.line.text = text
        })
        await phoneEventually("words in draft") { self.composer.text(of: self.live.values.chatID) == text }
    }
}

@MainActor @Test(arguments: [false, true])
func a4149_releaseStopsTheMicAndFinalWordsRemainUnsent(interrupted: Bool) async throws {
    let screen = try await A4149Editor.make()
    defer { Task { await screen.setup.end() } }
    let shown = try #require(screen.target)
    let id = try #require(screen.press(shown))
    #expect(screen.press(shown) == nil)
    #expect(screen.hold.feedback?.contains("Release to keep") == true)
    let handle = try await screen.listen()
    try await screen.words("fix", on: handle)
    screen.hold.move(id, by: .init(width: PhoneTheme.Metric.tap, height: 0))
    #expect(screen.hold.feedback == "Release to cancel")
    screen.hold.move(id, by: .zero)
    screen.hold.release(id, interrupted: interrupted)
    #expect(screen.mic.stopped && screen.dictation.phase == .finishing)
    #expect(screen.hold.feedback == nil)
    try await screen.words("Fix the tests.", on: handle, final: true)
    try await screen.setup.host.push(.with {
        $0.talkEvent.handle = handle
        $0.talkEvent.ended.reason = .stopped
    })
    await phoneEventually("finished") { screen.dictation.phase == .idle }
    #expect(screen.composer.text(of: shown.chat.ref.chatID) == "Fix the tests.")
    #expect(await screen.setup.host.commands.allSatisfy {
        if case .sendPrompt = $0 { return false }
        return true
    })
}

@MainActor @Test func a4149_slidingAwayCancelsOnlyThisDraft() async throws {
    let screen = try await A4149Editor.make()
    defer { Task { await screen.setup.end() } }
    let shown = try #require(screen.target)
    let id = try #require(screen.press(shown))
    let handle = try await screen.listen()
    screen.composer.edit("Keep", chat: "other")
    try await screen.words("Discard", on: handle)
    screen.hold.move(id, by: .init(width: 0, height: -PhoneTheme.Metric.tap))
    screen.hold.release(id)
    #expect(screen.mic.stopped && screen.dictation.phase == .idle)
    #expect(screen.composer.text(of: shown.chat.ref.chatID).isEmpty)
    #expect(screen.composer.text(of: "other") == "Keep")
    #expect(screen.hold.target == nil)
}

@MainActor @Test func a4149_lostGestureAndLateReleaseCannotStopAnOrdinaryTap() async throws {
    let gate = A2803Permission()
    let screen = try await A4149Editor.make(permission: { await gate.ask() })
    defer { gate.answer(true); Task { await screen.setup.end() } }
    let shown = try #require(screen.target)
    let id = try #require(screen.press(shown))
    screen.hold.release(id, interrupted: true)
    #expect(screen.dictation.phase == .idle)
    #expect(screen.press(shown, held: false) == nil)
    #expect(screen.dictation.phase == .starting && screen.hold.target == nil)
    screen.hold.release(id)
    #expect(screen.dictation.phase == .starting)
    gate.answer(true)
    _ = try await screen.listen()
    screen.hold.release(id, interrupted: true)
    #expect(screen.dictation.phase == .listening)
    screen.dictation.cancel()
    #expect(await screen.setup.host.subscribes.filter { $0.hasPrefix("dictate:") }.count == 1)
}

@MainActor @Test func a4149_permissionCannotStartInAnotherVisit() async throws {
    let gate = A2803Permission()
    let screen = try await A4149Editor.make(permission: { await gate.ask() })
    defer { gate.answer(false); Task { await screen.setup.end() } }
    let shown = try #require(screen.target)
    _ = try #require(screen.press(shown))
    screen.editor = UUID()
    gate.answer(true)
    await phoneEventually("stale visit refused") { screen.dictation.phase == .idle }
    #expect(screen.hold.target == nil && screen.mic.chunk == nil)
    #expect(await screen.setup.host.subscribes.allSatisfy { !$0.hasPrefix("dictate:") })
}

@MainActor @Test func a4149_attachmentEditTalkOrStaleChatCannotArmASeenHold() async throws {
    let screen = try await A4149Editor.make()
    defer { Task { await screen.setup.end() } }
    let shown = try #require(screen.target)
    let chat = screen.live.values.chatID
    screen.visible = false
    #expect(screen.press(shown) == nil)
    screen.visible = true
    screen.blocked = true
    #expect(screen.press(shown) == nil)
    screen.blocked = false
    screen.hasFiles = true
    #expect(screen.press(shown) == nil)
    screen.hasFiles = false
    screen.live.values.running = true
    #expect(screen.press(shown) == nil)
    screen.live.values.running = false
    screen.live.values.catchingUp = true
    #expect(screen.press(shown) == nil)
    screen.live.values.catchingUp = false
    screen.live.actions.talking = { true }
    #expect(screen.press(shown) == nil)
    screen.live.actions.talking = { false }
    screen.composer.edit("Existing", chat: chat)
    #expect(screen.press(shown) == nil)
    let chief = try #require(PhoneChiefSample.draftRow)
    screen.composer.beginEdit(chief, chat: chat)
    screen.composer.edit("", chat: chat)
    #expect(screen.press(shown) == nil)
    screen.composer.endEdit(chat: chat, clear: true)
    screen.composer.edit("", chat: chat)
    #expect(screen.target == shown)
    screen.setup.model.unwatchChat()
    #expect(screen.press(shown) == nil)
    #expect(screen.dictation.phase == .idle && screen.mic.chunk == nil)
}
