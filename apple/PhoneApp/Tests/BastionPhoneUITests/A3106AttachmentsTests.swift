import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func status(_ part: BNUploadAttachment) -> BNUploadStatus {
    var status = BNUploadStatus()
    status.received = part.offset + UInt64(part.data.count)
    status.complete = part.last
    if part.last { status.path = ".context/attachments/\(part.uploadID)/\(part.name)" }
    return status
}

@MainActor
private final class Uploads {
    var parts: [BNUploadAttachment] = []
    var held: CheckedContinuation<Void, Never>?
    var fail = false

    func target(record: String = "home", chat: String = "chat") -> PhoneAttachmentTarget {
        PhoneAttachmentTarget(
            route: .init(recordID: record, workspaceID: "work", chatID: chat),
            upload: { part in
                self.parts.append(part)
                if self.fail { throw CommandError(code: .toolFailed, message: "Disk full") }
                if part.offset > 0 { await withCheckedContinuation { self.held = $0 } }
                return status(part)
            },
            send: { _, _ in throw PhoneTestFailure("Send failed") })
    }

    func release() {
        held?.resume()
        held = nil
    }
}

@MainActor @Test func a3106_progressBlocksTheWholeDraftAndCompletionKeepsSelectionOrder() async throws {
    let files = PhoneAttachments()
    let uploads = Uploads()
    let target = uploads.target()
    let bytes = Limits.uploadChunkMaxBytes * 2
    files.add(name: "first.png", to: target) { PhoneAttachmentFile(name: "first.png", data: Data(count: bytes)) }
    files.add(name: "second.txt", to: target) { PhoneAttachmentFile(name: "second.txt", data: Data()) }
    await phoneEventually("first halfway, second waiting") {
        let chips = files.chips(for: target)
        return uploads.held != nil && chips.first?.state == .uploading(0.5) && chips.last?.state == .waiting
    }
    var composer = ChatComposer(chat: "chat", text: "Compare them")
    #expect(composer.begin(chat: "chat", values: .sample, files: files.ready(for: target)) == nil)
    #expect(uploads.parts.allSatisfy { $0.workspaceID == "work" })
    #expect(uploads.parts.filter { $0.name == "first.png" }.map(\.offset) == [0, UInt64(Limits.uploadChunkMaxBytes)])
    uploads.release()
    await phoneEventually("both ready") { files.ready(for: target)?.count == 2 }
    let ready = try #require(files.ready(for: target))
    #expect(ready.map { ($0.path as NSString).lastPathComponent } == ["first.png", "second.txt"])
    #expect(ready.map(\.mediaType) == ["image/png", "text/plain"])
    #expect(composer.begin(chat: "chat", values: .sample, files: ready) == "Compare them")
    #expect(composer.begin(chat: "chat", values: .sample, files: ready) == nil)
}

