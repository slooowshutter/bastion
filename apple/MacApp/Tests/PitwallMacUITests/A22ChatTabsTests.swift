import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A22: the chat tabs of the header. The rules are
// in the doc comments of `Chat/ChatTabsView.swift`.

private typealias Look = Theme.Chat

private let reference = [
    ChatTab(id: "c1", title: "Tie-break rule", dot: .needsYou),
    ChatTab(id: "c2", title: "Review before merge", dot: .idle),
    ChatTab(id: "c3", title: "Tie badge copy", dot: .idle),
]

/// Tabs in a window that is never shown, at the width that they ask for, or at one that the test gives.
@MainActor
private final class Bench {
    let tabs: ChatTabsView
    let seen = Seen<ChatTabsAction>()
    private var window: NSWindow?

    init(_ list: [ChatTab], selected: String?, width: CGFloat? = nil) {
        tabs = ChatTabsView(tabs: list, selectedID: selected)
        tabs.onAction = { [seen] in seen.actions.append($0) }
        window = host(tabs, size: NSSize(width: width ?? tabs.fittingWidth, height: Look.tabHeight))
    }

    func frame(_ id: String) -> NSRect {
        guard let view = find(tabs, id) else { return .null }
        return topFrame(view, in: tabs)
    }

    func layout(width: CGFloat? = nil) {
        tabs.frame = NSRect(x: 0, y: 0, width: width ?? tabs.fittingWidth, height: Look.tabHeight)
        tabs.layoutSubtreeIfNeeded()
    }
}

@MainActor
private func dotColor(_ root: NSView, _ id: String) -> NSColor? {
    guard let color = find(root, ChatTabsID.dot(id))?.layer?.backgroundColor else { return nil }
    return NSColor(cgColor: color)
}

@MainActor @Test func a22_theTabsOfTheReference() throws {
    let bench = Bench(reference, selected: "c1")
    let tabs = bench.tabs
    #expect(reference.map { text(tabs, ChatTabsID.title($0.id)) } == ["Tie-break rule", "Review before merge", "Tie badge copy"])
    #expect(cutLabels(tabs).isEmpty && strays(tabs).isEmpty, "\(cutLabels(tabs)) \(strays(tabs))")
    #expect(reference.allSatisfy { !isCut(tabs, ChatTabsID.title($0.id)) }, "a short title is shown whole")

    // From the left, 4 apart, then "+". The view asks for exactly that width.
    let first = bench.frame(ChatTabsID.tab("c1")), second = bench.frame(ChatTabsID.tab("c2")), third = bench.frame(ChatTabsID.tab("c3")), add = bench.frame(ChatTabsID.add)
    #expect(abs(first.minX) <= 0.5 && abs(second.minX - first.maxX - Look.tabGap) <= 0.5 && abs(third.minX - second.maxX - Look.tabGap) <= 0.5 && abs(add.minX - third.maxX - Look.tabGap) <= 0.5)
    #expect([first, second, third].allSatisfy { abs($0.height - Look.tabHeight) <= 0.5 && abs($0.minY) <= 0.5 })
    #expect(abs(add.width - Look.tabAddButton) <= 0.5 && abs(add.height - Look.tabAddButton) <= 0.5 && abs(add.midY - Look.tabHeight / 2) <= 0.5)
    #expect(abs(add.maxX - tabs.fittingWidth) <= 0.5 && abs(tabs.intrinsicContentSize.width - tabs.fittingWidth) <= 0.5 && abs(tabs.intrinsicContentSize.height - Look.tabHeight) <= 0.5)

    // A tab is its padding, its title, and its dot when it has one.
    let title = bench.frame(ChatTabsID.title("c2"))
    #expect(abs(title.minX - second.minX - Look.tabPaddingX) <= 0.5 && abs(second.maxX - title.maxX - Look.tabPaddingX) <= 0.5)
    let dot = bench.frame(ChatTabsID.dot("c1")), dotted = bench.frame(ChatTabsID.title("c1"))
    #expect(abs(dot.width - Look.tabDot) <= 0.5 && abs(dot.height - Look.tabDot) <= 0.5 && abs(dot.minX - dotted.maxX - Look.tabInnerGap) <= 0.5 && abs(first.maxX - dot.maxX - Look.tabPaddingX) <= 0.5)
    #expect(close(dotColor(tabs, "c1"), Theme.Color.orange) && find(tabs, ChatTabsID.dot("c2")) == nil, "an idle chat has no dot")

    // In the header, for the picture that the lead puts beside the design.
    let page = NSView()
    page.wantsLayer = true
    page.layer?.backgroundColor = Theme.Color.bg.cgColor
    page.addSubview(tabs)
    // Design 15's header was 48 high (card A921: its height left `Theme`).
    let size = NSSize(width: Theme.Metric.referenceSize.width, height: 48)
    tabs.setFrameOrigin(NSPoint(x: (size.width - tabs.fittingWidth) / 2, y: (size.height - Look.tabHeight) / 2))
    page.frame = NSRect(origin: .zero, size: size)
    guard let bitmap = page.bitmapImageRepForCachingDisplay(in: page.bounds) else {
        Issue.record("no bitmap")
        return
    }
    page.cacheDisplay(in: page.bounds, to: bitmap)
    let png = try #require(bitmap.representation(using: .png, properties: [:]))
    try png.write(to: shotsDir.appendingPathComponent("a22-tabs.png"))
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.005)
    // The selected pill has `raised` behind it. The others have nothing.
    let scale = CGFloat(bitmap.pixelsWide) / size.width
    let left = (size.width - tabs.fittingWidth) / 2
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: left + first.minX + 7, y: size.height / 2), scale: scale), Theme.Color.raised))
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: left + second.minX + 7, y: size.height / 2), scale: scale), Theme.Color.bg))
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: left + first.minX + 1, y: 9), scale: scale), Theme.Color.bg), "the pill is round at its ends")
}

