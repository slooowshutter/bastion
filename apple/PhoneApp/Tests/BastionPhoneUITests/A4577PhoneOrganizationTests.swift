import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a4577Hosts() -> [PhoneHost] {
    let snapshot = phoneSnapshot()
    var east = NeedsYouChiefSample.host
    east.record.id = "east"
    east.record.firstHostID = "paired-east"
    east.record.name = "East"
    east.work = WorkState()
    east.work.organizations = [.with { $0.organizationID = "studio"; $0.name = "Studio" }]
    east.work.projects = [.with {
        $0.projectID = snapshot.projects[0].projectID
        $0.organizationID = "studio"
        $0.name = "App"
        $0.kind = .git
    }]
    east.work.workspaces = snapshot.workspaces
    var west = east
    west.record.id = "west"
    west.record.firstHostID = "paired-west"
    west.record.name = "West"
    west.row = .unreachable
    west.state = .disconnected
    let repeated = BNProject.with { $0.projectID = "dup"; $0.organizationID = "studio"; $0.kind = .git }
    east.work.projects += [
        .with { $0.projectID = "folder"; $0.organizationID = "studio"; $0.kind = .folder },
        .with { $0.projectID = "other"; $0.organizationID = "studio"; $0.kind = .UNRECOGNIZED(99) },
        .with { $0.projectID = "chief"; $0.organizationID = "studio"; $0.kind = .git; $0.chief = true },
        repeated, repeated,
    ]
    return [east, west]
}

@MainActor @Test func a4577_onlyCountKnownKindsAndUniqueWorkspacesInTheirOwnOrganization() throws {
    var hosts = a4577Hosts()
    let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: Date())
    let scope = PhoneHomeOrganizations(hosts, rows: rows + rows)
    #expect(scope.choices.map(\.summary) == ["1 repository · 1 folder · 1 workspace", "1 repository · 1 workspace"])
    let projects = PhoneRoot.dashboardProjects(hosts)
    let unknown = try #require(projects.first { $0.projectID == "other" })
    #expect(scope[unknown]?.label == "Project")
    #expect(scope[unknown]?.owner == scope.choices.first?.id)
    var collision = hosts[0].work.workspaces[0]
    collision.projectID = "folder"
    hosts[0].work.workspaces.append(collision)
    let edited = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: Date())
    #expect(PhoneHomeOrganizations(hosts, rows: edited).choices.map(\.workspaces) == [0, 1])
    hosts[0].work.organizations.append(hosts[0].work.organizations[0])
    #expect(PhoneHomeOrganizations(hosts, rows: edited).choices.map(\.machine) == ["West"])
}

#if os(macOS)
import AppKit

private struct A4577Picker: View {
    let choices: [PhoneHomeOrganizations.Choice]
    @State private var selection: PhoneHomeOrganizations.ID?

    var body: some View {
        PhoneHomeOrganizationPicker(choices: choices, selection: $selection)
    }
}

@MainActor @Test func a4577_showEachSummaryBeforeSelectionAndKeepOfflineHistoryMarked() async throws {
    let hosts = a4577Hosts()
    let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: Date())
    let picker = A4577Picker(choices: PhoneHomeOrganizations(hosts, rows: rows).choices)
    let (window, root) = PhoneSnapshot.laidOutView(
        of: picker.frame(width: PhoneTheme.Drawer.width, height: 480), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }

    @MainActor func item(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == "projects." + id }
    }

    @MainActor func words(_ node: A3012Node) -> String {
        let value: (() -> Any?)? = node.object.accessibilityValue
        return (node.object.accessibilityLabel?() ?? "") + " " + (value?() as? String ?? "")
    }

    let east = try #require(item("organization.0"))
    let west = try #require(item("organization.1"))
    #expect(words(east).contains("1 repository · 1 folder · 1 workspace"))
    #expect(words(west).contains("Last known · 1 repository · 1 workspace"))
    #expect(item("organization.summary") == nil)
    #expect(west.press())
    await phoneEventually("selected offline organization") {
        guard let summary = item("organization.summary") else { return false }
        let text = words(summary)
        return text.contains("West") && text.contains("Last known projects") && text.contains("1 repository · 1 workspace")
    }
    let all = try #require(item("all"))
    #expect(all.press())
    await phoneEventually("back to All") { item("organization.summary") == nil }
}
#endif
