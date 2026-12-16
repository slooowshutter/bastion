#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private actor WindowRequests {
    private(set) var commands = [BNCommand]()
    func hold(_ command: BNCommand) { commands.append(command) }
}

private struct WindowDialer: TransportDialer {
    let inner: PhoneTestDialer
    let requests: WindowRequests
    var endpoint: URL? { inner.endpoint }

    func dial() async throws -> any Transport {
        Link(inner: try await inner.dial(), requests: requests)
    }

    struct Link: Transport {
        let inner: any Transport
        let requests: WindowRequests
        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
        func send(_ frame: Data) async throws {
            if case .message(let message) = try FrameCodec.decodeFromClient(frame),
               case .command(let command) = message.body {
                switch command.body {
                case .readResetWindow, .setResetWindow:
                    await requests.hold(command)
                    return
                default: break
                }
            }
            try await inner.send(frame)
        }
    }
}

private func owner95() -> BNOrganization {
    .with {
        $0.organizationID = BastionID.make()
        $0.name = "Studio"
        $0.createdMs = 1
        $0.accounts = ["Primary", "Backup"].map { name in
            .with { $0.accountID = BastionID.make(); $0.name = name; $0.agent = "claude" }
        }
    }
}

@MainActor @Test(arguments: ["save", "disabled", "reload", "disconnect", "replaced"])
func a4595_reviewAndReadBackInTheSameUsageVisit(_ scenario: String) async throws {
    let requests = WindowRequests()
    let host = PhoneTestHost()
    let folder = try PhoneTempFolder().make()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let owner = owner95()
    var snapshot = phoneSnapshot()
    snapshot.organizations = [owner]
    snapshot.projects[0].organizationID = owner.organizationID
    await host.set(snapshot: snapshot)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { WindowDialer(inner: PhoneTestDialer(host: host, url: $0), requests: requests) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    model.setActive(true, chatID: nil)
    defer { Task { await model.stop(); folder.remove() } }
    let row = PhoneMachineRow(recordID: record.id, machine: PhoneRoot.machine(of: record),
                              address: PairingAddress.text(of: record.endpoint), link: .connected)
    await phoneEventually("the current Mac has one verified organization") {
        PhoneUsageSource.live(recordID: record.id, model: model)?.resetDefaults?(row)?.count == 1
    }
    let source = try #require(PhoneUsageSource.live(recordID: record.id, model: model))
    let sheet = PhoneUsageSheet(machines: [row], source: { _ in source }, changes: (model, { true }))
        .frame(width: PhoneTheme.Drawer.width).environment(\.scenePhase, .active)
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    @MainActor func node(_ suffix: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == "usage.window." + suffix }
    }
    @MainActor func enabled(_ suffix: String) -> Bool {
        node(suffix)?.object.isAccessibilityEnabled?() == true
    }
    await phoneEventually("the explicit check is ready") { enabled("check") }
    let check = try #require(node("check"))
    let label = check.object.accessibilityLabel?() ?? ""
    #expect(label.contains(owner.name) && label.contains(record.name))
    #expect(!enabled("5h") && !enabled("24h") && !enabled("any"))
    #expect(await requests.commands.isEmpty)
    try #require(check.press())
    await phoneEventually("one check") { await requests.commands.count == 1 }
    #expect(!enabled("check"))
    let read = try #require(await requests.commands.first)
    let target = read.readResetWindow
    #expect(target.createdMs == owner.createdMs && target.organizationID == owner.organizationID)
    #expect(target.organizationName == owner.name && target.expectedContinueAtReset == owner.continueAtReset)
    var reply = BNHostMessage()
    reply.commandResult.commandID = read.commandID
    reply.commandResult.resetWindow.target = target
    reply.commandResult.resetWindow.window = "any"
    try await host.push(reply)
    await phoneEventually("the Mac confirmed Any") { enabled("5h") && enabled("24h") && !enabled("any") }
    try #require(node("24h")?.press() == true)
    await phoneEventually("a separate review is open") { enabled("save") }
    try #require(node("cancel")?.press() == true)
    await phoneEventually("cancellation leaves the earlier reading") { enabled("5h") && !enabled("any") }
    try #require(node("5h")?.press() == true)
    await phoneEventually("review the five-hour window") { enabled("save") }
    let save = try #require(node("save"))
    #expect(await requests.commands.count == 1)
    if scenario == "disabled" || scenario == "replaced" || scenario == "reload" {
        if scenario == "reload" {
            let refresh = try #require(a3012Nodes(view).first { $0.id == "usage.refresh" })
            try #require(refresh.press())
        } else {
            var changed = owner
            if scenario == "disabled" { changed.continueAtReset = "off" }
            else { changed.createdMs += 1 }
            try await host.pushHostEvent(.with { $0.organizationUpserted = changed })
        }
        await phoneEventually("the review retired") { node("save") == nil && node("check") != nil }
        #expect(enabled("check") == (scenario != "disabled"))
        #expect(!enabled("5h") && !enabled("24h") && !enabled("any"))
        _ = save.press()
        await Task.yield()
        #expect(await requests.commands.count == 1)
        return
    }
    try #require(save.press())
    _ = save.press()
    await phoneEventually("one write after a double tap") { await requests.commands.count == 2 }
    let write = try #require(await requests.commands.last)
    #expect(write.setResetWindow.target == target)
    #expect(write.setResetWindow.expectedRevision.isEmpty && write.setResetWindow.window == "5h")
    if scenario == "disconnect" {
        await host.dropAll()
        await phoneEventually("the original visit is no longer valid") { source.resetDefaults?(row) == nil }
        await phoneEventually("the same Mac reconnected") {
            PhoneUsageSource.live(recordID: record.id, model: model)?.resetDefaults?(row)?.count == 1
        }
        #expect(node("message") == nil && !enabled("save"))
        #expect(await requests.commands.count == 2)
        return
    }
    try await host.push(.with {
        $0.commandResult.commandID = write.commandID
        $0.commandResult.done = BNDone()
    })
    await phoneEventually("read back after acknowledgement") { await requests.commands.count == 3 }
    #expect(node("message") == nil && !enabled("check"))
    let verify = try #require(await requests.commands.last)
    #expect(verify.readResetWindow == target)
    reply.commandResult.commandID = verify.commandID
    reply.commandResult.resetWindow.window = "5h"
    reply.commandResult.resetWindow.revision = BastionID.make()
    try await host.push(reply)
    await phoneEventually("only the fresh reply selects five hours") {
        !enabled("5h") && enabled("24h") && enabled("any") && node("message") != nil
    }
    #expect(await requests.commands.count == 3)
}

