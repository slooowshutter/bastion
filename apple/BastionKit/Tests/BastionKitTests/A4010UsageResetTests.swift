import Foundation
import Testing
@testable import BastionKit

@Test func a4010_restartAndResetUseDifferentHostDeadlinesAndDoNotSurviveAStaleSnapshot() throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let local = now.addingTimeInterval(-3600)
    let stamp: UInt64 = 1_800_000_000_000
    let owner = organization91()
    let project = BastionID.make(), workspace = BastionID.make()
    var work = WorkState()
    work.organizations = [owner]
    work.projects = [.with { $0.organizationID = owner.organizationID; $0.projectID = project }]
    work.workspaces = [.with {
        $0.workspaceID = workspace; $0.projectID = project; $0.state = .ready; $0.name = "Desk"
    }]
    work.chats = ["claude", "codex"].enumerated().map { index, agent in
        .with {
            $0.chatID = BastionID.make(); $0.workspaceID = workspace; $0.state = .limitWait
            $0.account = "Account \(index)"; $0.title = agent; $0.agent = agent
            $0.lastSeq = 2; $0.activeMs = stamp - 1; $0.resetsAtMs = stamp + 120_000
            $0.continuesAtMs = stamp + 60_000
        }
    }
    let rows = try #require(UsageWait.list(in: work))
    #expect(UsageWait.accountUpdates(rows, now: now, local: local) ==
            [local, local.addingTimeInterval(60), local.addingTimeInterval(120)])
    #expect(UsageWait.accountUpdates(rows, now: now.addingTimeInterval(60), local: local) ==
            [local, local.addingTimeInterval(60)])
    #expect(UsageWait.accountUpdates(rows, now: now.addingTimeInterval(120), local: local).isEmpty)
    #expect(UsageWait.accountUpdates(rows, now: .distantPast, local: local).isEmpty)

    let locale = Locale(identifier: "fr_FR")
    func line(_ seconds: Double) -> String? {
        UsageWait.accountSummary(rows, in: work, latest: [], now: now.addingTimeInterval(seconds),
                                 timeZone: .gmt, locale: locale)
    }
    let text = try #require(line(0))
    let format = Date.FormatStyle(date: .abbreviated, time: .standard, locale: locale, timeZone: .gmt)
    let duration = Duration.seconds(120).formatted(.units(allowed: [.minutes], width: .abbreviated).locale(locale))
    #expect(text.contains(now.addingTimeInterval(120).formatted(format)))
    #expect(text.contains("Account 0") && text.contains("Account 1"))
    #expect(text.contains("1 automatic restart scheduled") && text.contains(duration))
    let pending = try #require(line(61))
    #expect(pending.contains("Restart schedule unavailable") && pending.contains("<1 min"))
    #expect(line(120) == nil)
    work.chats[0].chatID = BastionID.make()
    #expect(line(0) == nil)
}
