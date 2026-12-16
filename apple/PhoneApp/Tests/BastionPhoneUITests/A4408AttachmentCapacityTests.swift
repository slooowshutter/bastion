import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor
private final class CapacityUploads {
    var attempts: [String] = []
    var offline = false

    func target(record: String = "one", workspace: String = "workspace", chat: String = "chat") -> PhoneAttachmentTarget {
        PhoneAttachmentTarget(
            route: .init(recordID: record, workspaceID: workspace, chatID: chat),
            upload: { part in
                self.attempts.append(part.name)
                if self.offline { throw PhoneTestFailure("Offline") }
                var reply = BNUploadStatus()
                reply.received = part.totalBytes
                reply.complete = true
                reply.path = ".context/attachments/\(part.uploadID)/\(part.name)"
                return reply
            },
            send: { _, _ in Issue.record("Picking files must never send a prompt.") })
    }
}

@MainActor @Test func a4408_rejectsWholeBatchBeforeReadingAndKeepsQueuedAndFailedChips() async throws {
    let files = PhoneAttachments()
    let uploads = CapacityUploads()
    let target = uploads.target()
    let limit = Limits.promptBlocksMax
    let text = "Compare"
    func refused(_ count: Int) -> String? {
        files.addSelection(Array(0..<count), to: target, text: text, name: { _ in "Photo" }) { _ in
            Issue.record("The picker must reject the entire selection before reading.")
            return PhoneAttachmentFile(name: "unexpected.jpg", data: Data())
        }
    }
    #expect(refused(limit)?.contains("\(limit - 1) more attachments") == true)
    #expect(files.chips(for: target).isEmpty)
    #expect(uploads.attempts.isEmpty)

    uploads.offline = true
    let names = (0..<(limit - 2)).map { "\($0).txt" }
    let problem = files.addSelection(names, to: target, text: text, name: { $0 }) {
        PhoneAttachmentFile(name: $0, data: Data())
    }
    #expect(problem == nil)
    let ids = files.chips(for: target).map(\.id)
    #expect(refused(2)?.contains("1 more attachment") == true)
    await phoneEventually("first upload failed") { files.chips(for: target).first?.canRetry == true }
    #expect(files.chips(for: target).last?.state == .waiting)
    #expect(refused(2)?.contains("1 more attachment") == true)
    #expect(files.chips(for: target).map(\.id) == ids)
    #expect(files.capacityProblem(adding: limit, to: uploads.target(record: "two"), text: "") == nil)
    #expect(files.capacityProblem(adding: limit, to: uploads.target(workspace: "other"), text: "") == nil)
    #expect(files.capacityProblem(adding: limit, to: uploads.target(chat: "other"), text: "") == nil)
    let first = try #require(ids.first)
    uploads.offline = false
    files.retry(first, on: target)
    await phoneEventually("retry and all pending files") { files.ready(for: target)?.count == names.count }
    #expect(uploads.attempts == [names[0]] + names)
    #expect(files.ready(for: target)?.map { ($0.path as NSString).lastPathComponent } == names)
}

@MainActor @Test func a4408_fullSelectionRechecksTextAndSteersOnlyWithinTheBlockLimit() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    var snapshot = phoneSnapshot(chatState: .running)
    snapshot.chats[0].capabilities = ["steer"]
    var reset = phoneSession()
    reset.chat = snapshot.chats[0]
    await host.set(snapshot: snapshot)
    await host.set(session: reset, for: "chat-1")
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let model = phoneModel(folder, host: host, keys: keys)
    model.start()
    await phoneEventually("connected") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("watching the running chat") { model.chat != nil && !model.chatCatchingUp }
    let values = try #require(PhoneRoot.chatValues(of: model, recordID: record.id, workspaceID: "ws-1"))
    let actions = PhoneRoot.chatActions(of: model, recordID: record.id, workspaceID: "ws-1", back: {}, openTerminal: {})
    let live = try #require(actions.attachmentTarget)
    let uploads = CapacityUploads()
    let target = uploads.target(record: record.id, workspace: live.route.workspaceID, chat: values.chatID)
    let files = PhoneAttachments()
    let whitespace = " \n\t"
    let names = (0..<Limits.promptBlocksMax).map { "\($0).jpg" }
    let problem = files.addSelection(names, to: target, text: whitespace, name: { _ in "Photo" }) {
        PhoneAttachmentFile(name: $0, data: Data())
    }
    #expect(problem == nil)
    await phoneEventually("full selection uploaded") { files.ready(for: target)?.count == names.count }
    let first = try #require(files.chips(for: live).first)
    let ready = try #require(files.ready(for: live))
    #expect(files.capacityProblem(adding: 1, to: target, text: whitespace)?.contains("full") == true)
    #expect(try await ChatScreen.send(whitespace, values: values, actions: actions, files: ready))
    var composer = ChatComposer(chat: values.chatID, text: whitespace)
    let text = "Include this"
    composer.edit(text, chat: values.chatID)
    #expect(files.capacityProblem(adding: 0, to: target, text: text)?.contains("Remove") == true)
    #expect(composer.begin(chat: values.chatID, values: values, files: ready) == nil)
    #expect(composer.text(of: values.chatID) == text)
    #expect(try await ChatScreen.send(text, values: values, actions: actions, files: ready) == false)
    files.remove(first.id)
    #expect(files.capacityProblem(adding: 0, to: target, text: text) == nil)
    let fewer = try #require(files.ready(for: target))
    #expect(composer.begin(chat: values.chatID, values: values, files: fewer) == text)
    #expect(try await ChatScreen.send(text, values: values, actions: actions, files: fewer))
    let prompts = await host.commands.compactMap { if case .sendPrompt(let prompt) = $0 { prompt } else { nil } }
    await model.stop()
    try #require(prompts.count == 2)
    #expect(prompts.allSatisfy { $0.chatID == live.route.chatID && $0.steer && $0.blocks.count == Limits.promptBlocksMax })
    #expect(prompts[0].blocks.map(\.attachment) == ready)
    #expect(prompts[1].blocks.first?.text == text)
    #expect(prompts[1].blocks.dropFirst().map(\.attachment) == Array(ready.dropFirst()))
}
