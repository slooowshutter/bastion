import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of part 22, card A2204 (CONTRACTS-22.md section 2.3): the last ten of
// the web's twenty looks of the status bar. Each test keeps the bar's settings
// in defaults of its own and puts the theme and the Motion of the Mac back
// before it ends.

/// The ten looks of this card, in the web's order, with the web's heights in
/// Graphite (testing-ui/app/variants/statusbar/v11 to v20). Glass and Well
/// take the theme's gap; Unfold is a ribbon until the pointer comes.
private let a2204Looks: [(id: String, height: CGFloat)] = [
    ("timing", 30), ("glass", 44), ("pulse", 28), ("breadcrumb", 28), ("sentence", 30), ("icons", 30), ("mood", 26), ("menubar", 28), ("unfold", 8),
    ("well", 38),
]

/// "Calm", the default, with every item given a value: the web's sample.
private let a2204Calm: [StatusBarItem.ID] = [.host, .branch, .checks, .servers, .needsYou, .cursor, .model, .usage, .update, .notifications]

/// The web's sample (`items.tsx` on the workspace "Standings tie-break"):
/// every item of the catalog with its words, its detail and its tone. The
/// items with a menu on the web have one; the others a click.
@MainActor
private func a2204Sample(clicks: A2204Clicks = A2204Clicks()) -> [StatusBarItem] {
    func menu(_ title: String) -> StatusBarMenu {
        StatusBarMenu(title: title, rows: [StatusBarMenu.Row(id: "one", text: "One", detail: "A row", tone: .ok, run: {})])
    }
    let click: @MainActor (NSView) -> Void = { _ in clicks.count += 1 }
    return [
        StatusBarItem(.host, text: "Home Mac", detail: "18 ms", tooltip: "Runs on Home Mac, over Tailscale, 18 ms", tone: .ok, menu: menu("Macs")),
        StatusBarItem(.branch, text: "bern/standings-tie-break", detail: "2 to push", tooltip: "On bern/standings-tie-break, 2 commits not pushed yet", click: click),
        StatusBarItem(.changes, text: "+26 \u{2212}2", detail: "3 files", tooltip: "26 lines added and 2 removed, in 3 files", click: click),
        StatusBarItem(
            .checks, text: "3 of 4", detail: "iOS simulator build, 4m", tooltip: "Checks: 3 of 4 passed, iOS simulator build running", tone: .busy, click: click),
        StatusBarItem(.stage, text: "In progress", detail: "next: answer the agent", tooltip: "In progress, next: answer the agent"),
        StatusBarItem(
            .servers, text: "2 running", detail: ":41020, Chrome", tooltip: "2 servers and browsers run in this workspace", tone: .ok,
            menu: menu("Running in this workspace")),
        StatusBarItem(.terminals, text: "2 terminals", detail: "tests running", tooltip: "2 terminals, tests running a command", tone: .busy, click: click),
        StatusBarItem(.needsYou, text: "1 needs you", detail: "Standings tie-break", tooltip: "Waiting for you: Standings tie-break", tone: .warn, menu: menu("Waiting for you")),
        StatusBarItem(.working, text: "2 working", detail: "Conductor IDE rebuild", tooltip: "Working: Conductor IDE rebuild and Voice agent", tone: .busy, menu: menu("At work")),
        StatusBarItem(.retry, text: "Retrying 3 of 10", detail: "Anthropic is overloaded", tooltip: "Retries: Anthropic is overloaded", tone: .warn, click: click),
        StatusBarItem(.cursor, text: "Ln 15, Col 22", detail: "score-fight.ts", tooltip: "Line 15, column 22 of score-fight.ts", click: click),
        StatusBarItem(.indent, text: "Spaces: 4", tooltip: "Indented with 4 spaces", click: click),
        StatusBarItem(.encoding, text: "UTF-8", detail: "LF", tooltip: "UTF-8, lines end with LF"),
        StatusBarItem(.language, text: "TypeScript", tooltip: "TypeScript"),
        StatusBarItem(.model, text: "Opus 5.5", detail: "Extra high", tooltip: "Opus 5.5 with extra high effort, for the chat in front", menu: menu("Model of this chat")),
        StatusBarItem(.context, text: "29%", detail: "58k of 200k", tooltip: "The context of this chat holds 58k of 200k tokens"),
        StatusBarItem(.usage, text: "21%", detail: "5-hour window", tooltip: "Account b: 21% of the 5-hour window", menu: menu("Claude account b")),
        StatusBarItem(.fable, text: "40%", detail: "Fable this week", tooltip: "Account b: 40% of the weekly Fable limit", click: click),
        StatusBarItem(.reset, text: "4:10 AM", detail: "next reset", tooltip: "The 5-hour window starts again at 4:10 AM"),
        StatusBarItem(.cost, text: "$263", detail: "this week", tooltip: "This workspace used $263 this week, at API prices", click: click),
        StatusBarItem(.update, text: "Restart to update", detail: "0.5.1", tooltip: "Bastion 0.5.1 is ready", tone: .accent, menu: menu("Bastion 0.5.1 is ready")),
        StatusBarItem(.notifications, text: "3", detail: "new", tooltip: "3 notifications", tone: .accent, menu: menu("Notifications")),
    ]
}

