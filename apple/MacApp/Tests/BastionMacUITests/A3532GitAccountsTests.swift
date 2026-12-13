import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private func snapshot(_ organization: String) -> WorkState {
    var work = WorkState()
    work.gitLogins = [
        .with {
            $0.gitLoginID = "main"
            $0.name = "Primary"
            $0.account = "octo"
            $0.state = .loggedIn
            $0.terminalID = "terminal-hidden"
        },
        .with {
            $0.gitLoginID = "side"
            $0.name = "Other"
            $0.account = "octo"
            $0.state = .loggedIn
        },
    ]
    work.organizations = [
        .with { $0.organizationID = "org1"; $0.name = organization; $0.gitLoginID = "main" },
        .with { $0.organizationID = "org2"; $0.name = "Work"; $0.gitLoginID = "main" },
    ]
    return work
}

@Test func a3532_sameAccountAndLoginIDsOnTwoHostsKeepAssignmentsSeparate() throws {
    let first = DashboardGitAccounts(snapshot("Personal"))
    let second = DashboardGitAccounts(snapshot("Partner"))
    #expect(first.rows.map(\.name) == ["Primary", "Other"])
    let row = try #require(first.rows.first)
    #expect(row.status == "Signed in as @octo")
    #expect(row.assignment.contains("Personal"))
    #expect(row.assignment.contains("Work"))
    #expect(!row.assignment.contains("Partner"))
    #expect(first.rows.last?.assignment == "No organization uses this login.")
    #expect(second.rows.first?.assignment.contains("Partner") == true)
    #expect(!String(describing: first).contains("terminal-hidden"))
}

@Test func a3532_noFallbackToAnAmbiguousOrUnassignedLogin() {
    var work = snapshot("Personal")
    work.gitLogins.append(work.gitLogins[0])
    work.organizations.append(.with { $0.name = "No assignment" })
    work.organizations.append(.with { $0.gitLoginID = "gone"; $0.name = "Old" })
    let view = DashboardGitAccounts(work)
    #expect(view.rows.map(\.id) == ["side"])
    #expect(view.unresolved == ["Personal", "Work", "Old"])
    #expect(view.unassigned == ["No assignment"])
    #expect(view.rows.first?.assignment == "No organization uses this login.")
}

@Test func a3532_neverReportAnOldUsernameAsTheCurrentAccount() {
    var work = snapshot("A\nB")
    work.gitLogins[0].state = .loggedOut
    work.gitLogins[1].state = .unspecified
    let view = DashboardGitAccounts(work)
    #expect(view.rows.map(\.status) == ["Signed out", "Not checked yet"])
    #expect(view.rows.first?.assignment.contains("A\\nB") == true)
}

@MainActor @Test func a3532_accountRowsWrapAtNarrowWidths() throws {
    let accounts = DashboardGitAccounts(snapshot("Mobile app development and quality assurance"))
    let content = DashboardToolsAccounts(accounts: accounts, look: DashboardLook(Theme.style))
    let small = try #require(ImageRenderer(content: content.frame(width: 212)).cgImage)
    let large = try #require(ImageRenderer(content: content.frame(width: 624)).cgImage)
    #expect(small.width == 212)
    #expect(small.height > large.height)
    #expect(large.height > 0)
}
