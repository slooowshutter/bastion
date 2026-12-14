import Foundation
import Testing
@testable import BastionKit

private struct A3988Wait {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let stamp: UInt64 = 1_800_000_000_000
    let reset: UInt64 = 1_800_003_600_000
    let locale = Locale(identifier: "en_US")

    var work: WorkState {
        var work = WorkState()
        let owner = organization91()
        let project = BastionID.make(), workspace = BastionID.make()
        work.organizations = [owner]
        work.projects = [.with { $0.organizationID = owner.organizationID; $0.projectID = project }]
        work.workspaces = [.with {
            $0.workspaceID = workspace; $0.projectID = project; $0.state = .ready; $0.name = "Desk"
        }]
        work.chats = ["First", "Second", "Third"].enumerated().map { index, name in
            .with {
                $0.chatID = BastionID.make(); $0.workspaceID = workspace; $0.state = .limitWait
                $0.title = name; $0.agent = index == 2 ? "codex" : "claude"
                $0.account = index == 2 ? "Account 1" : "Account 0"
                $0.lastSeq = 2; $0.activeMs = stamp - 1; $0.resetsAtMs = reset
                if index == 0 { $0.continuesAtMs = stamp + 60_000 }
                if index == 1 { $0.continueAtReset = "off" }
            }
        }
        return work
    }

    var point: LimitPoint {
        LimitPoint(tsMs: stamp - 2, account: "Account 0", window: "session", usedPercent: 100,
                   resetsAtMs: reset, kind: "claude")
    }

    func line(_ work: WorkState, windows: [LimitPoint] = [], now: Date? = nil, rows: [UsageWait]? = nil) -> String? {
        UsageWait.accountSummary(rows ?? UsageWait.list(in: work) ?? [], in: work, latest: windows,
                                 now: now ?? self.now, timeZone: .gmt, locale: locale)
    }
}

@Test func a3988_groupsOnlyVerifiedChatsAndSeparatesTheAccountResetFromScheduledRestarts() throws {
    let fixture = A3988Wait()
    var work = fixture.work
    var reserve = fixture.point
    reserve.kind = "codex"
    reserve.account = "Account 1"
    reserve.window = "weekly_all"
    let text = try #require(fixture.line(work, windows: [reserve, fixture.point]))
    let lines = text.components(separatedBy: "\n")
    #expect(lines.count == 2)
    let first = try #require(lines.first)
    let last = try #require(lines.last)
    #expect(first.contains("Claude Code · Account 0 · 2 chats · Session resets"))
    #expect(first.contains("1 automatic restart scheduled"))
    #expect(last.contains("Codex · Account 1 · 1 chat · Week, all models resets"))
    #expect(last.contains("No automatic restart scheduled"))
    #expect(!first.contains("First") && !first.contains("Desk"))
    let reset = Date(timeIntervalSince1970: Double(fixture.reset) / 1000)
    let format = Date.FormatStyle(date: .abbreviated, time: .standard, locale: fixture.locale, timeZone: .gmt)
    #expect(first.contains(reset.formatted(format)) && last.contains(reset.formatted(format)))
    #expect(!first.contains(fixture.now.addingTimeInterval(60).formatted(format)))
    let rows = try #require(UsageWait.list(in: work))
    work.chats[0].account = "Account 2"
    #expect(fixture.line(work, windows: [fixture.point], rows: rows) == nil)
    let switched = try #require(fixture.line(work, windows: [fixture.point]))
    #expect(switched.contains("Account 2 · 1 chat · Reset"))
    #expect(switched.contains("Account 0 · 1 chat · Session resets"))
    #expect(fixture.line(work, now: reset) == nil)
}

@Test func a3988_unknownConflictingAndStaleLimitsLeaveTheVerifiedResetUnnamed() throws {
    let fixture = A3988Wait()
    let work = fixture.work
    let point = fixture.point
    let base = try #require(fixture.line(work))
    #expect(base.contains("2 chats · Reset"))
    for change: (inout LimitPoint) -> Void in [
        { $0.usedPercent = nil }, { $0.usedPercent = .nan }, { $0.usedPercent = 99 },
        { $0.kind = "" }, { $0.account = "account 0" }, { $0.kind = "codex" },
        { $0.tsMs = 0 }, { $0.tsMs = fixture.stamp + 1 }, { $0.resetsAtMs += 1 },
        { $0.window = "text from an unknown provider" }
    ] {
        var value = point
        change(&value)
        #expect(fixture.line(work, windows: [value]) == base)
    }
    var tied = point
    tied.window = "weekly_fable"
    #expect(fixture.line(work, windows: [point, tied]) == base)
    #expect(fixture.line(work, windows: [point, point]) == base)
    tied.usedPercent = nil
    #expect(fixture.line(work, windows: [point, tied]) == base)
    tied.usedPercent = 18
    #expect(fixture.line(work, windows: [point, tied]) == fixture.line(work, windows: [point]))
}

@Test func a3988_missingMovedAndAmbiguousRowsNeverNameAnAccountOrImplyAnAutomaticRestart() throws {
    let fixture = A3988Wait()
    var work = fixture.work
    work.chats[0].continuesAtMs = fixture.stamp
    work.chats[1].resetsAtMs = 0
    work.chats[2].resetsAtMs = .max
    let partial = try #require(fixture.line(work))
    #expect(partial.contains("1 chat · Reset") && partial.contains("Restart schedule unavailable"))
    #expect(partial.contains("Some wait details are unavailable.") && !partial.contains("Account 1"))
    work.chats[0].continueAtReset = "off"
    work.chats[0].continuesAtMs = fixture.reset
    #expect(fixture.line(work) == partial)
    for change: (inout WorkState) -> Void in [
        { $0.chats.append($0.chats[0]) }, { $0.organizations.append($0.organizations[0]) },
        { $0.workspaces[0].moveID = BastionID.make() }, { $0.chats[0].pendingApprovals = 1 },
        { $0.chats[0].account = "Not assigned" }, { $0.chats[0].account = " Account 0" },
        { $0.organizations[0].accounts[2].name = "account 0" }, { $0.organizations[0].accounts[0].accountID = "" },
        { $0.projects[0].chief = true }, { $0.workspaces[0].state = .archived }
    ] {
        var changed = work
        change(&changed)
        #expect(fixture.line(changed, windows: [fixture.point]) == nil)
    }
}
