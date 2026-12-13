import Foundation
import BastionKit

// Card A968. The day's tokens of the fixture window (`BastionApp --fixture --dashboard usage`), as a host would
// answer `usage_query` by workspace and by chat for the fixture's own chats: the sample of the pictures, never shown
// in the app. The accounts and the limits are A928's `UsageFixture`, as the Settings Usage page shows them.

enum DashboardUsageSample {
    /// The tokens of the day of each chat of the fixture, by its ID: the input, the cache read and the output.
    static let chats: [String: (input: UInt64, cache: UInt64, output: UInt64)] = [
        "chat-tie-rule": (64_000, 1_620_000, 41_000),
        "chat-review": (22_000, 540_000, 18_000),
        "chat-badge": (3_100, 72_000, 2_400),
        "chat-ws-ide-rebuild": (88_000, 2_050_000, 63_000),
        "chat-ws-strava": (31_000, 870_000, 24_000),
        "chat-ws-voice-calls": (12_000, 360_000, 9_800),
        "chat-ws-scaleway": (6_400, 128_000, 3_900),
    ]

    /// The rows of the day for the chats that `state` holds, the names of their workspaces and chats, and their host.
    static func day(state: DashboardState, period: DashboardUsagePeriod = .today) -> (workspaces: [UsageRowValue], chats: [UsageRowValue], names: [String: String], hostID: String) {
        var chats: [UsageRowValue] = []
        var workspaces: [String: UsageRowValue] = [:]
        var names: [String: String] = [:]
        var hostID = ""
        for agent in state.all {
            guard let tokens = Self.chats[agent.id] else { continue }
            var row = UsageRowValue(keys: [agent.id])
            let days = period == .today ? 1 : UsageRange.week.milliseconds / UsageRange.day.milliseconds
            row.inputNew = tokens.input * days
            row.cacheRead = tokens.cache * days
            row.output = tokens.output * days
            row.turns = days
            row.durationMs = days * 60_000
            chats.append(row)
            var workspace = workspaces[agent.workspaceID] ?? UsageRowValue(keys: [agent.workspaceID])
            workspace.inputNew = (workspace.inputNew ?? 0) + tokens.input * days
            workspace.cacheRead = (workspace.cacheRead ?? 0) + tokens.cache * days
            workspace.output = (workspace.output ?? 0) + tokens.output * days
            workspace.turns += row.turns
            workspace.durationMs += row.durationMs
            workspaces[agent.workspaceID] = workspace
            names[agent.id] = agent.taskIsCode ? agent.name : agent.task
            if state.leads.contains(where: { $0.id == agent.id }) { names[agent.workspaceID] = agent.name }
            hostID = agent.hostID
        }
        return (workspaces.values.sorted { $0.keys[0] < $1.keys[0] }, chats, names, hostID)
    }
}
