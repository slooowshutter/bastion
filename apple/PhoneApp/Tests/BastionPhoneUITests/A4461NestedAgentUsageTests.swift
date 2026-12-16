#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4461_nestedBranchesUseOnlyOneReportAndClearOnReplacement() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make(), lastSeq: 2)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].organizationID = BastionID.make()
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].createdMs = 3
    snapshot.chats[0].activeMs = 10
    let top = snapshot.chats[0]
    func child(_ title: String, of parent: BNChat) -> BNChat {
        var chat = parent
        chat.parentChatID = parent.chatID
        chat.chatID = BastionID.make()
        chat.createdMs += 1
        chat.title = title
        return chat
    }
    let lead = child("Lead", of: top)
    let outside = child("Outside", of: top)
    let build = child("Build", of: lead)
    let review = child("Review", of: lead)
    let compile = child("Compile", of: build)
    let inspect = child("Inspect", of: review)
    snapshot.chats += [lead, outside, build, review, compile, inspect]
    await setup.host.set(snapshot: snapshot)
    setup.model.start()
    setup.model.setActive(true, chatID: nil)
    setup.notifier.sceneChanged(active: true)
    await phoneEventually("verified family") { setup.model.agentSource(on: setup.record.id) != nil }

    let controls = PhoneAgentControls(setup.model)
    defer { withExtendedLifetime(controls) {} }
    let rows = PhoneRoot.drawerRows(hosts: setup.model.hosts, facts: [:], now: Date())
    let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    let details = controls.details(in: home)
    let row = try #require(rows.first)
    let selected = try #require(details.agents(row).first { $0.chat.id == lead.chatID })
    let family = try #require(PhoneAgentFamily(selected.target, in: details))
    let access = try #require(controls.toolAccess(family.id, in: home) { true })
    let turns = try #require(controls.recordedTurns(access))
    let route = PhoneAgentApproval.Route(notifier: setup.notifier) { true }
    var source = try #require(PhoneAgentBranchSource(turns, family: family, access: access, route: route))
    var reads = 0
    source.query = { request in
        reads += 1
        let query = try #require(request.query)
        func turn(_ chat: BNChat, cost: Double?) -> BNUsageRow {
            .with {
                $0.chatID = chat.chatID
                $0.turnID = "turn"
                $0.keys = [chat.workspaceID, chat.chatID + "/turn", "completed", cost == nil ? "missing" : "reported", "reported"]
                $0.costReportedUsd = cost ?? 0
                $0.tsMs = query.toMs - 1
                $0.turns = 1
                $0.durationMs = 10
            }
        }
        var usage = BNUsageReport()
        usage.rows = [turn(lead, cost: 1), turn(build, cost: 2), turn(review, cost: 4),
                      turn(compile, cost: 3), turn(inspect, cost: nil)]
        return try #require(AgentBranchReport(usage, request: request, hostID: phoneTestHostID))
    }
    let panel = PhoneAgentBranchUsage(source: source, family: family)
        .environment(\.scenePhase, .active).environment(\.timeZone, .gmt)
        .frame(width: PhoneTheme.Drawer.width)
    let (window, root) = PhoneSnapshot.laidOutView(of: panel, dynamicTypeSize: .large)
    defer { window.close() }
    @MainActor func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == "inspect.usage" + id }
    }
    await phoneEventually("ready to read") { node("")?.object.isAccessibilityEnabled?() == true }
    #expect(reads == 0)
    try #require(node("")?.press() == true)
    let subtotal = ".member." + build.chatID + ".branch"
    await phoneEventually("nested totals") { node(subtotal) != nil }
    let own = node(".member." + build.chatID)?.object.accessibilityLabel?() ?? ""
    let paid = node(subtotal)?.object.accessibilityLabel?() ?? ""
    let unpriced = node(".member." + review.chatID + ".branch")?.object.accessibilityLabel?() ?? ""
    let whole = node(".branch")?.object.accessibilityLabel?() ?? ""
    #expect(own.contains("1 reported turn") && own.contains(WorkspaceSpend.reportedDollars(2)))
    #expect(paid.contains("Build and all sub-agents") && paid.contains("2 reported turns") && paid.contains("20 ms"))
    #expect(paid.contains(WorkspaceSpend.reportedDollars(5)))
    #expect(unpriced.contains("2 reported turns") && unpriced.contains("Cost not reported"))
    #expect(whole.contains("5 reported turns") && whole.contains("50 ms") && whole.contains("Cost not reported"))
    #expect(node(".member." + compile.chatID) != nil && node(".member." + compile.chatID + ".branch") == nil)
    #expect(node(".member." + outside.chatID) == nil && node(".member." + top.chatID) == nil)

    var replacement = compile
    replacement.createdMs += 1
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = replacement })
    await phoneEventually("stale branch removed") { node(subtotal) == nil && node(".branch") == nil }
    #expect(reads == 1)
}
#endif
