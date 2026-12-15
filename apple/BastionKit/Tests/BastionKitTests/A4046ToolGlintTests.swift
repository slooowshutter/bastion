import SwiftUI
import Testing
@testable import BastionKit

@MainActor @Test
func a4046_onlyAvailableRunningCallsLightTheirOwnLinks() throws {
    var report = BNChatTools()
    report.chatID = "thread"
    report.builtinKnown = true
    report.tools = ["Read", "Edit", "Search", "Grep"].map { name in
        .with {
            $0.key = "builtin:claude:\(name)"
            $0.name = name
            $0.origin = .builtIn
            $0.scope = .workspace
            $0.offered = true
            $0.state = name == "Search" ? .off : .on
        }
    }
    let access = try #require(ChatToolAccess(report, chatID: "thread"))
    var state = ChatState()
    state.chat.chatID = report.chatID
    state.chat.agent = "claude"
    state.entries = ["Read", "Edit", "Search", "Other"].map { name in
        let item = BNItem.with {
            $0.itemID = "item-\(name)"
            $0.kind = .toolCall
            $0.name = name
            $0.toolKind = .read
            $0.status = name == "Edit" ? .completed : .running
        }
        return ChatEntry(id: item.itemID, turnID: "turn", tsMs: 1, body: .item(item))
    }

    let map = AgentToolMap(access: access, state: state)
    let diagram = AgentToolDiagram(map: map, agentName: "Agent", detail: "", accent: .blue, rowPrefix: "tools") { _ in
        Issue.record("Rendering the links opened a tool")
    }
    let active = try #require(map.rows.first)
    #expect(diagram.indicator(active, enabled: true, reduced: false) == .glint)
    #expect(diagram.indicator(active, enabled: true, reduced: true) == .endpoint)
    #expect(diagram.toolMotion(false).indicator(active, enabled: true, reduced: false) == .endpoint)
    #expect(diagram.toolMotion(true).indicator(active, enabled: true, reduced: true) == .endpoint)
    #expect(diagram.indicator(active, enabled: false, reduced: false) == .none)
    #expect(diagram.totals == "4 loaded calls · 3 running")
    #expect(map.unmatched == 1)
    #expect(AgentToolDiagram.value(map.rows[2]) == "1 loaded call · Running")
    #expect(!map.rows[2].access.available)
    let unknown = AgentToolMap(access: access, state: nil)
    for row in Array(map.rows.dropFirst()) + unknown.rows {
        #expect(diagram.indicator(row, enabled: true, reduced: false) == .none)
        #expect(diagram.indicator(row, enabled: true, reduced: true) == .none)
    }
}

@MainActor @Test
func a4046_glintTravelsFromNodeToToolOnCompactAndBothWideLinks() {
    let node = CGRect(x: 260, y: 30, width: 120, height: 70)
    for wide in [false, true] {
        for left in [false, true] {
            let card = CGRect(x: left ? 10 : 420, y: 180, width: 210, height: 70)
            let line = AgentToolDiagram.link(from: node, to: card, wide: wide,
                                             direction: left ? .rightToLeft : .leftToRight)
            #expect(line.currentPoint == CGPoint(x: left ? card.maxX : card.minX, y: card.midY))
            #expect(AgentToolDiagram.glint(on: line, at: 0).isEmpty)
            #expect(AgentToolDiagram.glint(on: line, at: 1).isEmpty)
            let early = AgentToolDiagram.glint(on: line, at: 0.2).boundingRect
            let late = AgentToolDiagram.glint(on: line, at: 0.8).boundingRect
            #expect(!early.isNull && !late.isNull)
            #expect(early.maxY < late.minY)
            if wide {
                #expect(left ? early.midX > late.midX : early.midX < late.midX)
            } else {
                #expect(left ? early.midX > card.maxX : early.midX < card.minX)
            }
        }
    }
}
