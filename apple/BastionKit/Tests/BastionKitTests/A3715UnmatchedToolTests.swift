import SwiftUI
import Testing
@testable import BastionKit

@MainActor @Test func a3715_onlyReportedCallsCountAndPartialMatchesAreExplained() throws {
    var report = BNChatTools()
    report.chatID = "verified"
    report.builtinKnown = true
    report.tools = ["Read", "Write", "Edit"].map { name in
        BNToolEntry.with {
            $0.name = name
            $0.key = "builtin:claude:\(name)"
            $0.origin = .builtIn
            $0.scope = .workspace
            $0.state = .on
            $0.offered = true
        }
    }
    let access = try #require(ChatToolAccess(report, chatID: "verified"))
    var state = ChatState()
    state.chat.chatID = report.chatID
    state.chat.agent = "claude"
    #expect(AgentToolMap(access: access, state: nil).unmatched == nil)
    #expect(AgentToolMap(access: access, state: state).unmatched == 0)
    state.entries = ["Read", "Write", "Edit", "Unlisted", "Private"].enumerated().map { index, name in
        let item = BNItem.with {
            $0.itemID = "call-\(index)"
            $0.kind = .toolCall
            $0.toolKind = .read
            $0.name = name
            $0.status = index == 0 ? .running : index == 1 ? .failed : .completed
            $0.redacted = index == 4
        }
        return ChatEntry(id: item.itemID, turnID: "turn", tsMs: 1, body: .item(item))
    }
    let map = AgentToolMap(access: access, state: state)
    #expect(map.total == 4 && map.running == 1 && map.unmatched == 1)
    #expect(map.rows.compactMap(\.activity) == ["Running", "Failed", "Completed"])
    let diagram = AgentToolDiagram(map: map, agentName: "Agent", detail: "", accent: .blue, rowPrefix: "tools") { _ in }
    #expect(diagram.unmatchedNote == "1 call couldn’t be matched to a listed tool.")
    report.cut = true
    let partial = try #require(ChatToolAccess(report, chatID: "verified"))
    #expect(AgentToolMap(access: partial, state: state).unmatched == 4)
}
