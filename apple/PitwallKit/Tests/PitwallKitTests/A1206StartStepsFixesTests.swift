import Foundation
import Testing

@testable import PitwallKit

// Tests of card A1206, the fixes of part 12's steps panel in PitwallKit:
// the names of the servers as the Agents page shows them, and the end of a
// failed turn that says "Failed" once.

private func a1206Server(_ name: String, _ status: String, detail: String = "") -> PWStartStepChild {
    var child = PWStartStepChild()
    child.name = name
    child.status = status
    child.detail = detail
    return child
}

@Test func a1206_bastionsOwnServerAndTheConnectorsOfClaudeAIShowAsTheAgentsPageNamesThem() {
    let groups = StartSteps.serverGroups([
        a1206Server("zeta", "connected"), a1206Server("plugin:sales:gmail", "connected"), a1206Server("claude.ai Linear", "connected"),
        a1206Server("pitwall", "connected"), a1206Server("claude.ai Gmail", "connected"),
        a1206Server("claude.ai Google Drive", "failed", detail: "ETIMEDOUT"),
    ])
    let connected = groups.first { $0.id == "connected" }?.servers ?? []
    // Never "pitwall" nor "claude.ai Linear" on screen; by the name shown, whatever its case.
    #expect(connected.map(\.name) == ["Bastion", "Gmail", "gmail", "Linear", "zeta"])
    #expect(connected.map(\.detail) == ["", "claude.ai", "sales", "claude.ai", ""])
    let failed = groups.first { $0.id == "failed" }?.servers ?? []
    #expect(failed.map(\.name) == ["Google Drive"] && failed.map(\.detail) == ["claude.ai · ETIMEDOUT"])
    // Each line keeps the host's name as its identity: two "gmail" stay two rows.
    #expect(Set(connected.map(\.id)).count == 5 && connected.first?.id == "server-pitwall")

    // A name that only looks like one of them stays as it is.
    #expect(StartSteps.serverName("claude.ai ") == ("claude.ai ", ""))
    #expect(StartSteps.serverName("pitwall-docs") == ("pitwall-docs", ""))
    #expect(StartSteps.serverName("Pitwall") == ("Pitwall", ""))
}

@Test func a1206_theSampleOfTheStepsShowsBastionAndLinear() throws {
    let state = try #require(StartStepsSamples.state("cause"))
    let rows = ChatRows.make(state, timeZone: TimeZone(identifier: "UTC") ?? .gmt, locale: Locale(identifier: "en_US_POSIX"))
    let start = try #require(
        rows.lazy.compactMap { row -> StartRow? in
            if case .working(let working) = row { return working.start }
            return nil
        }.first)
    let mcp = try #require(start.steps.first { $0.id == "mcp" })
    let connected = try #require(mcp.groups.first { $0.id == "connected" })
    #expect(connected.servers.map(\.name) == ["Bastion", "Linear"] && connected.servers.map(\.detail) == ["", "claude.ai"])
    let names = mcp.groups.flatMap(\.servers).map(\.name)
    #expect(!names.contains { $0.hasPrefix("claude.ai") || $0 == "pitwall" || $0.hasPrefix("plugin:") })
}

@Test func a1206_aFailedTurnSaysFailedOnce() throws {
    // The login that expired (CONTRACTS-12.md 7): the agent's own words start with "Failed".
    let state = try #require(StartStepsSamples.state("auth-error"))
    let rows = ChatRows.make(state, timeZone: TimeZone(identifier: "UTC") ?? .gmt, locale: Locale(identifier: "en_US_POSIX"))
    let end = try #require(
        rows.lazy.compactMap { row -> TurnEndRow? in
            if case .turnEnd(let end) = row { return end }
            return nil
        }.last)
    #expect(end.isError && end.status == "Failed to authenticate: OAuth session expired and could not be refreshed")

    func status(_ message: String) throws -> String? {
        var changed = state
        let index = try #require(changed.entries.lastIndex { if case .turn(let turn) = $0.body { turn.completed != nil } else { false } })
        guard case .turn(var turn) = changed.entries[index].body else { return nil }
        turn.completed?.errorMessage = message
        changed.entries[index].body = .turn(turn)
        let rows = ChatRows.make(changed, timeZone: TimeZone(identifier: "UTC") ?? .gmt, locale: Locale(identifier: "en_US_POSIX"))
        return rows.lazy.compactMap { row -> String? in
            if case .turnEnd(let end) = row { return end.status }
            return nil
        }.last
    }
    #expect(try status("failed to spawn claude: ENOENT") == "Failed to spawn claude: ENOENT")
    #expect(try status("Failed") == "Failed")
    #expect(try status("Failed: no answer") == "Failed: no answer")
    // Every other message keeps its "Failed: ".
    #expect(try status("The agent stopped: signal 9") == "Failed: The agent stopped: signal 9")
    #expect(try status("Failedness") == "Failed: Failedness")
    #expect(try status("") == "Failed")
}
