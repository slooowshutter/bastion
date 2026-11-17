import CoreGraphics
import Foundation
import Testing

@testable import PitwallKit

// Acceptance tests of card A903: the model of the dock. Every operation, the
// cleanup of empty groups and splits, the placement with sides in points, the
// tab used before, the edges of the whole dock, and a layout that codes and
// decodes.

private let gap = 8.0
private let room = CGRect(x: 0, y: 0, width: 1512, height: 901)

private func standard() -> DockLayout {
    DockLayout.standard(
        left: ["workspaces"],
        middle: ["chat:tie-break", "chat:review", "chat:badge", "file:score-fight.ts"],
        right: ["changes", "files", "checks", "search"],
        bottom: ["term:tests", "term:zsh"])
}

private func rect(_ layout: DockLayout, _ panel: String, in area: CGRect = room) throws -> CGRect {
    let id = try #require(layout.group(holding: panel)?.id)
    return try #require(layout.placement(in: area, gap: gap).rect(of: id))
}

/// The tree as text, to compare shapes: groups as their tabs, splits as their axis.
private func shape(_ node: DockNode?) -> String {
    switch node {
    case .group(let group): group.tabs.joined(separator: ",")
    case .split(let split): "\(split.axis)[" + split.children.map(shape).joined(separator: " | ") + "]"
    case nil: "empty"
    }
}

private func extents(_ node: DockNode?) -> [DockExtent]? {
    if case .split(let split) = node { split.extents } else { nil }
}

private func sameExtents(_ first: [DockExtent]?, _ second: [DockExtent]) -> Bool {
    guard let first, first.count == second.count else { return false }
    return zip(first, second).allSatisfy { pair in
        switch pair {
        case (.points(let a), .points(let b)), (.share(let a), .share(let b)): abs(a - b) < 1e-9
        default: false
        }
    }
}

/// A layout from the text of a file, for shapes that the operations do not make at once.
private func decoded(_ json: String) throws -> DockLayout {
    try JSONDecoder().decode(DockLayout.self, from: Data(json.utf8))
}

private func leaf(_ id: String, _ tabs: [String]) -> String {
    let list = tabs.map { "\"\($0)\"" }.joined(separator: ",")
    return "{\"id\":\"\(id)\",\"tabs\":[\(list)],\"active\":\"\(tabs[0])\"}"
}

private func row(_ children: [String], _ extents: [String]) -> String {
    "{\"axis\":\"row\",\"children\":[\(children.joined(separator: ","))],\"extents\":[\(extents.joined(separator: ","))]}"
}

private func column(_ children: [String], _ extents: [String]) -> String {
    "{\"axis\":\"column\",\"children\":[\(children.joined(separator: ","))],\"extents\":[\(extents.joined(separator: ","))]}"
}

private func file(_ root: String) -> String {
    "{\"root\":\(root),\"nextGroup\":10}"
}

// MARK: Ported from the spike

@Test func a903_theDefaultLayoutIsTheWebs() throws {
    let layout = standard()
    #expect(shape(layout.root) == "row[workspaces | chat:tie-break,chat:review,chat:badge,file:score-fight.ts | column[changes,files,checks,search | term:tests,term:zsh]]")
    #expect(layout.groups.map(\.active) == ["workspaces", "chat:tie-break", "changes", "term:tests"])
    #expect(sameExtents(extents(layout.root), [.points(272), .share(1), .points(470)]))
    #expect(layout.isSound)
}

@Test func a903_addOpensAtTheEndInFrontOrBringsAnOpenPanelForward() {
    var layout = standard()
    layout.close("search")
    layout.add("search", to: layout.group(holding: "workspaces")?.id)
    #expect(layout.group(holding: "workspaces")?.tabs == ["workspaces", "search"])
    #expect(layout.group(holding: "search")?.active == "search")
    layout.add("chat:badge")
    #expect(layout.group(holding: "chat:badge")?.active == "chat:badge")
    #expect(layout.panels.filter { $0 == "chat:badge" }.count == 1)
    var empty = DockLayout()
    empty.add("files")
    #expect(shape(empty.root) == "files")
}

