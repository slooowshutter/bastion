import SwiftUI
import Testing
@testable import BastionKit

@MainActor @Test func a4029_returnChecksTheExactAvailableLoadedRowWithoutActivatingIt() async throws {
    var report = BNChatTools()
    report.chatID = "thread"
    report.builtinKnown = true
    report.tools = ["Read", "Edit", "Grep"].map { name in
        .with {
            $0.key = "builtin:claude:\(name)"
            $0.name = name
            $0.origin = .builtIn
            $0.scope = .workspace
            $0.offered = true
            $0.state = name == "Edit" ? .off : .on
        }
    }
    let access = try #require(ChatToolAccess(report, chatID: "thread"))
    var state = ChatState()
    state.chat.chatID = report.chatID
    state.chat.agent = "claude"
    let map = AgentToolMap(access: access, state: state)
    var checks: [Int] = []
    func diagram(_ source: AgentToolMap, restore: Int?) -> AgentToolDiagram {
        AgentToolDiagram(map: source, agentName: "Agent", detail: "", accent: .blue, rowPrefix: "tools",
                         restore: restore, acceptRestore: { id in
            checks.append(id)
            return checks.count == 1
        }) { _ in Issue.record("Focus opened a tool") }
    }

    let target = diagram(map, restore: 2)
    #expect(await target.acceptsReturn(to: 2))
    #expect(await target.acceptsReturn(to: 2) == false)
    #expect(await target.acceptsReturn(to: 0) == false)
    #expect(await diagram(map, restore: nil).acceptsReturn(to: 0) == false)
    #expect(await diagram(map, restore: 1).acceptsReturn(to: 1) == false)
    #expect(await diagram(map, restore: -1).acceptsReturn(to: -1) == false)
    let unknown = AgentToolMap(access: access, state: nil)
    #expect(await diagram(unknown, restore: 0).acceptsReturn(to: 0) == false)
    let cancelled = Task { @MainActor in await target.acceptsReturn(to: 2) }
    cancelled.cancel()
    #expect(await cancelled.value == false)
    #expect(checks == [2, 2])
}
