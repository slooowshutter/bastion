import Foundation
import Testing
@testable import BastionKit

private func a4211Waits() -> WorkState {
    var work = WorkState()
    let owner = organization91()
    let project = BastionID.make(), workspace = BastionID.make()
    work.organizations = [owner]
    work.projects = [.with { $0.organizationID = owner.organizationID; $0.projectID = project }]
    work.workspaces = [.with {
        $0.workspaceID = workspace; $0.projectID = project; $0.state = .ready; $0.name = "Desk"
    }]
    work.chats = ["", "on", "off"].enumerated().map { index, choice in
        .with {
            $0.chatID = BastionID.make()
            $0.workspaceID = workspace
            $0.title = "Chat \(index)"
            $0.agent = "claude"
            $0.account = owner.accounts[0].name
            $0.state = .limitWait
            $0.lastSeq = 2
            $0.activeMs = UInt64(index + 1)
            $0.continueAtReset = choice
            $0.continuesAtMs = 120_000
        }
    }
    return work
}

@Test func a4211_aRetainedTimerDoesNotOverrideTheEffectivePreference() throws {
    var work = a4211Waits()
    let now = Date(timeIntervalSince1970: 0)
    let locale = Locale(identifier: "en_US")
    for setting in ["", "off", "on"] {
        work.organizations[0].continueAtReset = setting
        let rows = try #require(UsageWait.list(in: work))
        try #require(rows.count == work.chats.count)
        let details = rows.map { $0.detail(now: now, timeZone: .gmt, locale: locale) }
        let notices = rows.map { $0.restartNotice(now: now, timeZone: .gmt, locale: locale) }
        let inherited = setting != "off"
        #expect(rows.map(\.request.expected) == work.chats)
        #expect(UsageWait.summary(rows).contains(inherited ? "2 automatic restarts are scheduled" : "1 automatic restart is scheduled"))
        #expect(details[0].hasSuffix(inherited ? "Restart scheduled for 12:02 AM" : "Waits for you"))
        #expect(details[1].hasSuffix("Restart scheduled for 12:02 AM"))
        #expect(details[2].hasSuffix("Waits for you"))
        #expect(notices[0] == nil && notices[1]?.contains("12:02 AM") == true && notices[2] == nil)
    }
}

@Test func a4211_missingOrInvalidTimesNeverCountAsScheduled() throws {
    var work = a4211Waits()
    let now = Date(timeIntervalSince1970: 0)
    for time: UInt64 in [0, .max] {
        for index in work.chats.indices { work.chats[index].continuesAtMs = time }
        let rows = try #require(UsageWait.list(in: work))
        try #require(rows.count == work.chats.count)
        let details = rows.map { $0.detail(now: now, timeZone: .gmt, locale: .current) }
        #expect(UsageWait.summary(rows).hasSuffix("No automatic restart is scheduled."))
        #expect(UsageWait.restartExplanation(rows) == nil)
        #expect(details[0].hasSuffix("Waits for you"))
        #expect(details[1].hasSuffix("No restart is scheduled"))
        #expect(details[2].hasSuffix("Waits for you"))
        let notice = rows[1].restartNotice(now: now, timeZone: .gmt, locale: .current)
        #expect(time == 0 ? notice?.contains("No restart is scheduled") == true : notice == nil)
    }
}
