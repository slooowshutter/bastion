import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3864Host(_ machine: String = "Office") -> PhoneHost {
    var mac = NeedsYouChiefSample.host
    mac.record.id = BastionID.make()
    mac.record.firstHostID = BastionID.make()
    mac.record.deviceID = BastionID.make()
    mac.record.name = machine
    mac.host.epoch = 1
    mac.work = WorkState()
    let owner = BastionID.make()
    let project = BastionID.make()
    func account(_ name: String, kind: String = "claude") -> BNAgentAccount {
        .with { $0.accountID = BastionID.make(); $0.agent = kind; $0.name = name }
    }
    mac.work.organizations = [
        .with { $0.organizationID = BastionID.make(); $0.name = "Personal"; $0.accounts = [account("Default")] },
        .with {
            $0.organizationID = owner
            $0.name = "Studio"
            $0.accounts = [account("Research", kind: "codex"), account("Notes"), account("Reserve")]
        },
    ]
    mac.work.projects = [.with {
        $0.projectID = project
        $0.name = "Journal"
        $0.organizationID = owner
        $0.kind = .git
        $0.originURL = "git@github.com:studio/journal.git"
    }]
    for archived in [true, false] {
        mac.work.workspaces.append(.with {
            $0.workspaceID = BastionID.make()
            $0.name = archived ? "Past" : "Current"
            $0.projectID = project
            $0.state = archived ? .archived : .ready
            $0.createdMs = 101
        })
    }
    return mac
}

@MainActor private func a3864Home(_ hosts: [PhoneHost]) -> PhoneHomeValues {
    let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: Date())
    let machines = hosts.map {
        PhoneMachineRow(recordID: $0.id, machine: PhoneRoot.machine(of: $0.record),
                        address: PairingAddress.text(of: $0.record.endpoint), link: PhoneMachineRow.link(of: $0))
    }
    var home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: machines)
    home.projects = PhoneRoot.dashboardProjects(hosts)
    home.organizations = PhoneHomeOrganizations(hosts, rows: rows)
    return home
}

@MainActor @Test func a3864_projectUsesTheSecondOrganizationAndTheMatchingMacsOrder() throws {
    let first = a3864Host()
    var other = a3864Host("Home")
    other.work = first.work
    other.work.organizations[1].accounts.swapAt(1, 2)
    let home = a3864Home([first, other])
    let journal = try #require(home.projects.first { $0.recordID == first.id })
    let personal = try #require(home.projects.first { $0.recordID == other.id })
    #expect(home.projectAccount(journal)?.account == "Notes")
    #expect(home.projectAccount(personal)?.account == "Reserve")
    let owner = try #require(home.organizations[journal]?.owner)
    let filter = PhoneAgentsFilter(organization: owner)
    let groups = filter.groups(rows: home.rows, projects: home.projects, page: .projects, organizations: home.organizations)
    #expect(groups.map(\.project) == [journal])
    #expect(groups.first?.rows.map(\.workspace.name) == ["Current"])
    #expect(home.organizations[journal]?.label == "studio/journal")
    other.work.organizations[1].accounts.swapAt(1, 2)
    #expect(a3864Home([first, other]).projectAccount(personal)?.account == "Notes")
}

@MainActor @Test func a3864_unconfirmedAssignmentsStayHidden() throws {
    let source = a3864Host()
    let project = try #require(a3864Home([source]).projects.first)
    let edits: [(inout PhoneHost) -> Void] = [
        { $0.state = .disconnected }, { $0.catchingUp = true }, { $0.host.epoch = nil },
        { $0.record.firstHostID = nil }, { $0.record.deviceID = "" },
        { $0.work.organizations += source.work.organizations },
        { $0.work.projects += source.work.projects },
        { $0.work.projects[0].name = "Changed" },
        { $0.work.projects[0].kind = .UNRECOGNIZED(99) },
        { $0.work.organizations[1].accounts[1].accountID = "missing" },
        { $0.work.organizations[1].accounts[1].name = "[redacted]" },
        { $0.work.organizations[1].accounts[1].name = "secret" },
        { $0.work.organizations[1].accounts[1].name = "/hidden" },
        { $0.work.organizations[1].accounts[1].name = "default" },
        { $0.work.organizations[1].accounts[1].agent = "unsupported" },
        { $0.work.organizations[1].accounts.removeAll() },
    ]
    for edit in edits {
        var changed = source
        edit(&changed)
        #expect(a3864Home([changed]).projectAccount(project) == nil)
    }
    var duplicate = a3864Host("Remote")
    duplicate.record.firstHostID = source.record.firstHostID
    #expect(a3864Home([source, duplicate]).projectAccount(project) == nil)
    var stale = a3864Home([source])
    stale.syncedRecordIDs = []
    #expect(stale.projectAccount(project) == nil)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3864_narrowHeaderIdentifiesTheAccountAndMacForVoiceOver() throws {
    let home = a3864Home([a3864Host()])
    let project = try #require(home.projects.first)
    let label = try #require(home.projectAccount(project))
    let screen = VStack(alignment: .leading) { label }.frame(width: PhoneTheme.Drawer.width)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let item = try #require(a3012Nodes(root).first { $0.id == "projects.firstClaude" })
    // AppKit can expose static text's spoken label as AXValue.
    let selector = NSSelectorFromString("accessibilityValue")
    let object = try #require(item.object as? NSObject)
    let value = object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() as? String : nil
    let spoken = item.object.accessibilityLabel?() ?? nil
    let expected = "First choice for new Claude chats in Studio on Office is Notes"
    #expect(spoken == expected || value == expected)
    Attachment.record(try PhoneSnapshot.png(drawing: screen), named: "a3864-header.png")
}
#endif
