import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class A4155Editor {
    let setup: A710Setup
    let drafts: PhoneChatDrafts
    let visit: PhoneChatDrafts.Visit
    let live: ChatLive
    let mic: A1101Sound
    let dictation: Dictation
    let hold = PhoneHoldDictation()
    var composer = ChatComposer()
    var chat: String { live.values.chatID }
    var next: PhoneChatDrafts.Visit { .init(target: visit.target, files: visit.files) }

    private init(_ setup: A710Setup, values: ChatValues, drafts: PhoneChatDrafts, visit: PhoneChatDrafts.Visit,
                 permission: @escaping @MainActor () async -> Bool) {
        self.setup = setup
        self.drafts = drafts
        self.visit = visit
        let sound = A1101Sound()
        mic = sound
        dictation = Dictation(permission: permission, denied: "Mic unavailable", makeMic: {
            DictationSound(music: { .keep }, makeSound: { _ in sound })
        })
        live = ChatLive(values: values, actions: PhoneRoot.chatActions(
            of: setup.model, recordID: setup.record.id, workspaceID: values.workspace.id,
            back: {}, openTerminal: {}, dictation: dictation))
    }

    static func make(permission: @escaping @MainActor () async -> Bool = { true }) async throws -> A4155Editor {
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
        let files = try #require(model.attachmentTarget(recordID: setup.record.id, workspaceID: reset.chat.workspaceID))
        let drafts = PhoneChatDrafts(model)
        let target = try #require(drafts.target(values, files: files))
        let visit = PhoneChatDrafts.Visit(target: target, files: files)
        #expect(drafts.open(visit) == nil)
        return A4155Editor(setup, values: values, drafts: drafts, visit: visit, permission: permission)
    }

    @discardableResult func press(held: Bool, files: Bool = false) -> UUID? {
        let binding = Binding(get: { self.composer }, set: { self.composer = $0 })
        let target: @MainActor () -> PhoneHoldDictation.Target? = { [self] in
            guard held, hold.target != nil || hold.available(live, composer: composer) else { return nil }
            return PhoneHoldDictation.Target(live, editor: visit.id, model: setup.model, blocked: false, hasFiles: files)
        }
        return hold.start(target(), current: target, live: live, composer: binding, held: held, drafts: drafts, visit: visit)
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

    func words(_ text: String, on handle: UInt32, final: Bool) async throws {
        try await setup.host.push(.with {
            $0.talkEvent.handle = handle
            $0.talkEvent.line.seq = 1
            $0.talkEvent.line.part = 1
            $0.talkEvent.line.who = final ? "owner" : "partial"
            $0.talkEvent.line.text = text
        })
        if final {
            try await setup.host.push(.with {
                $0.talkEvent.handle = handle
                $0.talkEvent.ended.reason = .stopped
            })
            await phoneEventually("final words") { self.dictation.phase == .idle }
        } else {
            await phoneEventually("partial words") { self.composer.text(of: self.chat).hasSuffix(text) }
        }
    }

    func leave() throws {
        let text = try #require(composer.ordinaryText(chat: chat, hasFiles: false))
        try #require(drafts.handOff(visit, text: text))
        composer.edit("", chat: chat)
        #expect(mic.stopped && dictation.phase == .finishing)
    }
}

@MainActor @Test func a4155_ineligibleHoldsNeverFallThroughToAnOrdinaryTap() async throws {
    let editor = try await A4155Editor.make()
    defer { Task { await editor.setup.end() } }
    editor.press(held: true, files: true)
    #expect(editor.dictation.phase == .idle)
    let chief = try #require(PhoneChiefSample.draftRow)
    editor.composer.beginEdit(chief, chat: editor.chat)
    editor.composer.edit("", chat: editor.chat)
    editor.press(held: true)
    #expect(editor.dictation.phase == .idle)
    editor.composer.endEdit(chat: editor.chat, clear: true)
    editor.composer.edit("Already typing", chat: editor.chat)
    editor.press(held: true)
    #expect(editor.dictation.phase == .idle && editor.mic.chunk == nil)
    editor.press(held: false)
    let handle = try await editor.listen()
    #expect(editor.hold.target == nil)
    try await editor.words("more", on: handle, final: false)
    #expect(editor.composer.text(of: editor.chat) == "Already typing more")
    try editor.leave()
    editor.dictation.cancel()
    #expect(editor.drafts.open(editor.next) == "Already typing")
    #expect(await editor.setup.host.subscribes.filter { $0.hasPrefix("dictate:") }.count == 1)
}

@MainActor @Test(arguments: [false, true])
func a4155_navigationBeforeTheFinalWordsPreservesOnlyTheOriginalDraft(partial: Bool) async throws {
    let editor = try await A4155Editor.make()
    defer { Task { await editor.setup.end() } }
    let token = try #require(editor.press(held: true))
    let handle = try await editor.listen()
    if partial {
        try await editor.words("Part", on: handle, final: false)
        editor.hold.release(token)
    }
    try editor.leave()
    editor.setup.model.unwatchChat()
    editor.hold.release(token, interrupted: true)
    try await editor.words("Complete.", on: handle, final: true)
    #expect(editor.composer.text(of: editor.chat).isEmpty)
    #expect(editor.drafts.open(editor.next) == "Complete.")
    #expect(editor.drafts.open(editor.next) == nil)
    #expect(await editor.setup.host.commands.allSatisfy {
        if case .sendPrompt = $0 { return false }
        return true
    })
}

