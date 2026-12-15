import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a4178Mac(_ id: String, _ stages: [BNWorkspaceStage]) -> PhoneHost {
    var mac = NeedsYouChiefSample.host
    mac.record.id = id
    mac.record.firstHostID = "pair-" + id
    mac.record.name = id
    mac.work = WorkState()
    mac.work.organizations = [.with { $0.organizationID = "studio"; $0.name = "Studio" }]
    mac.work.projects = [.with {
        $0.projectID = "repo"
        $0.organizationID = "studio"
        $0.name = "Journal"
        $0.kind = .git
        $0.originURL = "git@github.com:studio/journal.git"
    }]
    for (index, stage) in stages.enumerated() {
        let key = "task-\(index)"
        mac.work.workspaces.append(.with {
            $0.workspaceID = key
            $0.projectID = "repo"
            $0.name = key
            $0.createdMs = 101
            $0.state = .ready
        })
        mac.work.progress[key] = .with { $0.workspaceID = key; $0.stage = stage }
    }
    return mac
}

@MainActor private func a4178Home(_ hosts: [PhoneHost]) -> PhoneHomeValues {
    let now = Date()
    let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: now)
    let machines = PhoneRoot.workspacesValues(hosts: hosts, facts: [:], notificationsOff: false, now: now).machines
    return PhoneHomeValues.of(rows: rows, needsYou: NeedsYouValues(host: .home), machines: machines,
                              projects: PhoneRoot.dashboardProjects(hosts), hosts: hosts)
}

@MainActor private func a4178Dashboard(_ home: PhoneHomeValues) -> PhoneProjectDashboard {
    let filter = PhoneAgentsFilter(query: "Journal")
    let matches = filter.groups(rows: home.rows, projects: home.projects, page: .projects, organizations: home.organizations)
    return PhoneProjectDashboard(home: home, matches: matches, owner: filter.organization)
}

@MainActor @Test func a4178_sameProjectOnTwoMacsKeepsEachVerifiedTotalAndItsOwnRows() throws {
    let home = a4178Home([a4178Mac("Office", [.inReview, .building, .building]), a4178Mac("Home", [.inReview, .merged])])
    let data = a4178Dashboard(home)
    #expect(!data.partial)
    let full = try #require(data.groups(for: .view(.list)).first { $0.project.recordID == "Office" })
    #expect(full.workspaceCount(partial: data.partial) == "3 workspaces")
    let stage = data.groups(for: .stage(.inReview))
    let office = try #require(stage.first { $0.project.recordID == "Office" })
    let other = try #require(stage.first { $0.project.recordID == "Home" })
    #expect(office.workspaceCount(partial: data.partial) == "1 of 3 workspaces")
    #expect(other.workspaceCount(partial: data.partial) == "1 of 2 workspaces")
    #expect(office.rows.map(\.id) == ["Office/task-0"])
    #expect(other.rows.map(\.id) == ["Home/task-0"])
    #expect(data.groups(for: nil).flatMap(\.rows) == data.rows)
}

@MainActor @Test func a4178_partialDuplicateAndOfflineRowsNeverSupplyTheDenominator() throws {
    var mac = a4178Mac("Office", [.inReview, .building, .merged])
    let duplicate = mac.work.workspaces[2]
    mac.work.workspaces.append(duplicate)
    let data = a4178Dashboard(a4178Home([mac]))
    #expect(data.partial)
    let full = try #require(data.groups(for: nil).first)
    let stage = try #require(data.groups(for: .stage(.inReview)).first)
    #expect(full.workspaceCount(partial: data.partial) == "2 available workspaces")
    #expect(stage.workspaceCount(partial: data.partial) == "1 of 2 available workspaces")
    mac.state = .disconnected
    let current = a4178Mac("Home", [.inReview])
    let mixed = a4178Dashboard(a4178Home([mac, current]))
    #expect(mixed.partial)
    let matches = mixed.groups(for: .stage(.inReview))
    #expect(matches.flatMap(\.rows).map(\.id) == ["Home/task-0"])
    #expect(matches.first?.workspaceCount(partial: mixed.partial) == "1 available workspace")
    let stale = a4178Dashboard(a4178Home([mac]))
    #expect(stale.partial && stale.groups(for: .stage(.inReview)).isEmpty)
}

@MainActor @Test func a4178_completeAndEmptyProjectsUsePlainCountsAfterTheSnapshotChanges() throws {
    let current = a4178Dashboard(a4178Home([a4178Mac("Office", [.inReview])]))
    let one = try #require(current.groups(for: .stage(.inReview)).first)
    #expect(one.workspaceCount(partial: current.partial) == "1 workspace")
    let empty = a4178Dashboard(a4178Home([a4178Mac("Office", [])]))
    #expect(empty.groups(for: .stage(.inReview)).isEmpty)
    #expect(empty.groups(for: nil).first?.workspaceCount(partial: empty.partial) == "0 workspaces")
}

#if os(macOS)
import AppKit

@MainActor @Test func a4178_narrowHeaderSpeaksBothCountsAndOnlyTheVisibleWorkspaceOpens() throws {
    let home = a4178Home([a4178Mac("Office", [.inReview, .building, .merged])])
    let data = a4178Dashboard(home)
    let group = try #require(data.groups(for: .stage(.inReview)).first)
    let detail = try #require(home.organizations[group.project])
    var opened: [String] = []
    let screen = VStack(alignment: .leading) {
        group.repositoryHeader(detail, partial: data.partial)
        PhoneProjectRows(layout: .list, rows: group.rows, details: PhoneAgentDetails(), displayedMonth: nil, now: Date(),
                         open: { opened.append($0.id) }, inspect: { _ in Issue.record("Unexpected agent selection") })
    }.frame(width: PhoneTheme.Drawer.width)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(root)
    let header = try #require(nodes.first { $0.id == "projects.repository" })
    let object = try #require(header.object as? NSObject)
    let selector = NSSelectorFromString("accessibilityValue")
    let value = object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() as? String : nil
    let spoken = header.object.accessibilityLabel?() ?? nil
    let expected = "studio/journal · 1 of 3 workspaces"
    #expect(spoken == expected || value == expected)
    let actions = nodes.filter { $0.id?.hasPrefix("project.workspace.") == true }
    #expect(actions.compactMap(\.id) == ["project.workspace.Office/task-0"])
    #expect(actions.first?.press() == true)
    #expect(opened == ["Office/task-0"])
}
#endif
