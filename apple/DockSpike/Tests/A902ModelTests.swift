import Foundation
import Testing
@testable import DockModel
import DockUI

// The model of the dock (card A902): every operation, the cleanup of empty
// groups and splits, the placement, and a layout that codes and decodes.

private let dockSize = CGSize(width: 1496, height: 893)
private let gap = 8.0

private func standard() -> Layout {
    Panels.standard(size: dockSize, gap: gap)
}

private func rect(_ layout: Layout, _ panel: String) throws -> CGRect {
    let id = try #require(layout.group(holding: panel)?.id)
    return try #require(layout.placement(in: CGRect(origin: .zero, size: dockSize), gap: gap).rect(of: id))
}

/// The tree as text, to compare shapes: groups as their tabs, splits as their axis.
private func shape(_ node: Node?) -> String {
    switch node {
    case .group(let group): group.tabs.joined(separator: ",")
    case .split(let split): "\(split.axis)[" + split.children.map(shape).joined(separator: " | ") + "]"
    case nil: "empty"
    }
}

private func shares(_ node: Node?) -> [Double]? {
    if case .split(let split) = node { split.fractions } else { nil }
}

@Test func a902_theDefaultLayoutIsTheWebs() throws {
    let layout = standard()
    #expect(shape(layout.root) == "row[workspaces | chat:tie-break,chat:review,chat:badge,file:score-fight.ts | column[changes,files,checks,search | term:tests,term:zsh]]")
    #expect(layout.groups.map(\.active) == ["workspaces", "chat:tie-break", "changes", "term:tests"])
    #expect(abs(try rect(layout, "workspaces").width - Layout.leftWidth) <= 1)
    #expect(abs(try rect(layout, "changes").width - Layout.rightWidth) <= 1)
    #expect(abs(try rect(layout, "term:tests").height - Layout.bottomHeight) <= 1)
    #expect(layout.isSound)
}

@Test func a902_addOpensAtTheEndInFrontOrBringsAnOpenPanelForward() {
    var layout = standard()
    layout.close("search")
    layout.add("search", to: layout.group(holding: "workspaces")?.id)
    #expect(layout.group(holding: "workspaces")?.tabs == ["workspaces", "search"])
    #expect(layout.group(holding: "search")?.active == "search")
    layout.add("chat:badge")
    #expect(layout.group(holding: "chat:badge")?.active == "chat:badge")
    #expect(layout.panels.filter { $0 == "chat:badge" }.count == 1)
    var empty = Layout()
    empty.add("files")
    #expect(shape(empty.root) == "files")
}

@Test func a902_activateBringsATabForward() {
    var layout = standard()
    layout.activate("checks")
    #expect(layout.group(holding: "checks")?.active == "checks")
    layout.activate("nothing")
    #expect(layout.group(holding: "checks")?.active == "checks")
}

@Test func a902_closingTheTabInFrontBringsTheNextOne() {
    var layout = standard()
    layout.close("chat:tie-break")
    #expect(layout.group(holding: "chat:review")?.active == "chat:review")
    layout.activate("file:score-fight.ts")
    layout.close("file:score-fight.ts")
    #expect(layout.group(holding: "chat:review")?.active == "chat:badge")
}

@Test func a902_anEmptyGroupGoesAndASplitOfOneIsReplacedByItsChild() throws {
    var layout = standard()
    let right = try rect(layout, "changes").width
    layout.close("term:tests")
    layout.close("term:zsh")
    #expect(shape(layout.root) == "row[workspaces | chat:tie-break,chat:review,chat:badge,file:score-fight.ts | changes,files,checks,search]")
    #expect(abs(try rect(layout, "changes").width - right) <= 1)
    for panel in layout.panels { layout.close(panel) }
    #expect(layout.root == nil)
    #expect(layout.groups.isEmpty)
}