@MainActor @Test func a4595_blockedWaitShowsAnOffSwitchAndKeepsAnExplicitMove() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let owner = owner95()
    var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make(), chatState: .limitWait, lastSeq: 2)
    snapshot.organizations = [owner]
    snapshot.projects[0].projectID = BastionID.make()
    snapshot.projects[0].organizationID = owner.organizationID
    snapshot.projects[0].kind = .git
    snapshot.workspaces[0].projectID = snapshot.projects[0].projectID
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].account = "Primary"
    snapshot.chats[0].capabilities = ["account", "limits"]
    snapshot.chats[0].continueAtReset = "on"
    snapshot.chats[0].resetTooFar = true
    snapshot.chats[0].resetsAtMs = UInt64(Date().addingTimeInterval(Limits.resetDayWait).timeIntervalSince1970 * 1000)
    await setup.host.set(snapshot: snapshot)
    let model = setup.model
    let record = setup.record.id
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("verified wait") {
        PhoneUsageSource.live(recordID: record, model: model)?.waiting?()?.first?.policy.resetTooFar == true
    }
    let source = try #require(PhoneUsageSource.live(recordID: record, model: model))
    let waiting = try #require(source.waiting)
    let selected = try #require(waiting()?.first)
    #expect(selected.policy.automatic && selected.policy.canChange && !selected.policy.canChangeRestart)
    let move = PhoneUsageWaitChoice(selected, recordID: record, model: model, live: waiting)
    let visit = try #require(move)
    #expect(visit.current(in: model)?.alternatives == ["Backup"])
    let list = PhoneUsageWaitList(now: source.now, model: model, recordID: record, available: { true }, current: waiting)
    let (window, root) = PhoneSnapshot.laidOutView(of: list.frame(width: PhoneTheme.Drawer.width),
                                                 dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(root)
    let toggle = try #require(nodes.first { $0.id == "usage.wait.toggle" })
    #expect(toggle.object.isAccessibilityEnabled?() == false)
    let value: (() -> Any?)? = toggle.object.accessibilityValue
    #expect((value?() as? NSNumber)?.boolValue == false)
    let detail = try #require(nodes.first { $0.id == "usage.wait.detail" })
    let spoken: (() -> Any?)? = detail.object.accessibilityValue
    let line = spoken?() as? String ?? detail.object.accessibilityLabel?() ?? ""
    #expect(line.contains("Waits for you, the reset is too far"))
    #expect(nodes.first { $0.id == "usage.wait.choose" }?.object.isAccessibilityEnabled?() == true)
    _ = toggle.press()
    await Task.yield()
    let commands = await setup.host.commands
    #expect(!commands.contains { if case .checkedChatAction = $0 { true } else { false } })
}
#endif
