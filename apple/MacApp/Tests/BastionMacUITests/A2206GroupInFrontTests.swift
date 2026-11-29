import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Part 22, card A2206, follow-up 1 of card A2202: the group in front is the one that holds the keyboard (the web's
// focused group). The Notion tab's line is in the text color under its tab in front, in the quiet text in every
// other group. In the fixture's dock window (`A905Scene`), never on the screen.

// MARK: - Follow-up 1 of A2202: the Notion line of a group behind

@MainActor @Test func a2206_theNotionLineIsQuietUnderTheTabOfAGroupNotInFront() async throws {
    try await a2206Layout(.notion) {
        let scene = try A905Scene(theme: "notion")
        defer { scene.finish() }
        let dock = scene.dock
        let chats = try scene.groupID(holding: "chat:\(Fixture.chatIDs[0])")
        let tools = try scene.groupID(holding: "changes")
        let chatsView = try #require(dock.groupView(chats))
        let toolsView = try #require(dock.groupView(tools))
        let tokens = Theme.style

        /// The color of the middle of the line under the tab in front of `group`.
        @MainActor func line(_ group: String, in png: Data) throws -> NSColor {
            let model = try #require(dock.model.group(group))
            let index = try #require(model.tabs.firstIndex(of: model.active))
            let tab = dock.tabRects(of: group)[index]
            let y = tab.maxY + tokens.tabBlock - NotionTabMetrics.edge / 2
            return try #require(Snapshotter.color(in: png, at: dock.convert(CGPoint(x: tab.midX, y: y), to: scene.root)))
        }

        // The keyboard in the chats: their group is in front, the tools' is not.
        scene.window.makeFirstResponder(chatsView)
        #expect(chatsView.isInFront && !toolsView.isInFront)
        var png = try scene.png()
        try png.write(to: shotsDir.appendingPathComponent("a2206-notion-line-chats.png"))
        let lit = try line(chats, in: png)
        let quiet = try line(tools, in: png)
        #expect(close(lit, tokens.text.color()), "\(lit)")
        #expect(close(quiet, tokens.soft.color()), "\(quiet)")

        // The keyboard in the tools: the other way round.
        scene.window.makeFirstResponder(toolsView)
        #expect(toolsView.isInFront && !chatsView.isInFront)
        png = try scene.png()
        #expect(close(try line(chats, in: png), tokens.soft.color()))
        #expect(close(try line(tools, in: png), tokens.text.color()))

        // The keyboard out of every group (the title bar, the window): the group in front stays.
        scene.window.makeFirstResponder(nil)
        #expect(toolsView.isInFront && !chatsView.isInFront)
    }
}