@Test func a902_aGoneGroupLeavesItsRoomToTheOneBefore() throws {
    var layout = standard()
    let before = try #require(shares(layout.root))
    layout.move("files", to: try #require(layout.group(holding: "chat:review")?.id), edge: .right)
    #expect(try #require(shares(layout.root)).count == 4)
    layout.close("files")
    #expect(zip(try #require(shares(layout.root)), before).allSatisfy { abs($0 - $1) < 1e-9 })
    // The first child has none before it: its room goes to the one after.
    layout.close("workspaces")
    let after = try #require(shares(layout.root))
    #expect(after.count == 2)
    #expect(abs(after[0] - (before[0] + before[1])) < 1e-9)
}

@Test func a902_movingATabIntoAGroupPutsItAtTheIndexInFront() throws {
    var layout = standard()
    let tools = try #require(layout.group(holding: "changes")?.id)
    layout.move("chat:review", to: tools, at: 1)
    #expect(layout.group(tools)?.tabs == ["changes", "chat:review", "files", "checks", "search"])
    #expect(layout.group(tools)?.active == "chat:review")
    #expect(layout.group(holding: "chat:tie-break")?.tabs == ["chat:tie-break", "chat:badge", "file:score-fight.ts"])
}

@Test func a902_movingATabInsideItsGroupReordersIt() throws {
    var layout = standard()
    let chats = try #require(layout.group(holding: "chat:tie-break")?.id)
    layout.move("chat:tie-break", to: chats, at: 3)
    #expect(layout.group(chats)?.tabs == ["chat:review", "chat:badge", "chat:tie-break", "file:score-fight.ts"])
    layout.move("file:score-fight.ts", to: chats, at: 0)
    #expect(layout.group(chats)?.tabs == ["file:score-fight.ts", "chat:review", "chat:badge", "chat:tie-break"])
}

@Test func a902_aTabOnTheEdgeOfAGroupMakesAGroupBesideIt() throws {
    var layout = standard()
    let chats = try #require(layout.group(holding: "chat:tie-break")?.id)
    let before = try rect(layout, "chat:tie-break")
    layout.move("files", to: chats, edge: .right)
    #expect(shape(layout.root) == "row[workspaces | chat:tie-break,chat:review,chat:badge,file:score-fight.ts | files | column[changes,checks,search | term:tests,term:zsh]]")
    let left = try rect(layout, "chat:tie-break")
    let right = try rect(layout, "files")
    #expect(abs(left.width - right.width) <= 1)
    // One more gap in the row: the groups after it give up their share of it.
    #expect(abs(right.maxX - before.maxX) <= gap)
    #expect(layout.group(holding: "files")?.id != chats)

    layout.move("term:tests", to: chats, edge: .bottom)
    #expect(shape(layout.root) == "row[workspaces | column[chat:tie-break,chat:review,chat:badge,file:score-fight.ts | term:tests] | files | column[changes,checks,search | term:zsh]]")
    layout.move("search", to: chats, edge: .left)
    layout.move("checks", to: chats, edge: .top)
    #expect(shape(layout.root) == "row[workspaces | column[row[search | column[checks | chat:tie-break,chat:review,chat:badge,file:score-fight.ts]] | term:tests] | files | column[changes | term:zsh]]")
    #expect(layout.isSound)
}

@Test func a902_aGroupsOnlyTabOnItsOwnEdgeChangesNothing() throws {
    var layout = standard()
    let before = layout
    layout.move("workspaces", to: try #require(layout.group(holding: "workspaces")?.id), edge: .right)
    #expect(layout == before)
}

@Test func a902_aSplitInsideASplitOfTheSameAxisJoinsIt() throws {
    var layout = standard()
    let chats = try #require(layout.group(holding: "chat:tie-break")?.id)
    layout.move("search", to: chats, edge: .bottom)
    layout.move("files", to: try #require(layout.group(holding: "search")?.id), edge: .right)
    #expect(shape(layout.root) == "row[workspaces | column[chat:tie-break,chat:review,chat:badge,file:score-fight.ts | row[search | files]] | column[changes,checks | term:tests,term:zsh]]")
    for panel in ["chat:tie-break", "chat:review", "chat:badge", "file:score-fight.ts"] { layout.close(panel) }
    #expect(shape(layout.root) == "row[workspaces | search | files | column[changes,checks | term:tests,term:zsh]]")
    #expect(abs(try #require(shares(layout.root)).reduce(0, +) - 1) < 1e-9)
}

@Test func a902_resizeMovesASashAndKeepsTheMinimum() throws {
    var layout = standard()
    let left = try rect(layout, "workspaces").width
    layout.resize(at: [], sash: 0, by: 50 / (dockSize.width - 2 * gap), minimum: 0.05)
    #expect(abs(try rect(layout, "workspaces").width - (left + 50)) <= 1)
    layout.resize(at: [], sash: 0, by: -1, minimum: 0.05)
    #expect(abs(try rect(layout, "workspaces").width - 0.05 * (dockSize.width - 2 * gap)) <= 1)
    let terminals = try rect(layout, "term:tests").height
    layout.resize(at: [2], sash: 0, by: 0.1, minimum: 0.05)
    #expect(try rect(layout, "term:tests").height < terminals)
    let before = layout
    layout.resize(at: [7], sash: 0, by: 0.1, minimum: 0.05)
    layout.resize(at: [], sash: 5, by: 0.1, minimum: 0.05)
    #expect(layout == before)
}

@Test func a902_maximizeFillsTheDockAndRestoreUndoesIt() throws {
    var layout = standard()
    let chats = try #require(layout.group(holding: "chat:tie-break")?.id)
    layout.maximize(chats)
    let room = CGRect(origin: .zero, size: dockSize)
    #expect(layout.placement(in: room, gap: gap) == Placement(groups: [Placed(id: chats, rect: room)], sashes: []))
    layout.restore()
    #expect(layout.placement(in: room, gap: gap).groups.count == 4)
    layout.maximize("nothing")
    #expect(layout.maximized == nil)
    let terminals = try #require(layout.group(holding: "term:zsh")?.id)
    layout.maximize(terminals)
    layout.close("term:tests")
    layout.close("term:zsh")
    #expect(layout.maximized == nil)
}

@Test func a902_thePlacementKeepsTheGapAndTheRoom() {
    let room = CGRect(x: 8, y: 0, width: 1496, height: 893)
    let placement = standard().placement(in: room, gap: gap)
    #expect(placement.groups.count == 4)
    #expect(placement.groups.allSatisfy { room.contains($0.rect) })
    #expect(placement.sashes.count == 3)
    for sash in placement.sashes {
        #expect(Double(sash.axis == .row ? sash.rect.width : sash.rect.height) == gap)
    }
    for (index, first) in placement.groups.enumerated() {
        for second in placement.groups.dropFirst(index + 1) { #expect(!first.rect.intersects(second.rect)) }
    }
}

@Test func a902_aLayoutCodesAndDecodesToTheSameValue() throws {
    var layout = standard()
    let chats = try #require(layout.group(holding: "chat:tie-break")?.id)
    layout.move("files", to: chats, edge: .right)
    layout.move("term:tests", to: chats, edge: .bottom)
    layout.maximize(chats)
    let data = try JSONEncoder().encode(layout)
    #expect(try JSONDecoder().decode(Layout.self, from: data) == layout)
    // The file reads like the tree: a split has an axis, a group its tabs.
    let text = String(decoding: data, as: UTF8.self)
    #expect(text.contains("\"axis\":\"row\""))
    #expect(text.contains("\"tabs\":[\"files\"]"))
    // New groups never reuse an id after a round trip.
    var again = try JSONDecoder().decode(Layout.self, from: data)
    again.move("search", to: chats, edge: .top)
    #expect(Set(again.groups.map(\.id)).count == again.groups.count)
}

@Test func a902_theStoreSavesReadsAndRefusesAnUnsoundFile() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "a902-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = LayoutStore(url: folder.appending(path: "layout.json"))
    #expect(try store.load() == nil)
    var layout = standard()
    layout.close("search")
    try store.save(layout)
    #expect(try store.load() == layout)
    let broken = #"{"root":{"axis":"row","children":[{"id":"g1","tabs":["files"],"active":"files"}],"fractions":[1]},"nextGroup":2}"#
    try Data(broken.utf8).write(to: store.url)
    #expect(throws: LayoutStore.Unsound.self) { try store.load() }
    try Data("not json".utf8).write(to: store.url)
    #expect(throws: DecodingError.self) { try store.load() }
}