@MainActor @Test func a22_aClickSendsItsActionAndChangesNothing() throws {
    let bench = Bench(reference, selected: "c1")
    let tabs = bench.tabs
    #expect(press(tabs, ChatTabsID.tab("c2")) && press(tabs, ChatTabsID.tab("c1")) && press(tabs, ChatTabsID.add))
    #expect(bench.seen.actions == [.select("c2"), .select("c1"), .new])
    #expect(tabs.selectedID == "c1" && tabs.tabs == reference, "the owner selects")

    // The second click of a double click asks for a new title.
    bench.seen.actions = []
    let tab = try #require(find(tabs, ChatTabsID.tab("c3")))
    let double = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 2, pressure: 1))
    tab.mouseDown(with: double)
    #expect(bench.seen.actions == [.rename("c3")])
    #expect(tabs.selectedID == "c1" && tabs.tabs == reference)

    // The owner selects another tab and adds one.
    tabs.selectedID = "c2"
    tabs.tabs = reference + [ChatTab(id: "c4", title: "", dot: .working)]
    bench.layout()
    #expect(text(tabs, ChatTabsID.title("c4")) == "New chat" && bench.seen.actions == [.rename("c3")], "a setter sends nothing")
    #expect(abs(bench.frame(ChatTabsID.add).maxX - tabs.fittingWidth) <= 0.5 && strays(tabs).isEmpty)
    tabs.selectedID = nil
    tabs.tabs = []
    bench.layout()
    #expect(abs(tabs.fittingWidth - Look.tabAddButton) <= 0.5 && press(tabs, ChatTabsID.add), "no chat: only \"+\"")
}

