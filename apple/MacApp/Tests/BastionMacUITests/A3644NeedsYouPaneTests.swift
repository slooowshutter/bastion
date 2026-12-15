import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor private func a3644Press(_ bench: A1712Bench, row: String? = nil, label: String? = nil) throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    bench.window.root.layoutSubtreeIfNeeded()
    var pending: [AnyObject] = [bench.dashboard.view]
    while let node = pending.popLast() {
        let matchesRow = row.map { node.accessibilityIdentifier?() == NeedsYouID.row($0) } ?? false
        let matchesLabel = label.map { node.accessibilityLabel?() == $0 } ?? false
        if (matchesRow || matchesLabel) && node.accessibilityPerformPress?() == true { return }
        pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    Issue.record("Missing accessible row or control \(row ?? label ?? "")")
    throw CancellationError()
}

@MainActor private func a3644Scroll(_ scroll: NSScrollView, to y: CGFloat) {
    scroll.contentView.scroll(to: CGPoint(x: 0, y: y))
    scroll.reflectScrolledClipView(scroll.contentView)
}

@MainActor @Test func a3644_explicitActivationAndReselectionRevealTheItemAndRearmIt() async throws {
    let box = A959States()
    let bench = try A1712Bench(box)
    let model = bench.model
    let sends = a959CountSends(model)
    let ask = try a959Item(bench.dashboard, "c-ask")
    let key = try #require(ask.frontKey)
    let scroll = try a959ScrollView(bench.dashboard)
    try #require(bench.dashboard.view.bounds.width < NeedsYouMetrics.splitFrom)
    for pass in 0..<2 {
        if pass > 0 { a3644Scroll(scroll, to: 0) }
        try await bench.until("the list is at the top") {
            scroll.contentView.bounds.minY == 0 && !model.needsYou.inView.contains(key)
        }
        try a3644Press(bench, row: ask.id)
        try await bench.until("the explicit selection reveals both parts") {
            model.needsYou.picked == ask.id && scroll.contentView.bounds.minY > 0 && model.needsYou.inView.contains(key)
        }
        #expect(!model.needsYouArmed(key))
        box.advance(NeedsYouModel.armDelay)
        #expect(model.needsYouArmed(key))
    }
    #expect(sends.count == 0)
}

@MainActor @Test func a3644_modelAndFilterChangesAndCoveredRowsLeaveTheCompactListInPlace() async throws {
    let bench = try A1712Bench(A959States())
    let model = bench.model
    let scroll = try a959ScrollView(bench.dashboard)
    let sends = a959CountSends(model)
    try a3644Press(bench, label: "Test 4")
    try await bench.until("a test has the pin") { bench.work.tests.contains { model.needsYou.picked == $0.id } }
    #expect(scroll.contentView.bounds.minY == 0)
    try a3644Press(bench, label: "All")
    let filter = NeedsYouFilter(bench.entries, kind: nil)
    let engine = try a959Item(bench.dashboard, "c-engine")
    let next = try #require(filter.neighbor(of: engine.id, key: .downArrow, modifiers: []))
    model.pickNeedsYou(next)
    try await bench.until("the keyboard selection is in the list") { model.needsYou.picked == next }
    #expect(scroll.contentView.bounds.minY == 0)
    let cover = NSView(frame: .zero)
    bench.window.root.addSubview(cover)
    defer { cover.removeFromSuperview() }
    cover.frame = bench.window.root.bounds
    try await bench.until("the page is covered") { model.needsYou.cover.covered }
    try a3644Press(bench, row: engine.id)
    let key = try #require(engine.frontKey)
    try await bench.until("the pinned item is drawn under the cover") { model.needsYou.seen[key]?.count == 2 }
    #expect(scroll.contentView.bounds.minY == 0)
    #expect(!model.needsYouArmed(key) && sends.count == 0)
}

@MainActor @Test func a3644_compactFollowsAnAnsweredRequestInTheSameChatButNeverAnswersTheNext() async throws {
    let box = A959States()
    let bench = try A1712Bench(box)
    let model = bench.model
    box.states["c-ask"]?.approvals.append(ChatApproval(itemID: "tool-second", request: a959Request("second")))
    model.refresh()
    var sends = 0
    model.needsYou.send = { _, _, done in sends += 1; done(nil) }
    let ask = try a959Item(bench.dashboard, "c-ask")
    let key = try #require(ask.frontKey)
    try a3644Press(bench, row: ask.id)
    try await bench.until("the selected request is visible") { model.needsYou.inView.contains(key) }
    box.advance(NeedsYouModel.armDelay)
    try #require(model.perform(try a959Button(ask, "Deny").action, for: ask))
    let scroll = try a959ScrollView(bench.dashboard)
    let before = scroll.contentView.bounds.minY
    box.states["c-ask"]?.approvals.removeFirst()
    model.refresh()
    let next = try a959Item(bench.dashboard, "c-ask")
    let second = try #require(next.frontKey)
    try #require(next.id == ask.id && second != key)
    try await bench.until("the next request follows Done today in view") {
        scroll.contentView.bounds.minY > before && model.needsYou.inView.contains(second)
    }
    #expect(!model.needsYouArmed(second))
    #expect(!model.perform(try a959Button(next, "Deny").action, for: next))
    #expect(sends == 1)
}

@MainActor @Test func a3644_wideResetsOnlyTheDetailEvenWhenAnotherRequestHasTheSameAgent() async throws {
    let box = A959States()
    let bench = try A1712Bench(box)
    let model = bench.model
    let sends = a959CountSends(model)
    let group = try #require(bench.window.view.model.group(holding: DashboardController.panelID)).id
    bench.window.view.change { $0.maximize(group) }
    try await bench.until("the two columns") { bench.dashboard.view.bounds.width >= NeedsYouMetrics.splitFrom }
    let lines = (1...NeedsYouItem.wholeLines).map { "echo \($0)" }.joined(separator: "\\n")
    let rows = ["first", "next"].map {
        ChatApproval(itemID: "tool-\($0)", request: a959Request($0, input: #"{"command":""# + lines + #""}"#))
    }
    box.states["c-ask"]?.approvals = rows
    box.states["c-move"]?.approvals = rows
    model.refresh()
    let ask = try a959Item(bench.dashboard, "c-ask")
    let key = try #require(ask.frontKey)
    try a3644Press(bench, row: ask.id)
    try await bench.until("the long request exceeds the detail viewport") { model.needsYou.tooTall.contains(key) }
    let detail = try a959ScrollView(bench.dashboard)
    for sameChat in [true, false] {
        a3644Scroll(detail, to: detail.contentView.bounds.height)
        try await bench.until("the detail has been scrolled") { detail.contentView.bounds.minY > 0 }
        let new: NeedsYouItem
        if sameChat {
            box.states["c-ask"]?.approvals.removeFirst()
            model.refresh()
            new = try a959Item(bench.dashboard, "c-ask")
        } else {
            new = try a959Item(bench.dashboard, "c-move")
            try a3644Press(bench, row: new.id)
        }
        let next = try #require(new.frontKey)
        try await bench.until("the new request starts at the top") {
            detail.contentView.bounds.minY == 0 && model.needsYou.tooTall.contains(next)
        }
        #expect(!model.needsYouArmed(next))
    }
    #expect(sends.count == 0)
}