@MainActor @Test func a3106_removeWhileUploadingAndAfterCompletion() async throws {
    let files = PhoneAttachments()
    let uploads = Uploads()
    let target = uploads.target()
    files.add(name: "large", to: target) {
        PhoneAttachmentFile(name: "large", data: Data(count: Limits.uploadChunkMaxBytes + 1))
    }
    files.add(name: "removed", to: target) {
        Issue.record("A selection removed while waiting must not be read.")
        return PhoneAttachmentFile(name: "removed", data: Data())
    }
    let queuedID = try #require(files.chips(for: target).last?.id)
    files.add(name: "other", to: target) { PhoneAttachmentFile(name: "other", data: Data()) }
    await phoneEventually("second part waiting") { uploads.held != nil }
    let chip = try #require(files.chips(for: target).first)
    files.remove(queuedID)
    files.remove(chip.id)
    uploads.release()
    await phoneEventually("only the second file remains") { files.ready(for: target)?.count == 1 }
    #expect(files.ready(for: target)?.first?.path.hasSuffix("/other") == true)
    files.remove(try #require(files.chips(for: target).first?.id))
    #expect(files.ready(for: target) == [])
    #expect(!ChatScreen.canSend("", values: .sample, files: files.ready(for: target)))
}

@MainActor @Test func a3106_removingAFailureUnblocksTheNextFileAndPlainTextStillSends() async throws {
    let files = PhoneAttachments()
    let uploads = Uploads()
    let target = uploads.target()
    uploads.fail = true
    for name in ["first", "second"] {
        files.add(name: name, to: target) { PhoneAttachmentFile(name: name, data: Data()) }
    }
    await phoneEventually("failed first file") { files.chips(for: target).first?.canRetry == true }
    #expect(uploads.parts.map(\.name) == ["first"])
    uploads.fail = false
    files.remove(try #require(files.chips(for: target).first?.id))
    await phoneEventually("next file ready") { files.ready(for: target)?.count == 1 }
    #expect(uploads.parts.map(\.name) == ["first", "second"])
    files.remove(try #require(files.chips(for: target).first?.id))
    var actions = ChatActions.none
    let calls = A722Calls()
    actions.send = { calls.send($0) }
    let empty = try #require(files.ready(for: target))
    #expect(try await ChatScreen.send("  text only  ", values: .sample, actions: actions, files: empty))
    #expect(calls.sent == ["  text only  "])
}

@MainActor @Test func a3106_retryUsesBytesAfterTheLocalFileGoesAndFailedSendKeepsDraft() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let url = folder.url.appendingPathComponent("notes.txt")
    let bytes = Data("picked".utf8)
    try bytes.write(to: url)
    let files = PhoneAttachments()
    let uploads = Uploads()
    uploads.fail = true
    let target = uploads.target()
    files.add(name: "notes.txt", to: target) { try await PhoneAttachmentFile.read(url) }
    files.add(name: "later", to: target) { PhoneAttachmentFile(name: "later", data: Data()) }
    await phoneEventually("upload failure") { files.chips(for: target).first?.canRetry == true }
    #expect(files.chips(for: target).last?.state == .waiting)
    let chip = try #require(files.chips(for: target).first)
    #expect(chip.state == .failed("Disk full"))
    #expect(!ChatScreen.canSend("draft", values: .sample, files: files.ready(for: target)))
    try FileManager.default.removeItem(at: url)
    uploads.fail = false
    files.retry(chip.id, on: uploads.target(record: "work"))
    #expect(files.ready(for: target) == nil)
    files.retry(chip.id, on: target)
    await phoneEventually("retried from bytes") { files.ready(for: target)?.count == 2 }
    #expect(uploads.parts.map(\.data) == [bytes, bytes, Data()])
    #expect(uploads.parts.prefix(2).map(\.uploadID) == [chip.id, chip.id])

    var values = ChatValues.sample
    values.chatID = target.route.chatID
    values.workspace.id = target.route.workspaceID
    var actions = ChatActions.none
    actions.attachmentTarget = target
    var composer = ChatComposer(chat: values.chatID, text: "draft")
    let ready = try #require(files.ready(for: target))
    let draft = composer.begin(chat: values.chatID, values: values, files: ready)
    let sent = try #require(draft)
    await #expect(throws: PhoneTestFailure.self) {
        try await ChatScreen.send(sent, values: values, actions: actions, files: ready)
    }
    composer.finish(chat: values.chatID, sent: sent, delivered: false)
    #expect(composer.showsError(chat: values.chatID))
    #expect(composer.text(of: values.chatID) == "draft")
    #expect(files.ready(for: target) == ready)
    #expect(composer.refusal(chat: values.chatID) == nil)
    let another = composer.begin(chat: values.chatID, values: values, files: ready)
    #expect(another == "draft")
    composer.finish(chat: values.chatID, sent: sent, delivered: false, refusal: "Too many prompt blocks.")
    #expect(composer.refusal(chat: values.chatID) == "Too many prompt blocks.")
    composer.edit("changed", chat: values.chatID)
    #expect(composer.refusal(chat: values.chatID) == nil)
}

@MainActor @Test func a3106_oversizedFileAndLinksNeverReachTheHost() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let url = folder.url.appendingPathComponent("large.bin")
    try Data().write(to: url)
    let handle = try FileHandle(forWritingTo: url)
    let size = Limits.attachmentMaxBytes + 1
    try handle.truncate(atOffset: UInt64(size))
    try handle.close()
    await #expect(throws: AttachmentUploadError.tooLarge(bytes: size)) { try await PhoneAttachmentFile.read(url) }
    let link = folder.url.appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
    await #expect(throws: CocoaError.self) { try await PhoneAttachmentFile.read(link) }
    await #expect(throws: CocoaError.self) { try await PhoneAttachmentFile.read(folder.url) }
    let uploads = Uploads()
    let target = uploads.target()
    let files = PhoneAttachments()
    files.add(name: "large.bin", to: target) { try await PhoneAttachmentFile.read(url) }
    await phoneEventually("too large") {
        if case .failed(let reason) = files.chips(for: target).first?.state { return reason.contains("Too large") }
        return false
    }
    #expect(files.chips(for: target).first?.canRetry == false)
    #expect(files.ready(for: target) == nil)
    #expect(uploads.parts.isEmpty)
}

/// PhoneTestHost answers uploads with done. Keep its handshake, recorded
/// commands and prompts, and supply the status that an upload returns.
private struct UploadTransport: Transport {
    let base: PhoneTestTransport

    func send(_ frame: Data) async throws {
        guard case .message(let message) = try FrameCodec.decodeFromClient(frame),
              case .command(let command) = message.body, case .uploadAttachment(let part) = command.body else {
            return try await base.send(frame)
        }
        _ = try await base.host.answer(base.dial, message)
        var reply = BNHostMessage()
        reply.commandResult.commandID = command.commandID
        reply.commandResult.upload = status(part)
        await base.wire.push(try FrameCodec.encode(reply))
    }

    func receive() async throws -> Data? { try await base.receive() }
    func close() async { await base.close() }
}

