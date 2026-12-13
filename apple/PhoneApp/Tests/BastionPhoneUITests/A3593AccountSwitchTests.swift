import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func a3593Owner() -> BNOrganization {
    .with {
        $0.organizationID = BastionID.make()
        $0.name = "Studio"
        $0.createdMs = 321
        $0.continueAtReset = "off"
        $0.accounts = [
            .with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Primary account for development" },
            .with { $0.accountID = BastionID.make(); $0.agent = "codex"; $0.name = "Desktop" },
            .with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Reserve" },
            .with { $0.accountID = BastionID.make(); $0.agent = "codex"; $0.name = "Mobile" },
        ]
    }
}

@MainActor @Test func a3593_cancelRefusalAndChangedOrderNeverFallBackToReplacingTheOrganization() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let model = setup.model
    let record = setup.record.id
    let owner = a3593Owner()
    try await setup.host.pushHostEvent(.with { $0.organizationUpserted = owner })
    await phoneEventually("fresh account order") { model.hosts.first?.work.organizations.contains(owner) == true }
    let source = try #require(PhoneUsageSource.live(recordID: record, model: model))
    let resolve = try #require(source.accountSwitch)
    let current = { resolve(owner.organizationID) }
    let target = try #require(current())
    #expect(target.hostID == setup.record.firstHostID && target.machine == setup.record.name)
    #expect(target.policy.automatic && target.policy.orders.count == 2)
    #expect(target.policy.orders.contains { $0.hasSuffix("Primary account for development → Reserve") })
    #expect(target.policy.orders.contains { $0.hasSuffix("Desktop → Mobile") })
    #expect(resolve("different") == nil)
    #expect(PhoneUsageSource.live(recordID: record, model: model, home: true)?.accountSwitch == nil)
    func writes() async -> [BNCommand.OneOf_Body] {
        await setup.host.commands.filter {
            switch $0 {
            case .setAccountChange, .preferClaudeAccount, .updateOrganization: true
            default: false
            }
        }
    }
    #if os(macOS)
    let machine = PhoneMachineRow(recordID: record, machine: .home, address: "home", link: .connected)
    let sheet = PhoneUsageSheet(machines: [machine]) { _ in source }
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    await phoneEventually("one switch and both orders without usage reports") {
        view.layoutSubtreeIfNeeded()
        let nodes = a3012Nodes(view)
        return nodes.count(where: { $0.id == "usage.switch.toggle" }) == 1
            && nodes.count(where: { $0.id == "usage.switch.order" }) == 2
    }
    #endif
    let action = AccountSwitchAction()
    #expect(await action.prepare(target, current: current))
    action.cancel()
    await action.confirm(current: current)
    #expect(await writes().isEmpty)

    // The test Mac answers commands it doesn't implement with Done. This is
    // not an organization event and must never change the onscreen switch.
    #expect(await action.prepare(target, current: current))
    await action.confirm(current: current)
    #expect(action.message != nil && !action.busy)
    #expect(current() == target)
    let requests = await writes()
    #expect(requests == [.setAccountChange(target.policy.request)])
    let request = try #require(requests.first)
    guard case .setAccountChange(let change) = request else {
        Issue.record("Expected only the switching policy command")
        return
    }
    #expect(change.expectedAccounts == owner.accounts && change.expectedAccountChange.isEmpty)
    #expect(change.createdMs == owner.createdMs && change.accountChange == "manual")

    #expect(await action.prepare(target, current: current))
    var changed = owner
    changed.accounts.swapAt(0, 2)
    try await setup.host.pushHostEvent(.with { $0.organizationUpserted = changed })
    await phoneEventually("the new order replaces the confirmed one") { current()?.policy.owner == changed }
    await action.confirm(current: current)
    #expect(await writes() == requests)
    let reordered = try #require(current())
    #expect(await action.prepare(reordered, current: current))
    model.modelListsConnection[record, default: 0] += 1
    #expect(current() == nil)
    await action.confirm(current: current)
    #expect(await writes() == requests)
}