/// The clicks of the sample's items that run an action.
@MainActor
private final class A2204Clicks {
    var count = 0
}

/// The bottom of a window, as the web's pictures crop it: the lower edges of
/// three panels (the side, the work, the tools), then the bar along the
/// bottom at its look's height, as the dock lays it out.
@MainActor
private final class A2204Root: NSView {
    /// The room of the panels above the bar.
    static let panels: CGFloat = 44

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        for case let bar as StatusBarView in subviews {
            bar.frame = CGRect(x: 0, y: bounds.height - bar.height, width: bounds.width, height: bar.height)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let tokens = Theme.style
        tokens.window.color().setFill()
        bounds.fill()
        let gap = CGFloat(tokens.gap)
        let radius = CGFloat(tokens.panelRadius)
        let bottom = Self.panels - max(gap, 1)
        let inner = bounds.width - 4 * gap
        let side = (inner * 0.22).rounded()
        let tools = (inner * 0.3).rounded()
        let frames = [
            (CGRect(x: gap, y: -radius, width: side, height: bottom + radius), tokens.frame),
            (CGRect(x: 2 * gap + side, y: -radius, width: inner - side - tools, height: bottom + radius), tokens.work),
            (CGRect(x: bounds.width - gap - tools, y: -radius, width: tools, height: bottom + radius), tokens.frame),
        ]
        for (frame, color) in frames {
            color.color().setFill()
            NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius).fill()
        }
    }
}

/// A bar in a look, on settings of its own, in a window that is never on
/// the screen, at the bottom of `A2204Root`. Unfold is opened when `open`.
@MainActor
private final class A2204Rig {
    let suite = "a2204-\(UUID().uuidString)"
    let settings: StatusBarSettings
    let source: StatusBarSample
    let root = A2204Root()
    let bar: StatusBarView
    let window: NSWindow
    let clicks: A2204Clicks
    private let reduces = Motion.systemReduces

