import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3598_onlyAConfirmedCurrentWaitCanArmAndTheStreamOwnsTheSwitch() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let model = setup.model
    let record = setup.record.id
    let source = try #require(PhoneUsageSource.live(recordID: record, model: model))
    let waiting = try #require(source.waiting)
    #expect(waiting()?.isEmpty == true)
    #expect(PhoneUsageSource.live(recordID: record, model: model, home: true)?.waiting == nil)

    let owner = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.name = "Review"
        $0.accounts = [.with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Personal" }]
    }
    let project = BNProject.with {
        $0.projectID = BastionID.make()
        $0.organizationID = owner.organizationID
        $0.name = "Standings"
        $0.kind = .git
    }
    let space = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = project.projectID
        $0.name = "Standings review"
        $0.state = .ready
    }
    let chat = BNChat.with {
        $0.chatID = BastionID.make()
        $0.workspaceID = space.workspaceID
        $0.agent = "claude"
        $0.account = "Personal"
        $0.title = "Check standings before the release"
        $0.activeMs = UInt64(source.now.timeIntervalSince1970 * 1000)
        $0.lastSeq = 2
        $0.state = .limitWait
        $0.continueAtReset = "off"
    }
    try await setup.host.pushHostEvent(.with { $0.organizationUpserted = owner })
    try await setup.host.pushHostEvent(.with { $0.projectUpserted = project })
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = space })
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = chat })
    let current = { waiting()?.first }
    await phoneEventually("one new wait from the current host stream") { current()?.policy.id == chat.chatID }
    let target = try #require(current())
    #expect(target.hostID == setup.record.firstHostID && target.machine == setup.record.name)
    #expect(target.policy.canChange && !target.policy.automatic)
    let detail = target.policy.detail(now: source.now, timeZone: .current, locale: .current)
    #expect(detail.contains("Reset time unknown") && detail.contains("Waits for you"))
    #if os(macOS)
    let list = PhoneUsageWaitList(now: source.now, current: { waiting() })
    let (window, view) = PhoneSnapshot.laidOutView(of: list.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    await phoneEventually("one independent restart switch in the narrow list") {
        view.layoutSubtreeIfNeeded()
        let nodes = a3012Nodes(view)
        return nodes.count(where: { $0.id == "usage.wait.toggle" }) == 1
            && nodes.contains(where: { $0.id == "usage.wait.detail" })
    }
    #endif
    func writes() async -> [BNCommand.OneOf_Body] {
        await setup.host.commands.filter {
            switch $0 {
            case .checkedChatAction, .updateChat, .retryChat, .updateOrganization: true
            default: false
            }
        }
    }
    let action = UsageWaitAction()
    #expect(await action.prepare(target, current: current))
    action.cancel()
    await action.confirm(current: current)
    #expect(await writes().isEmpty)
    #expect(await action.prepare(target, current: current))
    await action.confirm(current: current)
    let request = BNCheckedChatAction.with { $0.expected = chat; $0.continueAtReset = true }
    #expect(await writes() == [.checkedChatAction(request)])
    // Done is only an acknowledgement. The host still reports the old choice.
    #expect(action.busy && current() == target)
    #expect(await action.prepare(target, current: current) == false)
    var changed = chat
    changed.continueAtReset = "on"
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = changed })
    await phoneEventually("the owner sees the updated preference") { current()?.policy.automatic == true }
    action.updated(current())
    #expect(!action.busy)
    let updated = try #require(current())
    #expect(await action.prepare(updated, current: current))
    changed.state = .idle
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = changed })
    await phoneEventually("a retired wait no longer has a control") { waiting()?.isEmpty == true }
    await action.confirm(current: current)
    #expect(await writes() == [.checkedChatAction(request)])
    var pending = chat
    pending.pendingApprovals = 1
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = pending })
    await phoneEventually("a wait with a pending approval is read only") { current()?.policy.canChange == false }
    let blocked = try #require(current())
    if await action.prepare(blocked, current: current) {
        await action.confirm(current: current)
        #expect(action.message != nil && !action.busy)
    }
    #expect(await writes() == [.checkedChatAction(request)])
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = chat })
    await phoneEventually("a different wait appears") { current() == target }
    #expect(await action.prepare(target, current: current))
    model.modelListsConnection[record, default: 0] += 1
    #expect(waiting() == nil)
    await action.confirm(current: current)
    #expect(await writes() == [.checkedChatAction(request)])
}