@Test func a903_activateBringsATabForward() {
    var layout = standard()
    layout.activate("checks")
    #expect(layout.group(holding: "checks")?.active == "checks")
    layout.activate("nothing")
    #expect(layout.group(holding: "checks")?.active == "checks")
}

@Test func a903_closingTheTabInFrontBringsTheTabUsedBefore() {
    var layout = standard()
    layout.close("chat:tie-break")
    #expect(layout.group(holding: "chat:review")?.active == "chat:review")
    layout.activate("file:score-fight.ts")
    layout.close("file:score-fight.ts")
    // Not the neighbor (chat:badge): the one used before the file.
    #expect(layout.group(holding: "chat:review")?.active == "chat:review")
}

@Test func a903_anEmptyGroupGoesAndASplitOfOneIsReplacedByItsChild() throws {
    var layout = standard()
    layout.close("term:tests")
    layout.close("term:zsh")
    #expect(shape(layout.root) == "row[workspaces | chat:tie-break,chat:review,chat:badge,file:score-fight.ts | changes,files,checks,search]")
    // The tools column kept its extent: 470 points.
    #expect(sameExtents(extents(layout.root), [.points(272), .share(1), .points(470)]))
    #expect(abs(try rect(layout, "changes").width - 470) <= 1)
    for panel in layout.panels { layout.close(panel) }
    #expect(layout.root == nil)
    #expect(layout.groups.isEmpty)
}

