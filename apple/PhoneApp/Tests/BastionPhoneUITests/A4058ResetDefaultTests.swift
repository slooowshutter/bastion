import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private func organization58() -> BNOrganization {
    .with {
        $0.organizationID = BastionID.make()
        $0.createdMs = 321
        $0.name = "Studio"
        $0.accounts = [.with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "First" }]
    }
}

@MainActor private func machine58(_ record: HostRecord) -> PhoneMachineRow {
    PhoneMachineRow(recordID: record.id, machine: PhoneRoot.machine(of: record),
                    address: PairingAddress.text(of: record.endpoint), link: .connected)
}

@MainActor @Test
func a4058_cancelChangedDefaultsAndReplacedConnectionsCannotSend() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let model = setup.model
    let row = machine58(setup.record)
    let owner = organization58()
    try await setup.host.pushHostEvent(.with { $0.organizationUpserted = owner })
    await phoneEventually("the organization reached the paired Mac") { model.hosts.first?.work.organizations == [owner] }
    let source = try #require(PhoneUsageSource.live(recordID: row.id, model: model))
    let resolve = try #require(source.resetDefaults)
    #expect(PhoneUsageSource.live(recordID: row.id, model: model, home: true)?.resetDefaults == nil)
    #expect(source.accountSwitch?(owner.organizationID) == nil)
    var other = row
    other.recordID = "another"
    #expect(resolve(other) == nil)
    other = row
    other.link = .connecting
    #expect(resolve(other) == nil)
    let current = { resolve(row)?.first }
    let target = try #require(current())
    #expect(target.policy.automatic && target.policy.owner == owner)
    #expect(target.hostID == setup.record.firstHostID && target.machine == setup.record.name)
    func writes() async -> [BNCommand.OneOf_Body] {
        await setup.host.commands.filter {
            switch $0 {
            case .setResetDefault, .checkedChatAction, .updateOrganization, .setAccountChange, .preferClaudeAccount: true
            default: false
            }
        }
    }

    let action = UsageChange<ResetDefault>()
    #expect(await action.prepare(target, current: current))
    action.cancel()
    await action.confirm(current: current)
    #expect(await writes().isEmpty)

    // This test Mac has no preference implementation. A refusal or a bare
    // acknowledgement is never a reason to flip the switch locally.
    #expect(await action.prepare(target, current: current))
    await action.confirm(current: current)
    #expect(action.message != nil && !action.busy && action.confirmed == nil)
    #expect(current() == target)
    let sent = await writes()
    #expect(sent == [.setResetDefault(target.policy.request)])

    #expect(await action.prepare(target, current: current))
    var changed = owner
    changed.continueAtReset = "off"
    try await setup.host.pushHostEvent(.with { $0.organizationUpserted = changed })
    await phoneEventually("the stream changed the default") { current()?.policy.automatic == false }
    await action.confirm(current: current)
    #expect(await writes() == sent)
    let fresh = try #require(current())
    #expect(await action.prepare(fresh, current: current))
    model.modelListsConnection[row.id, default: 0] += 1
    #expect(current() == nil)
    await action.confirm(current: current)
    #expect(await writes() == sent)
}

#if os(macOS)
import AppKit

@MainActor @Test
func a4058_onlyTheSingleVerifiedOwnerOnTheSelectedMachineGetsAControl() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let model = setup.model
    let row = machine58(setup.record)
    let source = try #require(PhoneUsageSource.live(recordID: row.id, model: model))
    let resolve = try #require(source.resetDefaults)
    #expect(resolve(row)?.isEmpty == true)
    let sheet = PhoneUsageSheet(machines: [row]) { _ in source }
    let (window, view) = PhoneSnapshot.laidOutView(
        of: sheet.frame(width: 320).environment(\.scenePhase, .active), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func toggles() -> [A3012Node] {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).filter { $0.id == "usage.reset.toggle" }
    }
    await phoneEventually("the Usage report is showing") { a3012Nodes(view).contains { $0.id == "usage.period" } }
    #expect(toggles().isEmpty)
    let owner = organization58()
    try await setup.host.pushHostEvent(.with { $0.organizationUpserted = owner })
    await phoneEventually("one reset default without an account order") { toggles().count == 1 }
    let spoken = try #require(toggles().first?.object.accessibilityLabel?())
    #expect(spoken.contains(owner.name) && spoken.contains(setup.record.name))
    #expect(!a3012Nodes(view).contains { $0.id == "usage.switch.toggle" })
    var ambiguous = organization58()
    ambiguous.name = owner.name.uppercased()
    ambiguous.accounts[0].name = "Second"
    try await setup.host.pushHostEvent(.with { $0.organizationUpserted = ambiguous })
    await phoneEventually("ambiguous organization names retire the control") {
        model.hosts.first?.work.organizations.count == 2 && toggles().isEmpty
    }
    #expect(resolve(row)?.isEmpty == true)
    let sent = await setup.host.commands
    #expect(!sent.contains { if case .setResetDefault = $0 { true } else { false } })
}
#endif