private struct UploadDialer: TransportDialer {
    let host: PhoneTestHost
    let endpoint: URL?

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return UploadTransport(base: PhoneTestTransport(host: host, dial: dial, wire: wire))
    }
}

@MainActor @Test func a3106_realUploadAndSteeredPromptStayOnTheSelectedRecordAndChat() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let first = PhoneTestHost()
    let second = PhoneTestHost()
    var records: [HostRecord] = []
    for (port, host) in [(7433, first), (7434, second)] {
        var snapshot = phoneSnapshot(chatState: .running)
        snapshot.chats[0].capabilities = ["steer"]
        snapshot.chats.append(phoneSnapshot(chat: "other").chats[0])
        var reset = phoneSession()
        reset.chat = snapshot.chats[0]
        await host.set(snapshot: snapshot)
        await host.set(session: reset, for: "chat-1")
        await host.set(session: phoneSession(chat: "other"), for: "other")
        let url = try #require(URL(string: "ws://127.0.0.1:\(port)/v1/socket"))
        records.append(try await pairedRecord(id: "rec-\(port)", url: url, host: host, keys: keys))
    }
    try folder.records.save(records)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { UploadDialer(host: $0.port == 7434 ? second : first, endpoint: $0) },
        hasTailnet: { true }, timing: phoneTestTiming, makeTerminalSurface: { PhoneRecordingSurface() })
    model.start()
    await phoneEventually("both machines") { model.hosts.count == 2 && model.hosts.allSatisfy { $0.state == .ready && !$0.catchingUp } }
    model.watchChat("chat-1", on: records[1].id)
    await phoneEventually("second machine's chat") { !model.chatCatchingUp }
    let actions = PhoneRoot.chatActions(of: model, recordID: records[1].id, workspaceID: "ws-1", back: {}, openTerminal: {})
    let target = try #require(actions.attachmentTarget)
    #expect(model.attachmentTarget(recordID: records[0].id, workspaceID: "ws-1") == nil)
    #expect(model.attachmentTarget(recordID: records[1].id, workspaceID: "different") == nil)
    let values = try #require(PhoneRoot.chatValues(of: model, recordID: records[1].id, workspaceID: "ws-1"))
    let files = PhoneAttachments()
    for name in ["notes.txt", "photo.jpg"] {
        files.add(name: name, to: target) { PhoneAttachmentFile(name: name, data: Data([1])) }
    }
    await phoneEventually("two ready files") { files.ready(for: target)?.count == 2 }
    let ready = try #require(files.ready(for: target))
    #expect(try await ChatScreen.send(" Read these ", values: values, actions: actions, files: ready))
    #expect(!ChatScreen.showsStop("", values: values, hasFiles: true))
    #expect(try await ChatScreen.send(" \n ", values: values, actions: actions, files: ready))
    let commands = await second.commands
    let parts = commands.compactMap { if case .uploadAttachment(let part) = $0 { part } else { nil } }
    try #require(parts.count == 2)
    #expect(parts.allSatisfy { $0.workspaceID == "ws-1" })
    let prompts = commands.compactMap { if case .sendPrompt(let prompt) = $0 { prompt } else { nil } }
    try #require(prompts.count == 2)
    #expect(prompts.allSatisfy { $0.chatID == "chat-1" && $0.steer })
    #expect(prompts[0].blocks.first?.text == " Read these ")
    #expect(prompts[0].blocks.dropFirst().map(\.attachment) == ready)
    #expect(prompts[1].blocks.map(\.attachment) == ready)

    actions.selectChat("other")
    await phoneEventually("another chat") { !model.chatCatchingUp && model.chat?.chatID == "other" }
    let other = try #require(model.attachmentTarget(recordID: records[1].id, workspaceID: "ws-1"))
    #expect(files.chips(for: other).isEmpty)
    await #expect(throws: (any Error).self) { try await target.send("late", ready) }
    await #expect(throws: (any Error).self) { try await actions.send("late text") }
    await #expect(throws: (any Error).self) { try await target.upload(parts[0]) }
    actions.selectChat("chat-1")
    await phoneEventually("back on the original chat") { !model.chatCatchingUp && model.chat?.chatID == "chat-1" }
    // The next queued file still belongs here. A delayed tap on Send does not.
    #expect(try await target.upload(parts[0]).complete)
    await #expect(throws: (any Error).self) { try await actions.send("late text") }
    model.watchChat("chat-1", on: records[0].id)
    await phoneEventually("same chat ID, different machine") { !model.chatCatchingUp }
    let machine = try #require(model.attachmentTarget(recordID: records[0].id, workspaceID: "ws-1"))
    #expect(files.chips(for: machine).isEmpty)
    await #expect(throws: (any Error).self) { try await target.send("late", ready) }
    await #expect(throws: (any Error).self) { try await target.upload(parts[0]) }
    #expect(await first.commands.allSatisfy {
        switch $0 {
        case .uploadAttachment, .sendPrompt: false
        default: true
        }
    })
    #expect(await second.commands.filter { if case .sendPrompt = $0 { true } else { false } }.count == 2)
    await model.stop()
}