@Test func a903_aGoneGroupLeavesItsRoomToTheOneBefore() throws {
    var layout = standard()
    let before = try #require(extents(layout.root))
    layout.move("files", to: try #require(layout.group(holding: "chat:review")?.id), edge: .right)
    #expect(try #require(extents(layout.root)).count == 4)
    layout.close("files")
    #expect(sameExtents(extents(layout.root), before))
    // The first child has none before it, and a points child leaves nothing:
    // the share keeps what it had.
    layout.close("workspaces")
    #expect(sameExtents(extents(layout.root), [.share(1), .points(470)]))
}

@Test func a903_aGoneSharePassesItsRoomToTheShareBefore() throws {
    var layout = try decoded(file(row(
        [leaf("g1", ["a"]), leaf("g2", ["b"]), leaf("g3", ["c"]), leaf("g4", ["d"])],
        [#"{"points":100}"#, #"{"share":1}"#, #"{"share":2}"#, #"{"points":100}"#])))
    layout.close("c")
    #expect(sameExtents(extents(layout.root), [.points(100), .share(3), .points(100)]))
    layout.close("a")
    layout.close("b")
    #expect(shape(layout.root) == "d")
    var first = try decoded(file(row(
        [leaf("g1", ["a"]), leaf("g2", ["b"]), leaf("g3", ["c"])],
        [#"{"share":1}"#, #"{"share":2}"#, #"{"points":100}"#])))
    first.close("a")
    #expect(sameExtents(extents(first.root), [.share(3), .points(100)]))
}

@Test func a903_movingATabIntoAGroupPutsItAtTheIndexInFront() throws {
    var layout = standard()
    let tools = try #require(layout.group(holding: "changes")?.id)
    layout.move("chat:review", to: tools, at: 1)
    #expect(layout.group(tools)?.tabs == ["changes", "chat:review", "files", "checks", "search"])
    #expect(layout.group(tools)?.active == "chat:review")
    #expect(layout.group(holding: "chat:tie-break")?.tabs == ["chat:tie-break", "chat:badge", "file:score-fight.ts"])
}

@Test func a903_movingATabInsideItsGroupReordersIt() throws {
    var layout = standard()
    let chats = try #require(layout.group(holding: "chat:tie-break")?.id)
    layout.move("chat:tie-break", to: chats, at: 3)
    #expect(layout.group(chats)?.tabs == ["chat:review", "chat:badge", "chat:tie-break", "file:score-fight.ts"])
    layout.move("file:score-fight.ts", to: chats, at: 0)
    #expect(layout.group(chats)?.tabs == ["file:score-fight.ts", "chat:review", "chat:badge", "chat:tie-break"])
}

@Test func a903_aTabOnTheEdgeOfAGroupMakesAGroupBesideIt() throws {
    var layout = standard()
    let chats = try #require(layout.group(holding: "chat:tie-break")?.id)
    let before = try rect(layout, "chat:tie-break")
    layout.move("files", to: chats, edge: .right)
    #expect(shape(layout.root) == "row[workspaces | chat:tie-break,chat:review,chat:badge,file:score-fight.ts | files | column[changes,checks,search | term:tests,term:zsh]]")
    let left = try rect(layout, "chat:tie-break")
    let right = try rect(layout, "files")
    #expect(abs(left.width - right.width) <= 1)
    // The sides keep their points: the two halves share what the chats had, less one gap.
    #expect(abs(right.maxX - before.maxX) <= gap)
    #expect(abs(try rect(layout, "workspaces").width - 272) <= 1)
    #expect(abs(try rect(layout, "changes").width - 470) <= 1)
    #expect(layout.group(holding: "files")?.id != chats)

    layout.move("term:tests", to: chats, edge: .bottom)
    #expect(shape(layout.root) == "row[workspaces | column[chat:tie-break,chat:review,chat:badge,file:score-fight.ts | term:tests] | files | column[changes,checks,search | term:zsh]]")
    layout.move("search", to: chats, edge: .left)
    layout.move("checks", to: chats, edge: .top)
    #expect(shape(layout.root) == "row[workspaces | column[row[search | column[checks | chat:tie-break,chat:review,chat:badge,file:score-fight.ts]] | term:tests] | files | column[changes | term:zsh]]")
    #expect(layout.isSound)
}

@Test func a903_aGroupsOnlyTabOnItsOwnEdgeChangesNothing() throws {
    var layout = standard()
    let before = layout
    layout.move("workspaces", to: try #require(layout.group(holding: "workspaces")?.id), edge: .right)
    #expect(layout == before)
}

@Test func a903_aSplitInsideASplitOfTheSameAxisJoinsIt() throws {
    var layout = standard()
    let chats = try #require(layout.group(holding: "chat:tie-break")?.id)
    layout.move("search", to: chats, edge: .bottom)
    layout.move("files", to: try #require(layout.group(holding: "search")?.id), edge: .right)
    #expect(shape(layout.root) == "row[workspaces | column[chat:tie-break,chat:review,chat:badge,file:score-fight.ts | row[search | files]] | column[changes,checks | term:tests,term:zsh]]")
    for panel in ["chat:tie-break", "chat:review", "chat:badge", "file:score-fight.ts"] { layout.close(panel) }
    #expect(shape(layout.root) == "row[workspaces | search | files | column[changes,checks | term:tests,term:zsh]]")
    // The two groups hold together what the column had: one share.
    #expect(sameExtents(extents(layout.root), [.points(272), .share(0.5), .share(0.5), .points(470)]))
}

@Test func a903_maximizeFillsTheDockAndRestoreUndoesIt() throws {
    var layout = standard()
    let chats = try #require(layout.group(holding: "chat:tie-break")?.id)
    layout.maximize(chats)
    #expect(layout.placement(in: room, gap: gap) == DockPlacement(groups: [DockPlaced(id: chats, rect: room)], sashes: []))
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

@Test func a903_thePlacementKeepsTheGapAndTheRoom() {
    let area = CGRect(x: 8, y: 0, width: 1496, height: 893)
    let placement = standard().placement(in: area, gap: gap)
    #expect(placement.groups.count == 4)
    #expect(placement.groups.allSatisfy { area.contains($0.rect) })
    #expect(placement.sashes.count == 3)
    for sash in placement.sashes {
        #expect(Double(sash.axis == .row ? sash.rect.width : sash.rect.height) == gap)
    }
    for (index, first) in placement.groups.enumerated() {
        for second in placement.groups.dropFirst(index + 1) { #expect(!first.rect.intersects(second.rect)) }
    }
}

@Test func a903_aLayoutCodesAndDecodesToTheSameValue() throws {
    var layout = standard()
    let chats = try #require(layout.group(holding: "chat:tie-break")?.id)
    layout.move("files", to: chats, edge: .right)
    layout.move("term:tests", to: chats, edge: .bottom)
    layout.maximize(chats)
    let data = try JSONEncoder().encode(layout)
    #expect(try JSONDecoder().decode(DockLayout.self, from: data) == layout)
    // The file reads like the tree: a split has an axis, a group its tabs.
    let text = String(decoding: data, as: UTF8.self)
    #expect(text.contains("\"axis\":\"row\""))
    #expect(text.contains("\"tabs\":[\"files\"]"))
    // New groups never reuse an id after a round trip.
    var again = try JSONDecoder().decode(DockLayout.self, from: data)
    again.move("search", to: chats, edge: .top)
    #expect(Set(again.groups.map(\.id)).count == again.groups.count)
}

// MARK: Sides in points

@Test(arguments: [(1512.0, 901.0), (2400.0, 1300.0)])
func a903_theSidesKeepTheirPointsInAnyWindow(width: Double, height: Double) throws {
    let layout = standard()
    let area = CGRect(x: 0, y: 0, width: width, height: height)
    #expect(abs(try rect(layout, "workspaces", in: area).width - 272) <= 1)
    #expect(abs(try rect(layout, "changes", in: area).width - 470) <= 1)
    #expect(abs(try rect(layout, "term:tests", in: area).height - 250) <= 1)
    let chats = try rect(layout, "chat:tie-break", in: area).width
    #expect(abs(chats - (width - 2 * gap - 272 - 470)) <= 1)
}

@Test func a903_aWindowTooSmallForThePointsShrinksTheSidesInProportion() throws {
    let layout = standard()
    let area = CGRect(x: 0, y: 0, width: 700, height: 901)
    let left = try rect(layout, "workspaces", in: area).width
    let right = try rect(layout, "changes", in: area).width
    let chats = try rect(layout, "chat:tie-break", in: area).width
    #expect(abs(chats - DockLayout.minimumGroup) <= 1)
    #expect(left < 272 && right < 470)
    #expect(abs(left / right - 272.0 / 470.0) < 0.01)
    #expect(abs(left + right + chats + 2 * gap - 700) <= 1)
}

@Test func a903_whenEvenTheMinimumDoesNotFitTheRoomIsDividedEqually() throws {
    let layout = standard()
    let area = CGRect(x: 0, y: 0, width: 250, height: 901)
    let widths = try ["workspaces", "chat:tie-break", "changes"].map { try rect(layout, $0, in: area).width }
    #expect(widths.allSatisfy { abs($0 - (250 - 2 * gap) / 3) <= 1 })
}

@Test func a903_aSplitWithNoShareGivesTheRestToItsLastChild() throws {
    let layout = try decoded(file(row([leaf("g1", ["a"]), leaf("g2", ["b"])], [#"{"points":200}"#, #"{"points":300}"#])))
    let area = CGRect(x: 0, y: 0, width: 1000, height: 500)
    #expect(try rect(layout, "a", in: area).width == 200)
    #expect(try rect(layout, "b", in: area).width == 1000 - gap - 200)
}

@Test func a903_theSharesDivideWhatThePointsLeaveInProportion() throws {
    let layout = try decoded(file(row(
        [leaf("g1", ["a"]), leaf("g2", ["b"]), leaf("g3", ["c"])],
        [#"{"share":1}"#, #"{"share":3}"#, #"{"points":200}"#])))
    let area = CGRect(x: 0, y: 0, width: 1016, height: 500)
    #expect(try rect(layout, "a", in: area).width == 200)
    #expect(try rect(layout, "b", in: area).width == 600)
    #expect(try rect(layout, "c", in: area).width == 200)
}

// MARK: Resize

@Test func a903_resizeBetweenPointsAndShareChangesThePointsChild() throws {
    var layout = standard()
    layout.resize(at: [], sash: 0, by: 50, minimum: 120)
    #expect(sameExtents(extents(layout.root), [.points(322), .share(1), .points(470)]))
    #expect(abs(try rect(layout, "workspaces").width - 322) <= 1)
    layout.resize(at: [], sash: 0, by: -10000, minimum: 120)
    #expect(abs(try rect(layout, "workspaces").width - 120) <= 1)
    // Between a share and the points on its right, the points child shrinks.
    layout.resize(at: [], sash: 1, by: 30, minimum: 120)
    #expect(sameExtents(extents(layout.root), [.points(120), .share(1), .points(440)]))
    // The terminals are under the tools: sash down, terminals shorter.
    layout.resize(at: [2], sash: 0, by: 100, minimum: 120)
    #expect(abs(try rect(layout, "term:tests").height - 150) <= 1)
    layout.resize(at: [2], sash: 0, by: 10000, minimum: 120)
    #expect(abs(try rect(layout, "term:tests").height - 120) <= 1)
    let before = layout
    layout.resize(at: [7], sash: 0, by: 10, minimum: 120)
    layout.resize(at: [], sash: 5, by: 10, minimum: 120)
    layout.resize(at: [], sash: -1, by: 10, minimum: 120)
    #expect(layout == before)
}

@Test func a903_aPointsChildLeavesTheShareItsMinimumWhenTheRoomIsKnown() throws {
    var layout = standard()
    let sash = try #require(layout.placement(in: room, gap: gap).sashes.first { $0.path.isEmpty && $0.index == 0 })
    layout.resize(at: [], sash: 0, by: 10000, minimum: 120, room: sash.length)
    let chats = try rect(layout, "chat:tie-break").width
    #expect(abs(chats - 120) <= 1)
    #expect(abs(try rect(layout, "changes").width - 470) <= 1)
}

@Test func a903_resizeBetweenTwoPointsMovesRoomFromOneToTheOther() throws {
    var layout = try decoded(file(row(
        [leaf("g1", ["a"]), leaf("g2", ["b"]), leaf("g3", ["c"])],
        [#"{"points":200}"#, #"{"points":300}"#, #"{"share":1}"#])))
    layout.resize(at: [], sash: 0, by: 60, minimum: 100)
    #expect(sameExtents(extents(layout.root), [.points(260), .points(240), .share(1)]))
    layout.resize(at: [], sash: 0, by: 1000, minimum: 100)
    #expect(sameExtents(extents(layout.root), [.points(400), .points(100), .share(1)]))
    layout.resize(at: [], sash: 0, by: -1000, minimum: 100)
    #expect(sameExtents(extents(layout.root), [.points(100), .points(400), .share(1)]))
}

@Test func a903_resizeBetweenTwoSharesMovesTheSameAmountOfRoom() throws {
    var layout = try decoded(file(row(
        [leaf("g1", ["a"]), leaf("g2", ["b"]), leaf("g3", ["c"])],
        [#"{"share":1}"#, #"{"share":1}"#, #"{"points":200}"#])))
    let area = CGRect(x: 0, y: 0, width: 1016, height: 500)
    let length = try #require(layout.placement(in: area, gap: gap).sashes.first { $0.index == 0 }).length
    #expect(length == 1000)
    layout.resize(at: [], sash: 0, by: 50, minimum: 100, room: length)
    #expect(try rect(layout, "a", in: area).width == 450)
    #expect(try rect(layout, "b", in: area).width == 350)
    #expect(try rect(layout, "c", in: area).width == 200)
    layout.resize(at: [], sash: 0, by: -10000, minimum: 100, room: length)
    #expect(try rect(layout, "a", in: area).width == 100)
    #expect(try rect(layout, "b", in: area).width == 700)
    layout.resize(at: [], sash: 0, by: 10000, minimum: 100, room: length)
    #expect(try rect(layout, "b", in: area).width == 100)
    // Without the room two shares cannot be told in points: nothing moves.
    let before = layout
    layout.resize(at: [], sash: 0, by: -50, minimum: 100)
    #expect(layout == before)
}

// MARK: A group beside a group

@Test func a903_aGroupBesideAPointsGroupTakesHalfItsPoints() throws {
    var layout = standard()
    layout.move("chat:review", to: try #require(layout.group(holding: "workspaces")?.id), edge: .right)
    #expect(sameExtents(extents(layout.root), [.points(136), .points(136), .share(1), .points(470)]))
    #expect(shape(layout.root).hasPrefix("row[workspaces | chat:review | "))
    var left = standard()
    left.move("chat:review", to: try #require(left.group(holding: "workspaces")?.id), edge: .left)
    #expect(shape(left.root).hasPrefix("row[chat:review | workspaces | "))
    #expect(sameExtents(extents(left.root), [.points(136), .points(136), .share(1), .points(470)]))
}

@Test func a903_aGroupBesideAShareGroupTakesHalfItsShare() throws {
    var layout = standard()
    layout.move("search", to: try #require(layout.group(holding: "chat:tie-break")?.id), edge: .left)
    #expect(sameExtents(extents(layout.root), [.points(272), .share(0.5), .share(0.5), .points(470)]))
    #expect(shape(layout.root).hasPrefix("row[workspaces | search | chat:tie-break"))
}

@Test func a903_aGroupOnTheOtherAxisGetsANewSplitWithTheTargetsExtent() throws {
    var layout = standard()
    layout.move("search", to: try #require(layout.group(holding: "workspaces")?.id), edge: .bottom)
    #expect(sameExtents(extents(layout.root), [.points(272), .share(1), .points(470)]))
    guard case .split(let root)? = layout.root, case .split(let inner) = root.children[0] else {
        Issue.record("the group was not replaced by a split")
        return
    }
    #expect(inner.axis == .column)
    #expect(sameExtents(inner.extents, [.share(1), .share(1)]))
    #expect(abs(try rect(layout, "workspaces").width - 272) <= 1)
}

// MARK: The tab used before

@Test func a903_theTabUsedBeforeComesForwardOnACloseOrAMove() throws {
    var layout = standard()
    layout.activate("files")
    layout.activate("checks")
    layout.activate("search")
    #expect(layout.group(holding: "files")?.recent == ["search", "checks", "files", "changes"])
    layout.close("search")
    #expect(layout.group(holding: "files")?.active == "checks")
    layout.move("checks", to: try #require(layout.group(holding: "workspaces")?.id), at: 1)
    #expect(layout.group(holding: "files")?.active == "files")
    #expect(layout.group(holding: "files")?.recent == ["files", "changes"])
    #expect(layout.group(holding: "workspaces")?.recent == ["checks", "workspaces"])
    // A tab that is not in front leaves without changing the front.
    layout.close("changes")
    #expect(layout.group(holding: "files")?.active == "files")
    #expect(layout.isSound)
}

@Test func a903_aNewTabAndAnActivatedTabGoFirstInRecent() {
    var layout = standard()
    layout.add("notes", to: layout.group(holding: "workspaces")?.id)
    #expect(layout.group(holding: "notes")?.recent == ["notes", "workspaces"])
    layout.activate("workspaces")
    #expect(layout.group(holding: "notes")?.recent == ["workspaces", "notes"])
    #expect(layout.groups.allSatisfy { $0.recent.count == $0.tabs.count })
}

@Test func a903_aDecodedGroupWithAWrongRecentIsRepaired() throws {
    let wrong = #"{"id":"g1","tabs":["a","b","c"],"active":"b","recent":["c","z","c"]}"#
    #expect(try JSONDecoder().decode(DockGroup.self, from: Data(wrong.utf8)).recent == ["c", "a", "b"])
    let missing = #"{"id":"g1","tabs":["a","b","c"],"active":"b"}"#
    #expect(try JSONDecoder().decode(DockGroup.self, from: Data(missing.utf8)).recent == ["b", "a", "c"])
    let good = #"{"id":"g1","tabs":["a","b","c"],"active":"b","recent":["c","b","a"]}"#
    #expect(try JSONDecoder().decode(DockGroup.self, from: Data(good.utf8)).recent == ["c", "b", "a"])
    let inLayout = try decoded(file(leaf("g1", ["a", "b"]).replacingOccurrences(of: "\"active\"", with: "\"recent\":[\"x\"],\"active\"")))
    #expect(inLayout.group("g1")?.recent == ["a", "b"])
    #expect(inLayout.isSound)
}

// MARK: The edges of the whole dock

@Test func a903_aTabOnTheLeftOrRightEdgeOfTheDockJoinsARowRoot() throws {
    var left = standard()
    left.move("search", toDockEdge: .left)
    #expect(shape(left.root).hasPrefix("row[search | workspaces | "))
    #expect(sameExtents(extents(left.root), [.points(300), .points(272), .share(1), .points(470)]))
    #expect(abs(try rect(left, "search").width - 300) <= 1)
    #expect(abs(try rect(left, "search").height - 901) <= 1)

    var right = standard()
    right.move("search", toDockEdge: .right)
    #expect(shape(right.root).hasSuffix("| search]"))
    #expect(sameExtents(extents(right.root), [.points(272), .share(1), .points(470), .points(300)]))
    #expect(abs(try rect(right, "search").maxX - 1512) <= 1)
    #expect(left.isSound && right.isSound)
}

@Test func a903_aTabOnTheTopOrBottomEdgeOfTheDockMakesANewRootSplit() throws {
    var top = standard()
    top.move("search", toDockEdge: .top)
    guard case .split(let root)? = top.root else {
        Issue.record("no split at the root")
        return
    }
    #expect(root.axis == .column)
    #expect(sameExtents(root.extents, [.points(250), .share(1)]))
    #expect(abs(try rect(top, "search").height - 250) <= 1)
    #expect(abs(try rect(top, "search").width - 1512) <= 1)
    #expect(abs(try rect(top, "workspaces").width - 272) <= 1)

    var bottom = standard()
    bottom.move("search", toDockEdge: .bottom)
    #expect(abs(try rect(bottom, "search").maxY - 901) <= 1)
    #expect(abs(try rect(bottom, "search").height - 250) <= 1)
    #expect(top.isSound && bottom.isSound)
}

@Test func a903_aTabOnTheSideEdgeOfAColumnRootMakesARowAroundIt() throws {
    let base = try decoded(file(column(
        [leaf("g1", ["a", "a2"]), leaf("g2", ["b"])], [#"{"share":1}"#, #"{"points":200}"#])))
    var left = base
    left.move("a2", toDockEdge: .left)
    guard case .split(let root)? = left.root else {
        Issue.record("no split at the root")
        return
    }
    #expect(root.axis == .row)
    #expect(sameExtents(root.extents, [.points(300), .share(1)]))
    #expect(abs(try rect(left, "a2").width - 300) <= 1)
    var right = base
    right.move("b", toDockEdge: .right)
    #expect(abs(try rect(right, "b").maxX - 1512) <= 1)
    #expect(abs(try rect(right, "b").width - 300) <= 1)
    #expect(right.group(holding: "a")?.tabs == ["a", "a2"])
    // The same axis on a column: top and bottom join it.
    var top = base
    top.move("a2", toDockEdge: .top)
    #expect(sameExtents(extents(top.root), [.points(250), .share(1), .points(200)]))
    var bottom = base
    bottom.move("a2", toDockEdge: .bottom)
    #expect(sameExtents(extents(bottom.root), [.share(1), .points(200), .points(250)]))
}

@Test func a903_aGroupAtTheEndOfARootWithNoShareTakesTheOldLastsPlace() throws {
    var layout = try decoded(file(row(
        [leaf("g1", ["a", "a2"]), leaf("g2", ["b"])], [#"{"points":200}"#, #"{"points":300}"#])))
    layout.move("a2", toDockEdge: .right)
    #expect(sameExtents(extents(layout.root), [.points(200), .share(1), .points(300)]))
    let area = CGRect(x: 0, y: 0, width: 1000, height: 500)
    #expect(try rect(layout, "a2", in: area).width == 300)
    #expect(try rect(layout, "a", in: area).width == 200)
}

@Test func a903_aGroupThatEmptiesOnTheWayGoesAndMaximizedIsChecked() throws {
    var layout = standard()
    let terminals = try #require(layout.group(holding: "term:zsh")?.id)
    layout.maximize(terminals)
    layout.move("term:zsh", toDockEdge: .left)
    #expect(layout.maximized == terminals)
    layout.move("term:tests", toDockEdge: .right)
    #expect(layout.maximized == nil)
    #expect(layout.isSound)
    #expect(layout.groups.count == 5)
}

@Test func a903_theOnlyTabOfTheOnlyGroupStaysWhereItIs() {
    var layout = DockLayout()
    layout.add("only")
    let before = layout
    for edge in DockEdge.allCases { layout.move("only", toDockEdge: edge) }
    #expect(layout == before)
    layout.move("nothing", toDockEdge: .left)
    #expect(layout == before)
    // With two tabs it can leave.
    layout.add("second")
    layout.move("second", toDockEdge: .left)
    #expect(shape(layout.root) == "row[second | only]")
}

// MARK: The file

@Test func a903_aSavedDockCodesAndDecodesToTheSameValue() throws {
    var layout = standard()
    layout.move("search", toDockEdge: .bottom)
    layout.resize(at: [], sash: 0, by: 40, minimum: 100)
    layout.activate("files")
    let saved = SavedDock(version: SavedDock.currentVersion, layout: layout)
    let data = try JSONEncoder().encode(saved)
    let back = try JSONDecoder().decode(SavedDock.self, from: data)
    #expect(back == saved)
    #expect(back.version == 1)
    #expect(SavedDock.currentVersion == 1)
}

@Test func a903_anExtentReadsAsOneKeyAndRefusesNone() throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    #expect(String(decoding: try encoder.encode(DockExtent.points(272)), as: UTF8.self) == #"{"points":272}"#)
    #expect(String(decoding: try encoder.encode(DockExtent.share(1)), as: UTF8.self) == #"{"share":1}"#)
    #expect(try JSONDecoder().decode(DockExtent.self, from: Data(#"{"points":272}"#.utf8)) == .points(272))
    #expect(try JSONDecoder().decode(DockExtent.self, from: Data(#"{"share":0.5}"#.utf8)) == .share(0.5))
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(DockExtent.self, from: Data("{}".utf8)) }
}

@Test func a903_aLayoutWithTheWrongCountsOrSizesIsNotSound() throws {
    let two = [leaf("g1", ["a"]), leaf("g2", ["b"])]
    #expect(try decoded(file(row(two, [#"{"points":1}"#, #"{"share":1}"#]))).isSound)
    #expect(try !decoded(file(row(two, [#"{"share":1}"#]))).isSound)
    #expect(try !decoded(file(row(two, [#"{"share":1}"#, #"{"share":0}"#]))).isSound)
    #expect(try !decoded(file(row([leaf("g1", ["a"])], [#"{"share":1}"#]))).isSound)
    #expect(try !decoded(file(row([leaf("g1", ["a"]), leaf("g1", ["b"])], [#"{"share":1}"#, #"{"share":1}"#]))).isSound)
}

@Test func a903_aFileThatNamesGroupsPastItsCounterNeverMakesTwoWithOneId() throws {
    var layout = try decoded(#"{"root":\#(row([leaf("g1", ["a", "a2"]), leaf("g7", ["b"])], [#"{"share":1}"#, #"{"share":1}"#])),"nextGroup":2}"#)
    layout.move("a2", to: "g1", edge: .right)
    layout.move("b", to: "g1", edge: .left)
    #expect(Set(layout.groups.map(\.id)).count == layout.groups.count)
    #expect(layout.isSound)
}