@MainActor @Test(arguments: ["", "New editor"])
func a4155_lateWordsCannotReplaceOrRestoreAConsumedDraft(replacement: String) async throws {
    let editor = try await A4155Editor.make()
    defer { Task { await editor.setup.end() } }
    editor.press(held: false)
    let handle = try await editor.listen()
    try await editor.words("partial", on: handle, final: false)
    try editor.leave()
    let next = editor.next
    #expect(editor.drafts.open(next) == "partial")
    editor.composer.edit(replacement, chat: editor.chat)
    editor.drafts.leave(next, text: replacement)
    try await editor.words("Too late", on: handle, final: true)
    #expect(editor.composer.text(of: editor.chat) == replacement)
    #expect(editor.drafts.open(editor.next) == (replacement.isEmpty ? nil : replacement))
    editor.press(held: false)
    #expect(editor.dictation.phase == .idle && editor.mic.stopped)
}

@MainActor @Test func a4155_lateFailureKeepsTheOriginalDraftAndWordsAlreadyHeard() async throws {
    let editor = try await A4155Editor.make()
    defer { Task { await editor.setup.end() } }
    editor.composer.edit("Existing", chat: editor.chat)
    editor.press(held: false)
    let handle = try await editor.listen()
    try await editor.words("words", on: handle, final: false)
    try editor.leave()
    try await editor.setup.host.push(.with {
        $0.talkEvent.handle = handle
        $0.talkEvent.ended.reason = .stopped
        $0.talkEvent.ended.message = "Transcription stopped."
    })
    await phoneEventually("transcription error") { editor.dictation.phase == .idle }
    let issue = try #require(editor.dictation.failure(of: editor.chat))
    editor.composer.dictationFailed(chat: editor.chat, issue)
    let saved = try #require(editor.drafts.open(editor.next))
    editor.composer.restore(saved, chat: editor.chat, hasFiles: false)
    #expect(editor.composer.text(of: editor.chat) == "Existing words")
    #expect(editor.composer.dictationFailure(chat: editor.chat) == "Transcription stopped.")
}

@MainActor @Test func a4155_replacedChatCannotReceiveAnOldTranscription() async throws {
    let editor = try await A4155Editor.make()
    defer { Task { await editor.setup.end() } }
    editor.press(held: true)
    let handle = try await editor.listen()
    try editor.leave()
    let model = editor.setup.model
    model.unwatchChat()
    var replacement = try #require(model.hosts.first?.work.chats.first)
    replacement.createdMs += 1
    try await editor.setup.host.pushHostEvent(.with { $0.chatUpserted = replacement })
    await phoneEventually("replacement") { editor.drafts.expired.contains(editor.visit.files.route) }
    editor.drafts.removeExpired()
    try await editor.words("Too late", on: handle, final: true)
    #expect(editor.composer.text(of: editor.chat).isEmpty && editor.drafts.open(editor.next) == nil)
}

@MainActor @Test(arguments: [false, true])
func a4155_latePermissionCannotStartForASupersededEditor(held: Bool) async throws {
    let gate = A2803Permission()
    let editor = try await A4155Editor.make(permission: { await gate.ask() })
    defer { gate.answer(false); Task { await editor.setup.end() } }
    editor.press(held: held)
    #expect(editor.dictation.phase == .starting)
    let next = editor.next
    #expect(editor.drafts.open(next) == nil)
    gate.answer(true)
    await phoneEventually("retired editor") { editor.dictation.phase == .idle }
    #expect(editor.mic.chunk == nil && editor.drafts.isEditing(next))
    #expect(await editor.setup.host.subscribes.allSatisfy { !$0.hasPrefix("dictate:") })
}
