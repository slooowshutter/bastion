import CoreGraphics
import Testing
@testable import BastionKit

private let a3209Room = CGRect(x: 0, y: 0, width: 1512, height: 900)
private let a3209Layout = DockLayout.standard(left: ["side"], middle: ["chat"], right: ["tools"], bottom: ["terminal"])

@Test func a3209_omittingBothToolsAndTerminalDropsTheirSplitAndGapOnlyWhileHidden() throws {
    let layout = a3209Layout
    let chat = try #require(layout.group(holding: "chat")?.id)
    let side = try #require(layout.group(holding: "side")?.id)
    let hidden = Set(layout.groups.map(\.id)).subtracting([chat, side])
    let shown = layout.placement(in: a3209Room, gap: 8, hidingGroups: hidden)
    #expect(shown.groups.map(\.id) == [side, chat])
    #expect(shown.rect(of: chat)?.maxX == a3209Room.maxX)
    #expect(shown.sashes.count == 1)
    let sash = try #require(shown.sashes.first)
    let resized = layout.resized(sash, by: 30, hidingGroups: hidden)
    let after = resized.placement(in: a3209Room, gap: 8)
    let before = layout.placement(in: a3209Room, gap: 8)
    for id in hidden { #expect(after.rect(of: id) == before.rect(of: id)) }
    let initial = try #require(before.rect(of: side))
    #expect(after.rect(of: side)?.width == initial.width + 30)
    #expect(resized.groups == layout.groups && resized.isSound)
}

@Test func a3209_resizingANestedColumnAddressesItsOriginalSlotAfterHidingTwoSiblings() throws {
    let layout = a3209Layout
    let tools = try #require(layout.group(holding: "tools")?.id)
    let term = try #require(layout.group(holding: "terminal")?.id)
    let hidden = Set(layout.groups.map(\.id)).subtracting([tools, term])
    let shown = layout.placement(in: a3209Room, gap: 8, hidingGroups: hidden)
    let sash = try #require(shown.sashes.first)
    #expect(shown.sashes.count == 1 && sash.axis == .column)
    let resized = layout.resized(sash, by: -22, hidingGroups: hidden)
    let top = try #require(shown.rect(of: tools))
    #expect(resized.placement(in: a3209Room, gap: 8).rect(of: tools)?.height == top.height - 22)
    let alone = resized.placement(in: a3209Room, gap: 8, hidingGroups: hidden.union([term]))
    #expect(alone.rect(of: tools) == a3209Room && alone.sashes.isEmpty)
    #expect(resized.groups == layout.groups && resized.isSound)
}

@Test func a3209_maximizeIgnoresUnrelatedHiddenGroupsAndAnEmptyProjectionHasNoSash() throws {
    var layout = a3209Layout
    let tools = try #require(layout.group(holding: "tools")?.id)
    let term = try #require(layout.group(holding: "terminal")?.id)
    layout.maximize(tools)
    #expect(layout.placement(in: a3209Room, gap: 8, hidingGroups: [term]).rect(of: tools) == a3209Room)
    let both = layout.placement(in: a3209Room, gap: 8, hidingGroups: [tools, term])
    #expect(both.groups.count == 2 && both.sashes.count == 1)
    let zero = layout.placement(in: a3209Room, gap: 8, hidingGroups: Set(layout.groups.map(\.id)))
    #expect(zero.groups.isEmpty && zero.sashes.isEmpty)
    #expect(layout.maximized == tools)
}