@MainActor @Test func a22_theDotSaysWhatTheAgentDoes() throws {
    let all = [
        ChatTab(id: "a", title: "A", dot: .needsYou), ChatTab(id: "b", title: "B", dot: .working), ChatTab(id: "c", title: "C", dot: .error), ChatTab(id: "d", title: "D", dot: .unread),
        ChatTab(id: "e", title: "E", dot: .idle),
    ]
    let bench = Bench(all, selected: "e")
    let tabs = bench.tabs
    #expect(close(dotColor(tabs, "a"), Theme.Color.orange) && close(dotColor(tabs, "b"), Theme.Color.amber) && close(dotColor(tabs, "c"), Theme.Color.del) && close(dotColor(tabs, "d"), Theme.Color.blue))
    #expect(find(tabs, ChatTabsID.dot("e")) == nil)
    #expect(["a", "b", "c", "d"].map { find(tabs, ChatTabsID.dot($0))?.toolTip } == ["Needs you", "Working", "Error", "Unread"])
    // Only the working dot pulses, as the one of the rail.
    let pulse = try #require(find(tabs, ChatTabsID.dot("b"))?.layer?.animation(forKey: "pulse") as? CABasicAnimation)
    #expect(pulse.keyPath == "opacity" && pulse.autoreverses && pulse.duration == 0.8 && pulse.repeatCount == .infinity)
    #expect(["a", "c", "d"].allSatisfy { find(tabs, ChatTabsID.dot($0))?.layer?.animation(forKey: "pulse") == nil })

    // The agent of "b" is done, and the owner did not look yet.
    var next = all
    next[1].dot = .unread
    tabs.tabs = next
    bench.layout()
    #expect(close(dotColor(tabs, "b"), Theme.Color.blue) && find(tabs, ChatTabsID.dot("b"))?.layer?.animation(forKey: "pulse") == nil)
}

@MainActor @Test func a22_aLongTitleIsCutAndManyTabsScroll() throws {
    let long = ChatTab(id: "long", title: String(repeating: "A very long title of a chat ", count: 6), dot: .unread)
    let one = Bench([long], selected: "long")
    let title = try #require(find(one.tabs, ChatTabsID.title("long")) as? NSTextField)
    #expect(abs(title.frame.width - Look.tabTitleMaxWidth) <= 0.5 && title.lineBreakMode == .byTruncatingTail && title.stringValue == long.title)
    #expect(isCut(one.tabs, ChatTabsID.title("long")))
    #expect(abs(one.frame(ChatTabsID.tab("long")).width - (2 * Look.tabPaddingX + Look.tabTitleMaxWidth + Look.tabInnerGap + Look.tabDot)) <= 0.5)

    // Twelve tabs in 600 points: "+" stays, and the selected tab is on the screen.
    let many = (1...12).map { ChatTab(id: "t\($0)", title: "Chat number \($0)", dot: $0 == 12 ? .working : .idle) }
    let bench = Bench(many, selected: "t12", width: 600)
    let tabs = bench.tabs
    #expect(tabs.fittingWidth > 600)
    let add = bench.frame(ChatTabsID.add)
    #expect(abs(add.maxX - 600) <= 0.5 && abs(add.width - Look.tabAddButton) <= 0.5)
    let last = bench.frame(ChatTabsID.tab("t12"))
    #expect(last.minX >= -0.5 && last.maxX <= add.minX - Look.tabGap + 0.5, "\(last)")
    #expect(bench.frame(ChatTabsID.tab("t1")).maxX < 0.5, "the first tabs are scrolled out")
    #expect(strays(tabs).isEmpty, "\(strays(tabs))")

    tabs.selectedID = "t1"
    bench.layout(width: 600)
    let first = bench.frame(ChatTabsID.tab("t1"))
    #expect(first.minX >= -0.5 && first.maxX <= add.minX - Look.tabGap + 0.5, "\(first)")
    #expect(press(tabs, ChatTabsID.tab("t1")) && press(tabs, ChatTabsID.add))
    #expect(bench.seen.actions == [.select("t1"), .new])

    // With room for all, nothing is scrolled.
    bench.layout()
    #expect(abs(bench.frame(ChatTabsID.tab("t1")).minX) <= 0.5 && abs(bench.frame(ChatTabsID.add).maxX - tabs.fittingWidth) <= 0.5)
}
