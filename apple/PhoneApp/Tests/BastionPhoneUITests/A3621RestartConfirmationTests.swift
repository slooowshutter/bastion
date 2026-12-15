import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3621_onlyAConfirmedExplicitRestartFromTheOriginalPhoneStreamIsShown() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let model = setup.model
    let record = setup.record.id
    let source = try #require(PhoneUsageSource.live(recordID: record, model: model))
    let waiting = try #require(source.waiting)
    let owner = BNOrganization.with { $0.organizationID = BastionID.make(); $0.name = "Review" }
    let project = BNProject.with {
        $0.projectID = BastionID.make()
        $0.organizationID = owner.organizationID
        $0.kind = .git
        $0.name = "Standings"
    }
    let space = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = project.projectID
        $0.name = "Review standings"
        $0.state = .ready
    }
    let chat = BNChat.with {
        $0.chatID = BastionID.make()
        $0.workspaceID = space.workspaceID
        $0.title = "Review standings"
        $0.agent = "claude"
        $0.lastSeq = 2
        $0.state = .limitWait
    }
    try await setup.host.pushHostEvent(.with { $0.organizationUpserted = owner })
    try await setup.host.pushHostEvent(.with { $0.projectUpserted = project })
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = space })
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = chat })
    let current = { waiting()?.first }
    await phoneEventually("one inherited choice") { current()?.policy.id == chat.chatID }
    let choice = try #require(current())
    let action = UsageWaitAction()
    #expect(choice.policy.automatic)
    try #require(await action.prepare(choice, current: current))
    await action.confirm(current: current)
    #expect(action.busy && action.confirmed == nil)
    var changed = chat
    changed.continueAtReset = "off"
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = changed })
    await phoneEventually("the phone received the explicit choice") { current()?.policy.automatic == false }
    action.updated(current())
    await phoneEventually("the matching stream confirmed the setting") { action.confirmed != nil }
    let outcome = action.confirmed?.policy.restartNotice(now: source.now, timeZone: .current, locale: .current)
    #expect(outcome == "“Review standings” waits for you.")
    model.modelListsConnection[record, default: 0] += 1
    action.updated(current())
    #expect(action.confirmed == nil)
    let writes = await setup.host.commands.filter { if case .checkedChatAction = $0 { true } else { false } }
    #expect(writes.count == 1)
}