    init(look: String, theme: String = "graphite", width: CGFloat = 1600, preset: Int = 0, items: [StatusBarItem]? = nil, open: Bool = false) throws {
        Theme.style = StyleTokens.of(theme)
        settings = StatusBarSettings(defaults: try #require(UserDefaults(suiteName: suite)))
        settings.style = look
        settings.apply(StatusBarCatalog.presets[preset])
        let clicks = A2204Clicks()
        self.clicks = clicks
        source = StatusBarSample(items: items ?? a2204Sample(clicks: clicks), settings: settings)
        bar = StatusBarView(source: source)
        root.addSubview(bar)
        window = host(root, size: NSSize(width: width, height: A2204Root.panels + 44))
        if open {
            // The pointer comes over the bar: it opens at once.
            Motion.systemReduces = { true }
            bar.mouseEntered(with: try a2204Event())
        }
        root.layoutSubtreeIfNeeded()
    }

    func finish() {
        bar.shownMenu?.close(animated: false)
        window.close()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        Motion.systemReduces = reduces
        Theme.style = Theme.defaultStyle
    }

    func view(_ id: StatusBarItem.ID) throws -> StatusBarItemView {
        try #require(bar.shown.first { $0.item.id == id }, "\(id)")
    }

    /// The middle of the item `id`, in the root.
    func middle(of id: StatusBarItem.ID) throws -> CGPoint {
        let frame = try view(id).convert(try view(id).bounds, to: root)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    /// The view the window gives a click at `point` of the root.
    func hit(_ point: CGPoint) -> NSView? {
        window.contentView?.superview?.hitTest(root.convert(point, to: nil))
    }

    /// A right click at `point` of the root, as the window gives it.
    func rightClick(at point: CGPoint) throws {
        let event = try #require(
            NSEvent.mouseEvent(
                with: .rightMouseDown, location: root.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        try #require(hit(point)).rightMouseDown(with: event)
    }

    /// The bottom of the window with the bar.
    func picture() throws -> Data {
        try Snapshotter.png(of: root, size: NSSize(width: root.bounds.width, height: A2204Root.panels + bar.height))
    }

    /// The bar alone.
    func barPicture() throws -> Data {
        try Snapshotter.png(of: bar, size: bar.bounds.size)
    }
}

/// An event for the pointer's coming and going.
@MainActor
private func a2204Event() throws -> NSEvent {
    try #require(
        NSEvent.mouseEvent(
            with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
}

/// True when `color` is `rgb` within `tolerance` on each channel, in sRGB.
private func a2204Near(_ color: NSColor?, _ rgb: RGB, _ tolerance: CGFloat = 0.02) -> Bool {
    guard let srgb = color?.usingColorSpace(.sRGB) else { return false }
    let want = rgb.color()
    return abs(srgb.redComponent - want.redComponent) <= tolerance && abs(srgb.greenComponent - want.greenComponent) <= tolerance
        && abs(srgb.blueComponent - want.blueComponent) <= tolerance
}

@MainActor @Test func a2204_theTwentyLooksAreTheWebsAndTheLastTenHaveTheirNamesNotesAndHeights() throws {
    #expect(
        StatusBarLooks.all.map(\.style.id) == [
            "classic", "quiet", "hairline", "islands", "powerline", "meters", "rings", "tmux", "chips", "instrument", "timing", "glass", "pulse",
            "breadcrumb", "sentence", "icons", "mood", "menubar", "unfold", "well",
        ])
    let mine = StatusBarLooks.all.suffix(10)
    #expect(mine.map(\.style.id) == a2204Looks.map(\.id))
    #expect(mine.map(\.style.name) == ["Timing", "Glass", "Pulse", "Breadcrumb", "Sentence", "Icons", "Mood", "Menu bar", "Unfold", "Well"])
    #expect(
        mine.map(\.style.note) == [
            "The timing screen of a pit wall", "A floating sheet of frosted glass", "A line on top that runs while agents work",
            "The left side reads as one path", "The state of things, written in words", "Only icons and numbers, words on hover",
            "The bar takes the color of what matters most", "As the menu bar of the Mac", "Thin until the pointer comes, then it opens",
            "Sunk into the window, with the corners of the panels",
        ])
    for (id, height) in a2204Looks {
        let rig = try A2204Rig(look: id)
        defer { rig.finish() }
        #expect(rig.bar.look.style.id == id)
        #expect(rig.bar.height == height, "\(id)")
        #expect(rig.bar.frame == CGRect(x: 0, y: rig.root.bounds.height - height, width: 1600, height: height), "\(id)")
    }
    // In a flush theme (no gap, square corners), Glass keeps 6 round its sheet and Well lies flush.
    for (id, height) in [("glass", 42), ("well", 30), ("timing", 30)] as [(String, CGFloat)] {
        let rig = try A2204Rig(look: id, theme: "notion")
        defer { rig.finish() }
        #expect(rig.bar.height == height, "\(id)")
    }
    // Opened, Unfold is a full bar of 30.
    let rig = try A2204Rig(look: "unfold", open: true)
    defer { rig.finish() }
    #expect(rig.bar.height == 30 && rig.bar.frame.height == 30)
}

@MainActor @Test func a2204_everyLookDrawsTheItemsTurnedOnInTheirOrderOnTheirSide() throws {
    for (id, _) in a2204Looks {
        let rig = try A2204Rig(look: id, open: true)
        defer { rig.finish() }
        let bar = rig.bar
        // The items of "Calm", every one whole, and nothing else.
        #expect(Set(bar.shown.map(\.item.id)) == Set(a2204Calm), "\(id)")
        let frames = bar.shown.map { (id: $0.item.id, frame: $0.convert($0.bounds, to: bar), view: $0) }.sorted { $0.frame.minX < $1.frame.minX }
        // In the catalog's order from the left edge; Mood's lead (the one that waits) leaves its side for the left edge.
        let order = id == "mood" ? [.needsYou] + a2204Calm.filter { $0 != .needsYou } : a2204Calm
        #expect(frames.map(\.id) == order, "\(id)")
        let lefts = frames.filter { $0.id.side == .left && !$0.view.isEdge }
        let rights = frames.filter { $0.id.side == .right && !$0.view.isEdge }
        #expect((lefts.map(\.frame.maxX).max() ?? 0) < (rights.map(\.frame.minX).min() ?? 0), "\(id)")
        #expect((frames.first?.frame.minX ?? 99) <= 16 && (rights.last?.frame.maxX ?? 0) >= bar.bounds.width - 16, "\(id)")
        for (item, frame, view) in frames {
            #expect(!view.isHidden && frame.width == view.naturalWidth, "\(id) \(item)")
            #expect(frame.minY >= 0 && frame.maxY <= bar.bounds.height, "\(id) \(item)")
            // Icons draws no words for the Mac, the branch, the model and the update: their icon and their tooltip say them.
            let wordless = id == "icons" && [.host, .branch, .model, .update].contains(item)
            #expect(view.text.string.isEmpty == wordless, "\(id) \(item)")
            #expect(view.toolTip == view.item.tooltip, "\(id) \(item)")
        }
        // No two overlap.
        for (before, after) in zip(frames, frames.dropFirst()) {
            #expect(before.frame.maxX <= after.frame.minX, "\(id) \(before.id) \(after.id)")
        }
    }
}

@MainActor @Test func a2204_eachLookDrawsItsOwnBarFromTheTheme() throws {
    for theme in ["graphite", "sandstone"] {
        let tokens = StyleTokens.of(theme)
        let black = RGB(red: 0, green: 0, blue: 0)
        // At the bottom of the bar, between the two sides.
        let grounds: [String: RGB] = [
            "timing": RGB(red: 0x0b, green: 0x0b, blue: 0x0c), "glass": tokens.window, "pulse": tokens.window, "breadcrumb": tokens.window,
            "sentence": tokens.window, "icons": tokens.window, "mood": RGB.mix(RGB(red: 0xf2, green: 0xa6, blue: 0x5a), tokens.window, 0.2),
            "menubar": RGB.mix(tokens.raised, tokens.window, 0.7), "unfold": tokens.window, "well": tokens.window,
        ]
        for (id, _) in a2204Looks {
            let rig = try A2204Rig(look: id, theme: theme)
            defer { rig.finish() }
            let bar = rig.bar
            let png = try rig.barPicture()
            let middle = CGPoint(x: (bar.left.frame.maxX + bar.right.frame.minX) / 2, y: bar.bounds.height - 2)
            #expect(a2204Near(Snapshotter.color(in: png, at: middle), try #require(grounds[id])), "\(theme) \(id)")
            // Where a side gives way it fades into the bar as the look draws it.
            let inner = CGPoint(x: bar.left.frame.maxX - 0.25, y: bar.bounds.height - 2)
            #expect(a2204Near(Snapshotter.color(in: png, at: inner), try #require(grounds[id])), "\(theme) \(id)")
        }
        // Glass: a sheet of the raised color at 72 to 52 percent over the window, 4 under the top, the gap round it.
        do {
            let rig = try A2204Rig(look: "glass", theme: theme)
            defer { rig.finish() }
            let png = try rig.barPicture()
            let x = (rig.bar.left.frame.maxX + rig.bar.right.frame.minX) / 2
            #expect(GlassBar.sheet(in: rig.bar.bounds, tokens) == CGRect(x: 8, y: 4, width: 1584, height: 32))
            #expect(rig.bar.left.frame.minX == 12 && rig.bar.left.frame.minY == 4 && rig.bar.left.frame.height == 32)
            #expect(a2204Near(Snapshotter.color(in: png, at: CGPoint(x: x, y: 20)), RGB.mix(tokens.raised, tokens.window, 0.62), 0.03), "\(theme)")
            #expect(a2204Near(Snapshotter.color(in: png, at: CGPoint(x: 4, y: 20)), tokens.window), "\(theme)")
        }
        // Well: a tray of the window at 65 percent over black, the gap at its sides and under it.
        do {
            let rig = try A2204Rig(look: "well", theme: theme)
            defer { rig.finish() }
            let png = try rig.barPicture()
            let x = (rig.bar.left.frame.maxX + rig.bar.right.frame.minX) / 2
            #expect(WellBar.tray(in: rig.bar.bounds, tokens) == CGRect(x: 8, y: 0, width: 1584, height: 30))
            #expect(a2204Near(Snapshotter.color(in: png, at: CGPoint(x: x, y: 20)), RGB.mix(tokens.window, black, 0.65)), "\(theme)")
            #expect(a2204Near(Snapshotter.color(in: png, at: CGPoint(x: 4, y: 20)), tokens.window), "\(theme)")
        }
    }
    // The looks with the theme's line above draw it there.
    Theme.style = StyleTokens.of("graphite")
    defer { Theme.style = Theme.defaultStyle }
    let tokens = Theme.style
    for id in ["breadcrumb", "icons", "pulse"] {
        // Pulse with no agent at work: its line rests as the hairline.
        let rig = try A2204Rig(look: id, items: a2204Sample().map { item in
            var item = item
            if item.tone == .busy { item.tone = .plain }
            return item
        })
        defer { rig.finish() }
        let png = try rig.barPicture()
        let x = (rig.bar.left.frame.maxX + rig.bar.right.frame.minX) / 2
        #expect(a2204Near(Snapshotter.color(in: png, at: CGPoint(x: x, y: 0.25)), RGB.mix(tokens.line, tokens.window, tokens.lineAlpha)), "\(id)")
    }
}

@MainActor @Test func a2204_aClickOpensAnItemsMenuAndARightClickTheBarsInEveryLook() throws {
    for (id, _) in a2204Looks {
        let rig = try A2204Rig(look: id, open: true)
        defer { rig.finish() }
        let pointer = A905Pointer(window: rig.window)
        // A click on the Mac opens its menu above it; a second click closes it.
        try pointer.click(at: try rig.middle(of: .host), in: rig.root)
        #expect(rig.bar.shownMenu?.kind == .item(.host), "\(id)")
        #expect(try rig.view(.host).isOpen, "\(id)")
        try pointer.click(at: try rig.middle(of: .host), in: rig.root)
        #expect(rig.bar.shownMenu == nil, "\(id)")
        // The menu of the right edge's item, of the item Mood leads with, and an item's action.
        try pointer.click(at: try rig.middle(of: .notifications), in: rig.root)
        #expect(rig.bar.shownMenu?.kind == .item(.notifications), "\(id)")
        try pointer.click(at: try rig.middle(of: .needsYou), in: rig.root)
        #expect(rig.bar.shownMenu?.kind == .item(.needsYou), "\(id)")
        try pointer.click(at: try rig.middle(of: .branch), in: rig.root)
        #expect(rig.clicks.count == 1 && rig.bar.shownMenu == nil, "\(id)")
        // A right click on an item, or between the sides, opens the bar's menu at the pointer.
        try rig.rightClick(at: try rig.middle(of: .model))
        #expect(rig.bar.shownMenu?.kind == .context(try rig.middle(of: .model)), "\(id)")
        let between = CGPoint(x: 800, y: rig.root.bounds.height - rig.bar.height / 2)
        try rig.rightClick(at: between)
        #expect(rig.bar.shownMenu?.kind == .context(between), "\(id)")
    }
}

@MainActor @Test func a2204_aChangeOfLookInSettingsRedrawsTheBarAtOnce() throws {
    let rig = try A2204Rig(look: "classic")
    defer { rig.finish() }
    let bar = rig.bar
    let host = try rig.view(.host)
    for (id, height) in a2204Looks + [("classic", 24)] {
        let before = bar.height
        rig.settings.style = id
        // The bar takes the look at once, and asks the window for its height.
        #expect(bar.look.style.id == id && bar.shown.allSatisfy { $0.look.style.id == id }, "\(id)")
        #expect(rig.root.needsLayout || before == height, "\(id)")
        rig.root.layoutSubtreeIfNeeded()
        #expect(bar.frame.height == height && bar.frame.maxY == rig.root.bounds.height, "\(id)")
        // The same views, so an item under the pointer keeps its state; Mood puts the one that waits at the left edge.
        #expect(try rig.view(.host) === host, "\(id)")
        #expect(bar.edge?.item.id == (id == "mood" ? .needsYou : id == "classic" ? .host : nil), "\(id)")
    }
    // The page's menu lists the twenty looks with their notes; a pick of one of this card's changes the bar.
    let pick = StatusBarStyleMenu(chosen: rig.settings.style, tokens: Theme.style) { rig.settings.style = $0 }
    #expect(pick.menu.items.count == 20)
    #expect(pick.menu.items.suffix(10).map(\.toolTip) == StatusBarLooks.all.suffix(10).map(\.style.note))
    pick.menu.performActionForItem(at: 18)
    #expect(bar.look.style.id == "unfold" && rig.settings.defaults.string(forKey: "statusBar.style") == "unfold")
}

@MainActor @Test func a2204_glassFloatsInsideItsBarAndThePanelsAboveKeepTheirClicks() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let suite = "a2204-\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let settings = StatusBarSettings(defaults: try #require(UserDefaults(suiteName: suite)))
    settings.style = "glass"
    scene.controller.statusBar = StatusBarSample(items: a2204Sample(), settings: settings)
    scene.root.layoutSubtreeIfNeeded()
    let root = scene.controller.root
    let bar = try #require(root.statusBar)
    #expect(bar.look.style.id == "glass")
    // The dock ends where the bar starts: the sheet and its shadow stay in the bar's 44.
    #expect(bar.frame == CGRect(x: 0, y: root.bounds.height - 44, width: root.bounds.width, height: 44))
    #expect(scene.dock.frame.maxY == bar.frame.minY)
    // A click a point above the bar reaches the panels; one in the room above the sheet is the bar's, and opens nothing.
    let window = try #require(root.window?.contentView?.superview)
    func hit(_ point: CGPoint) -> NSView? { window.hitTest(root.convert(point, to: nil)) }
    let above = try #require(hit(CGPoint(x: 400, y: bar.frame.minY - 1)))
    #expect(above.isDescendant(of: scene.dock))
    #expect(hit(CGPoint(x: 400, y: bar.frame.minY + 1)) === bar)
    // The items stand in the sheet.
    for view in bar.shown {
        let frame = view.convert(view.bounds, to: bar)
        #expect(frame.minY >= 4 && frame.maxY <= 36, "\(view.item.id)")
    }
}

@MainActor @Test func a2204_moodLeadsWithWhatMattersMostAndTakesItsColor() throws {
    let tokens = StyleTokens.of("graphite")
    var items = a2204Sample()
    // Waits before works: the Mac's checks are at work, but the one that needs you leads.
    #expect(MoodBar.lead(items)?.id == .needsYou)
    let rig = try A2204Rig(look: "mood")
    defer { rig.finish() }
    #expect(rig.bar.edge?.item.id == .needsYou && rig.bar.edge?.frame.minX == 0)
    #expect(!rig.bar.right.items.contains { $0.item.id == .needsYou })
    #expect(rig.bar.left.items.first?.item.id == .host)
    // Its block in its color, the dark words on it; the bar in a wash of it, its top line too.
    let png = try rig.barPicture()
    let lead = try rig.view(.needsYou)
    #expect(a2204Near(Snapshotter.color(in: png, at: CGPoint(x: 2, y: 13)), RGB(red: 0xf2, green: 0xa6, blue: 0x5a)))
    #expect(lead.text.string == "1 needs you")
    #expect(a2204Near(Snapshotter.color(in: png, at: CGPoint(x: lead.frame.maxX + 2, y: 13)), RGB.mix(RGB(red: 0xf2, green: 0xa6, blue: 0x5a), tokens.window, 0.2)))
    // Something failed: it leads, wherever it is.
    items[3].tone = .error
    rig.source.items = items
    #expect(rig.bar.edge?.item.id == .checks)
    #expect(rig.bar.right.items.first?.item.id == .needsYou)
    // Nothing to say: no lead, the window's own color.
    for index in items.indices where items[index].speaks { items[index].tone = .plain }
    rig.source.items = items
    #expect(rig.bar.edge == nil && MoodBar.lead(items) == nil)
    rig.root.layoutSubtreeIfNeeded()
    let calm = try rig.barPicture()
    #expect(a2204Near(Snapshotter.color(in: calm, at: CGPoint(x: (rig.bar.left.frame.maxX + rig.bar.right.frame.minX) / 2, y: 13)), tokens.window))
}

@MainActor @Test func a2204_lessMotionStillsWhatMoves() async throws {
    let rig = try A2204Rig(look: "unfold")
    defer { rig.finish() }
    let bar = rig.bar
    let event = try a2204Event()

    // With motion, Unfold opens over 180 ms and folds back as the pointer leaves.
    Motion.systemReduces = { false }
    try #require(Motion.moves)
    #expect(bar.height == 8)
    bar.mouseEntered(with: event)
    #expect(bar.height < 30)
    try await waitUntil("the bar opens", seconds: 5) { bar.height == 30 }
    rig.root.layoutSubtreeIfNeeded()
    #expect(bar.frame.height == 30)
    bar.mouseExited(with: event)
    try await waitUntil("the bar folds", seconds: 5) { bar.height == 8 }
    // An open menu keeps it open after the pointer leaves.
    #expect(bar.openMenu(of: .model, animated: false))
    try await waitUntil("the bar opens for the menu", seconds: 5) { bar.height == 30 }
    bar.shownMenu?.close(animated: false)
    try await waitUntil("the bar folds after the menu", seconds: 5) { bar.height == 8 }

    // With less motion it is open the moment the pointer comes, and folded the moment it goes.
    Motion.systemReduces = { true }
    try #require(!Motion.moves)
    bar.mouseEntered(with: event)
    #expect(bar.height == 30 && bar.context.still)
    bar.mouseExited(with: event)
    #expect(bar.height == 8)

    // Pulse runs only while an agent works, and not with less motion.
    let pulse = PulseBar()
    var context = StatusBarContext(tokens: Theme.style, busy: true)
    #expect(pulse.moves(context))
    context.still = true
    #expect(!pulse.moves(context))
    context = StatusBarContext(tokens: Theme.style)
    #expect(!pulse.moves(context))
    // No other look of this card moves on its own.
    context.busy = true
    #expect(StatusBarLooks.all.suffix(10).filter { $0.moves(context) }.map(\.style.id) == ["pulse"])
}

@MainActor @Test func a2204_pulsesLineRunsAlongTheTopWhileAgentsWork() throws {
    let bounds = CGRect(x: 0, y: 0, width: 1000, height: 28)
    // 40 percent of the bar wide, from wholly left of it to past its right edge, 2 high.
    let start = PulseBar.run(in: bounds, at: 0, still: false)
    #expect(abs(start.frame.minX + 400) < 0.01 && start.frame.size == CGSize(width: 400, height: 2) && start.frame.minY == 0 && start.alpha == 1)
    let end = PulseBar.run(in: bounds, at: 2.4 - 1e-9, still: false)
    #expect(abs(end.frame.minX - 1000) < 0.01)
    let middle = PulseBar.run(in: bounds, at: 1.2, still: false)
    #expect(middle.frame.minX > -400 && middle.frame.minX < 1000)
    // Again and again.
    #expect(abs(PulseBar.run(in: bounds, at: 2.4 + 1.2, still: false).frame.minX - middle.frame.minX) < 0.01)
    // With less motion: across the whole bar, at half strength.
    let still = PulseBar.run(in: bounds, at: 1.2, still: true)
    #expect(still.frame == CGRect(x: 0, y: 0, width: 1000, height: 2) && still.alpha == 0.5)

    // In the bar: the items stand below the line; with less motion the line is lit in the accent over the hairline.
    let rig = try A2204Rig(look: "pulse")
    defer { rig.finish() }
    Motion.systemReduces = { true }
    rig.bar.tick()
    #expect(rig.bar.context.busy && rig.bar.context.still)
    #expect(rig.bar.left.frame.minY == 2 && rig.bar.left.frame.height == 24)
    let tokens = Theme.style
    let png = try rig.barPicture()
    let hairline = RGB.mix(tokens.line, tokens.window, tokens.lineAlpha)
    let lit = Snapshotter.color(in: png, at: CGPoint(x: 1600 * 0.45, y: 1.5))
    #expect(a2204Near(lit, RGB.mix(tokens.accent, tokens.window, 0.5), 0.03))
    #expect(!a2204Near(lit, hairline, 0.03))
    // Nobody at work: the hairline alone.
    var items = a2204Sample()
    for index in items.indices where items[index].tone == .busy { items[index].tone = .plain }
    rig.source.items = items
    #expect(!rig.bar.context.busy)
    let quiet = try rig.barPicture()
    #expect(a2204Near(Snapshotter.color(in: quiet, at: CGPoint(x: 1600 * 0.45, y: 1.5)), tokens.window))
    #expect(a2204Near(Snapshotter.color(in: quiet, at: CGPoint(x: 1600 * 0.45, y: 0.25)), hairline))
}

@MainActor @Test func a2204_breadcrumbSentenceIconsAndMenuBarDrawTheirOwnWords() throws {
    // Breadcrumb: the left side is one path, a chevron's room between two steps; what each step is about after it.
    do {
        let rig = try A2204Rig(look: "breadcrumb")
        defer { rig.finish() }
        let steps = rig.bar.left.items
        #expect(steps.map(\.item.id) == [.host, .branch, .checks, .servers])
        for (before, after) in zip(steps, steps.dropFirst()) { #expect(after.frame.minX - before.frame.maxX == 14) }
        let facts = rig.bar.right.items
        for (before, after) in zip(facts, facts.dropFirst()) { #expect(after.frame.minX == before.frame.maxX) }
        let host = try rig.view(.host)
        let branch = try rig.view(.branch)
        let words = StatusBarParts.font(Theme.style, 12)
        func width(_ text: String, _ font: NSFont) -> CGFloat { ceil(NSAttributedString(string: text, attributes: [.font: font]).size().width) }
        // The branch: its words and "2 to push" after them; the Mac its icon and its name at weight 500 only.
        #expect(branch.naturalWidth == 6 + width("bern/standings-tie-break", words) + 6 + width("2 to push", words) + 6)
        let icon = StatusBarPart.icon(.host, box: 13, stroke: 1.7, color: Theme.style.text.color()).width
        #expect(host.naturalWidth == 6 + icon + 6 + width("Home Mac", StatusBarParts.font(Theme.style, 12, .medium)) + 6)
    }
    // Sentence: each phrase in its words, with a comma between and a full stop at the end of each side; the comma is no click.
    do {
        let rig = try A2204Rig(look: "sentence")
        defer { rig.finish() }
        #expect(SentenceBar.phrase(try rig.view(.host).item) == ("On ", "Home Mac", ""))
        #expect(SentenceBar.phrase(try rig.view(.branch).item) == ("", "bern/standings-tie-break", ", 2 to push"))
        #expect(SentenceBar.phrase(try rig.view(.checks).item) == ("", "3 of 4", " checks passed"))
        #expect(SentenceBar.phrase(try rig.view(.model).item) == ("", "Opus 5.5", ", extra high"))
        #expect(SentenceBar.phrase(try rig.view(.usage).item) == ("", "21%", " of 5 hours"))
        #expect(SentenceBar.phrase(try rig.view(.notifications).item) == ("", "3", " new"))
        #expect(SentenceBar.phrase(try rig.view(.servers).item) == ("", "2 running", ""))
        var warned = try rig.view(.servers).item
        warned.tone = .warn
        #expect(SentenceBar.phrase(warned) == ("", "2 running", ", :41020, Chrome"))
        let values = rig.bar.shown.map(\.text.string)
        #expect(values == ["Home Mac", "bern/standings-tie-break", "3 of 4", "2 running", "1 needs you", "Ln 15, Col 22", "Opus 5.5", "21%", "Restart to update", "3"])
        // The first phrase's words start 12 from the bar's edge, the last's full stop ends 12 from the other.
        let host = try rig.view(.host)
        #expect(host.convert(host.textRect, to: rig.bar).minX > 12 && host.frame.minX + rig.bar.left.frame.minX == 9)
        let last = try rig.view(.notifications)
        #expect(abs(last.convert(last.bounds, to: rig.bar).maxX - (1600 - 12)) <= 3)
        // The phrase's own room takes the click; past its words, the comma's, not.
        let checks = try rig.view(.checks)
        let frame = checks.convert(checks.bounds, to: rig.root)
        #expect(rig.hit(CGPoint(x: frame.minX + 1, y: frame.midY)) === checks)
        #expect(rig.hit(CGPoint(x: frame.maxX - 1, y: frame.midY)) !== checks)
    }
    // Icons: an icon and a number, at least 28 wide; the update and the branch the icon alone.
    do {
        let rig = try A2204Rig(look: "icons")
        defer { rig.finish() }
        #expect(rig.bar.shown.map(\.text.string) == ["", "", "3/4", "2", "1", "15:22", "", "21%", "", "3"])
        #expect(rig.bar.shown.allSatisfy { $0.naturalWidth >= 28 })
        #expect(IconsBar.number(try rig.view(.update).item) == nil)
    }
    // Menu bar: the Mac's name in bold, the 5-hour window as a battery, red when less than 15 percent is left.
    do {
        let rig = try A2204Rig(look: "menubar")
        defer { rig.finish() }
        let host = try rig.view(.host)
        let font = try #require(host.text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        #expect(font.fontDescriptor.symbolicTraits.contains(.bold))
        let branch = try #require(try rig.view(.branch).text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        #expect(!branch.fontDescriptor.symbolicTraits.contains(.bold))
        let png = try rig.barPicture()
        let usage = try rig.view(.usage)
        let frame = usage.convert(usage.bounds, to: rig.bar)
        // The charge, 79 percent of 17 from 2 inside the case: the text color.
        let charge = Snapshotter.color(in: png, at: CGPoint(x: frame.minX + 8 + 2 + 6, y: frame.midY))
        #expect(a2204Near(charge, Theme.style.text, 0.04))
        var items = a2204Sample()
        items[16].text = "90%"
        rig.source.items = items
        rig.root.layoutSubtreeIfNeeded()
        let low = try rig.barPicture()
        let red = Snapshotter.color(in: low, at: CGPoint(x: frame.minX + 8 + 2 + 0.75, y: frame.midY))
        #expect(a2204Near(red, StatusBarLook.tone(.error, Theme.style), 0.04))
    }
}

@MainActor @Test func a2204_glassAndWellFollowTheThemesGapAtOnce() throws {
    for id in ["glass", "well"] {
        let rig = try A2204Rig(look: id)
        defer { rig.finish() }
        #expect(rig.bar.height == (id == "glass" ? 44 : 38))
        // A flush theme: the bar asks the window for its new height.
        Theme.style = StyleTokens.of("notion")
        rig.bar.applyColors()
        #expect(rig.root.needsLayout)
        rig.root.layoutSubtreeIfNeeded()
        #expect(rig.bar.frame.height == (id == "glass" ? 42 : 30) && rig.bar.frame.maxY == rig.root.bounds.height, "\(id)")
    }
}

/// A row of a picture: the bottom of a window in a theme, the bar in a look,
/// with the branch under the pointer and the model's menu open when `lit`.
@MainActor
private func a2204Row(_ look: String, theme: String, lit: Bool, preset: Int = 0, items: [StatusBarItem]? = nil) throws -> NSBitmapImageRep {
    let rig = try A2204Rig(look: look, theme: theme, preset: preset, items: items, open: lit)
    defer { rig.finish() }
    // The pictures show each state whole: nothing on its way.
    Motion.systemReduces = { true }
    rig.bar.tick()
    if lit {
        try rig.view(.branch).mouseEntered(with: try a2204Event())
        if let model = rig.bar.shown.first(where: { $0.item.id == .model }) { model.isOpen = true }
    }
    rig.root.layoutSubtreeIfNeeded()
    return try #require(NSBitmapImageRep(data: try rig.picture()))
}

/// Pulse while an agent works, the line on its way near the middle.
@MainActor
private func a2204Running(theme: String) async throws -> NSBitmapImageRep {
    let rig = try A2204Rig(look: "pulse", theme: theme)
    defer { rig.finish() }
    Motion.systemReduces = { false }
    rig.bar.tick()
    let bounds = rig.bar.bounds
    try await waitUntil("the line is near the middle", seconds: 10, every: .milliseconds(1)) {
        let frame = PulseBar.run(in: bounds, at: CACurrentMediaTime(), still: false).frame
        return abs(frame.midX - bounds.midX) < bounds.width * 0.04
    }
    // Other tests may have run during the wait: the theme and the Motion of this one again, then the picture at once.
    Theme.style = StyleTokens.of(theme)
    Motion.systemReduces = { false }
    rig.bar.applyColors()
    rig.bar.tick()
    return try #require(NSBitmapImageRep(data: try rig.picture()))
}

/// The rows one under the other in `a2204-<look>.png`.
@MainActor
private func a2204Write(_ rows: [NSBitmapImageRep], _ name: String) throws {
    let width = rows.map(\.pixelsWide).max() ?? 0
    let height = rows.reduce(0) { $0 + $1.pixelsHigh }
    let picture = try #require(
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let context = try #require(NSGraphicsContext(bitmapImageRep: picture))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    var top = height
    for row in rows {
        top -= row.pixelsHigh
        row.draw(in: CGRect(x: 0, y: top, width: row.pixelsWide, height: row.pixelsHigh))
    }
    NSGraphicsContext.restoreGraphicsState()
    let png = try #require(picture.representation(using: .png, properties: [:]))
    try png.write(to: shotsDir.appendingPathComponent("a2204-\(name).png"))
}

@MainActor @Test(arguments: a2204Looks.map(\.id))
func a2204_picturesOfEachLookInGraphiteAndSandstone(_ look: String) async throws {
    // Graphite: at rest, then the branch under the pointer and the model's menu open, then the set "Code"
    // (the diff, the terminals, the file); Sandstone, the light accent: at rest, then the same pointer;
    // Notion, the flush theme of the web's second picture, at rest.
    var rows = [
        try a2204Row(look, theme: "graphite", lit: false), try a2204Row(look, theme: "graphite", lit: true),
        try a2204Row(look, theme: "graphite", lit: false, preset: 2), try a2204Row(look, theme: "sandstone", lit: false),
        try a2204Row(look, theme: "sandstone", lit: true), try a2204Row(look, theme: "notion", lit: false),
    ]
    if look == "pulse" { rows.append(try await a2204Running(theme: "graphite")) }
    if look == "mood" {
        // A check failed: it leads in red.
        var items = a2204Sample()
        items[3].tone = .error
        items[3].text = "2 of 4"
        rows.append(try a2204Row(look, theme: "graphite", lit: false, items: items))
    }
    try a2204Write(rows, look)
}

@MainActor @Test(arguments: ["glass", "mood"])
func a2204_pictureOfThePageWithALookPicked(_ look: String) throws {
    let rig = try A2204Rig(look: look)
    defer { rig.finish() }
    let style = StyleModel(defaults: rig.settings.defaults)
    style.select("graphite")
    Theme.style = style.tokens
    let model = SettingsModel(style: style)
    let size = NSSize(width: SettingsMetrics.width - SettingsMetrics.side, height: 420)
    let hosting = NSHostingView(rootView: StatusBarPageView(model: model, settings: rig.settings).background(Color(style.tokens.sheet)))
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = hosting
    defer { window.close() }
    try Snapshotter.png(of: hosting, size: size).write(to: shotsDir.appendingPathComponent("a2204-page-\(look).png"))
}
