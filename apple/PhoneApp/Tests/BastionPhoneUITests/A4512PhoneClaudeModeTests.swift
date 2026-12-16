import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private actor A4512Requests {
    private(set) var commands = [BNCommand]()
    func hold(_ command: BNCommand) { commands.append(command) }
}

private struct A4512Dialer: TransportDialer {
    let inner: PhoneTestDialer
    let requests: A4512Requests
    var endpoint: URL? { inner.endpoint }

    func dial() async throws -> any Transport {
        Link(inner: try await inner.dial(), requests: requests)
    }

    struct Link: Transport {
        let inner: any Transport
        let requests: A4512Requests
        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
        func send(_ frame: Data) async throws {
            if case .message(let message) = try FrameCodec.decodeFromClient(frame),
               case .command(let command) = message.body {
                switch command.body {
                case .readClaudeNewChatMode, .setClaudeNewChatMode:
                    await requests.hold(command)
                    return
                default: break
                }
            }
            try await inner.send(frame)
        }
    }
}

@MainActor @Test(arguments: ["confirmed", "stale read", "hidden", "replaced", "disconnect", "order"])
func a4512_newChatChoiceNeedsALiveVisitAndCheckedReadback(_ scenario: String) async throws {
    let host = PhoneTestHost()
    let requests = A4512Requests()
    let folder = try PhoneTempFolder().make()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let owner = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.name = "Studio"
        $0.createdMs = 100
        $0.accounts = ["Primary", "Backup"].map { name in
            .with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = name }
        }
    }
    var snapshot = phoneSnapshot()
    snapshot.organizations = [owner]
    snapshot.projects[0].organizationID = owner.organizationID
    await host.set(snapshot: snapshot)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { A4512Dialer(inner: PhoneTestDialer(host: host, url: $0), requests: requests) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    let picker = PhoneAccountPicker(model)
    await phoneEventually("connected to the Mac") { picker.option("Primary", on: record.id)?.epoch != nil }
    let first = try #require(picker.option("Primary", on: record.id))
    let other = try #require(picker.option("Backup", on: record.id))
    let target = try #require(picker.modeTarget(first))
    #expect(picker.modeTarget(other) == nil)
    #if os(macOS)
    // Dismissing the mounted account screen invalidates this picker's visit.
    var closeWindow: (@MainActor () -> Void)?
    defer { closeWindow?() }
    if scenario == "confirmed" {
        let source = try #require(PhoneUsageSource.live(recordID: record.id, model: model, home: true))
        let cards = PhoneAccountWindows(
            accounts: PhoneHomeUsageAccount.claudeRows(.init(), organizations: source.organizations), host: source,
            scope: "settings.accounts", choice: .constant(.five), priority: (picker, record.id), modeAvailable: { true })
        let (window, view) = PhoneSnapshot.laidOutView(
            of: cards.frame(width: PhoneTheme.Drawer.width), dynamicTypeSize: PhoneTheme.largestTextSize)
        let nodes = a3012Nodes(view)
        #expect(nodes.filter { $0.id == "settings.accounts.mode.check" }.count == 1)
        #expect(!nodes.contains { $0.id == "settings.accounts.mode.most-room" })
        closeWindow = { window.orderOut(nil) }
    }
    #endif
    let visit = picker.modeVisit
    await picker.editMode(nil, order: first, target: target, visit: visit, visible: { false })
    #expect(await requests.commands.isEmpty)
    let checking = Task { await picker.editMode(nil, order: first, target: target, visit: visit, visible: { true }) }
    await phoneEventually("explicit mode read") { await requests.commands.count == 1 }
    let read = try #require(await requests.commands.first)
    let request = read.readClaudeNewChatMode
    #expect(request.organizationID == owner.organizationID && request.createdMs == owner.createdMs)
    #expect(request.expectedAccounts == owner.accounts)
    #expect(await picker.prepare(other) == nil)
    if scenario == "stale read" { picker.cancel() }
    var answer = BNHostMessage()
    answer.commandResult.commandID = read.commandID
    answer.commandResult.claudeNewChatMode.target = request
    answer.commandResult.claudeNewChatMode.mode = "ordered"
    try await host.push(answer)
    await checking.value
    if scenario == "stale read" {
        #expect(picker.newChats.mode(for: target) == nil && !picker.busy)
        await picker.editMode(nil, order: first, target: target, visit: visit, visible: { true })
        #expect(await requests.commands.count == 1)
        return
    }
    #expect(picker.newChats.mode(for: target) == .ordered)
    let checked = picker.modeVisit
    await picker.editMode(.mostRoom, order: first, target: target, visit: visit, visible: { true })
    #expect(await requests.commands.count == 1)
    if scenario == "order" {
        _ = try #require(await picker.prepare(other))
        #expect(picker.modeTarget(first) == nil && picker.newChats.mode(for: target) == nil)
        picker.cancel()
        await picker.editMode(.mostRoom, order: first, target: target, visit: checked, visible: { true })
        #expect(await requests.commands.count == 1)
        return
    }
    let setting = Task { await picker.editMode(.mostRoom, order: first, target: target, visit: checked, visible: { true }) }
    await phoneEventually("explicit change") { await requests.commands.count == 2 }
    let write = try #require(await requests.commands.last)
    #expect(write.setClaudeNewChatMode.target == request)
    #expect(write.setClaudeNewChatMode.mode == "most-room" && write.setClaudeNewChatMode.expectedRevision.isEmpty)
    #expect(picker.busy && picker.newChats.mode(for: target) != .mostRoom)
    #expect(await picker.prepare(other) == nil)
    if scenario == "disconnect" {
        await host.dropAll()
        await setting.value
        await phoneEventually("disconnected generation is obsolete") { picker.modeTarget(first) == nil }
    } else {
        if scenario == "hidden" { picker.cancel() }
        if scenario == "replaced" {
            var replacement = owner
            replacement.createdMs += 1
            try await host.pushHostEvent(.with { $0.organizationUpserted = replacement })
            await phoneEventually("replaced organization") { picker.modeTarget(first) == nil }
        }
        try await host.push(.with {
            $0.commandResult.commandID = write.commandID
            $0.commandResult.done = BNDone()
        })
        if scenario == "confirmed" {
            await phoneEventually("read after done") { await requests.commands.count == 3 }
            #expect(picker.newChats.mode(for: target) != .mostRoom)
            let verify = try #require(await requests.commands.last)
            #expect(verify.readClaudeNewChatMode == request)
            answer.commandResult.commandID = verify.commandID
            answer.commandResult.claudeNewChatMode.mode = "most-room"
            answer.commandResult.claudeNewChatMode.revision = BastionID.make()
            try await host.push(answer)
        }
        await setting.value
    }
    #expect(!picker.busy)
    if scenario == "confirmed" {
        #expect(picker.newChats.mode(for: target) == .mostRoom)
        #expect(picker.newChats.message(for: target)?.contains("Automatic") == true)
        picker.cancel()
        #expect(picker.newChats.mode(for: target) == nil && picker.newChats.message(for: target) == nil)
    } else {
        #expect(await requests.commands.count == 2)
        #expect(picker.newChats.mode(for: target) != .mostRoom)
        #expect(picker.newChats.message(for: target)?.contains("Automatic") != true)
    }
}
