import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3755Mac(_ id: String) -> PhoneHost {
    var mac = NeedsYouChiefSample.host
    mac.record.id = id
    mac.record.firstHostID = "pair-" + id
    mac.work = WorkState()
    mac.work.organizations = [.with { $0.organizationID = "org"; $0.name = "Studio" }]
    mac.work.projects = [.with {
        $0.projectID = "repo"
        $0.organizationID = "org"
        $0.name = "Website"
        $0.kind = .git
    }]
    for name in ["Documentation", "Gallery", "Archived"] {
        let space = BNWorkspace.with {
            $0.workspaceID = name.lowercased()
            $0.projectID = "repo"
            $0.name = name
            $0.branch = id + "-" + name.lowercased()
            $0.state = name == "Archived" ? .archived : .ready
            $0.createdMs = 1_800_000_000_000
        }
        mac.work.workspaces.append(space)
        mac.work.progress[space.workspaceID] = .with {
            $0.workspaceID = space.workspaceID
            $0.stage = name == "Gallery" ? .UNRECOGNIZED(99) : .inReview
        }
    }
    return mac
}

@MainActor private func a3755Home(_ macs: [PhoneHost]) -> PhoneHomeValues {
    let rows = PhoneRoot.drawerRows(hosts: macs, facts: [:], now: Date())
    let machines = macs.map {
        PhoneMachineRow(recordID: $0.id, machine: PhoneRoot.machine(of: $0.record),
                        address: PairingAddress.text(of: $0.record.endpoint), link: PhoneMachineRow.link(of: $0))
    }
    var home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: machines)
    home.projects = PhoneRoot.dashboardProjects(macs)
    home.organizations = PhoneHomeOrganizations(macs, rows: rows)
    return home
}

@MainActor private func a3755Dashboard(_ home: PhoneHomeValues, filter: PhoneAgentsFilter = PhoneAgentsFilter()) -> PhoneProjectDashboard {
    let matches = filter.groups(rows: home.rows, projects: home.projects, page: .projects, organizations: home.organizations)
    return PhoneProjectDashboard(home: home, matches: matches, owner: filter.organization)
}

@MainActor @Test func a3755_onlyUniqueCurrentRowsInTheSelectionContributeToTheListBehindEachNumber() throws {
    let mac = a3755Mac("home")
    var other = a3755Mac("office")
    let home = a3755Home([mac, other])
    let all = a3755Dashboard(home)
    #expect(all.rows.count == 4 && !all.partial)
    #expect(all.stages == [.inReview] && all.count(.inReview) == 2)
    #expect(all.count(.UNRECOGNIZED(99)) == nil && all.count(.building) == nil)
    #expect(all.groups(for: .stage(.inReview)).flatMap(\.rows).count == 2)
    #expect(all.groups(for: .view(.list)).flatMap(\.rows) == all.rows)
    let id = try #require(home.organizations.choices.first?.id)
    let selected = a3755Dashboard(home, filter: PhoneAgentsFilter(organization: id, query: "home-doc"))
    #expect(selected.rows.count == 2 && selected.count(.inReview) == 1)
    #expect(selected.groups(for: .stage(.inReview)).flatMap(\.rows).map(\.id) == ["home/documentation"])
    var replaced = mac
    replaced.work.progress["documentation"]?.stage = .merged
    #expect(a3755Dashboard(a3755Home([replaced])).groups(for: .stage(.inReview)).isEmpty)
    var duplicate = mac
    duplicate.work.workspaces.append(mac.work.workspaces[0])
    let uncertain = a3755Dashboard(a3755Home([duplicate]))
    #expect(uncertain.partial && uncertain.rows.map(\.id) == ["home/gallery"] && uncertain.stages.isEmpty)
    let collision = a3755Dashboard(a3755Home([mac, mac]))
    #expect(collision.partial && collision.rows.isEmpty)
    other.catchingUp = true
    let stale = a3755Dashboard(a3755Home([other]))
    #expect(stale.partial && stale.rows.isEmpty)
    let mixed = a3755Dashboard(a3755Home([mac, other]))
    #expect(mixed.partial && mixed.rows.count == 2 && mixed.count(.inReview) == 1)
    var empty = mac
    empty.work.workspaces = []
    let none = a3755Dashboard(a3755Home([empty]))
    #expect(!none.partial && none.rows.isEmpty && none.groups(for: nil).count == 1)
}

@MainActor @Test func a3755_changedStageClosesThePreviousDestinationWithoutSendingACommand() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let home = a3755Home(setup.model.hosts)
    let row = try #require(a3755Dashboard(home).rows.first)
    let controls = PhoneAgentControls(setup.model)
    #expect(controls.currentDashboardRow(row, in: home))
    let before = await setup.host.commands.count
    let progress = BNWorkspaceProgress.with { $0.workspaceID = row.workspace.id; $0.stage = .readyForPr }
    try await setup.host.pushHostEvent(.with { $0.workspaceProgressUpserted = progress })
    await phoneEventually("workspace now ready") { setup.model.hosts.first?.work.progress[row.workspace.id]?.stage == .readyForPr }
    #expect(!controls.currentDashboardRow(row, in: home))
    let current = a3755Home(setup.model.hosts)
    let fresh = try #require(a3755Dashboard(current).groups(for: .stage(.readyForPr)).first?.rows.first)
    #expect(controls.currentDashboardRow(fresh, in: current))
    #expect(await setup.host.commands.count == before)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3755_largeTextDashboardTilesOpenTheirExactViewsAndCanReturn() async throws {
    let data = a3755Dashboard(a3755Home([a3755Mac("home")]))
    struct Sheet: View {
        let data: PhoneProjectDashboard
        @State var drill: PhoneProjectDashboard.Drill?
        var body: some View {
            VStack {
                PhoneProjectDashboardTiles(data: data, drill: $drill, now: Date())
                if let drill {
                    Text(drill.layout.rawValue).accessibilityIdentifier("view." + drill.layout.rawValue)
                }
            }
        }
    }
    let screen = Sheet(data: data)
    let picture = try PhoneSnapshot.png(drawing: screen.frame(width: 720).padding().background(PhoneTheme.Color.bg))
    Attachment.record(picture, named: "a3755-dashboard-wide.png")
    let (window, root) = PhoneSnapshot.laidOutView(of: screen.frame(width: 314), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }
    }
    func press(_ id: String) {
        #expect(node(id)?.press() == true, "Missing or inactive button \(id)")
    }
    press("projects.dashboard.count.all")
    await phoneEventually("List") { node("view.List") != nil }
    press("projects.dashboard.back")
    for layout in PhoneProjectLayout.allCases where layout != .dashboard {
        let id = "projects.dashboard." + layout.rawValue.lowercased()
        await phoneEventually("Dashboard returns") { node(id) != nil }
        press(id)
        await phoneEventually("Chosen layout") { node("view." + layout.rawValue) != nil }
        press("projects.dashboard.back")
    }
    var mac = a3755Mac("home")
    mac.catchingUp = true
    let stale = Sheet(data: a3755Dashboard(a3755Home([mac])))
    let (other, view) = PhoneSnapshot.laidOutView(of: stale, dynamicTypeSize: .large)
    defer { other.orderOut(nil) }
    let ids = a3012Nodes(view).compactMap(\.id)
    #expect(ids.contains("projects.dashboard.partial") && !ids.contains("projects.dashboard.count.all"))
}
#endif
