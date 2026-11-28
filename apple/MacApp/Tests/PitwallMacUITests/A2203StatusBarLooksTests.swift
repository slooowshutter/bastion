import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of part 22, card A2203 (CONTRACTS-22.md section 2.3): the status bar
// draws in the look picked in Settings → Status bar, and the first ten of the
// web's twenty looks. Each test keeps the bar's settings in defaults of its
// own and puts the theme and the Motion of the Mac back before it ends.

/// The ten looks of this card, in the web's order, with the web's heights
/// (testing-ui/app/variants/statusbar/v01 to v10).
private let a2203Looks: [(id: String, height: CGFloat)] = [
    ("classic", 24), ("quiet", 28), ("hairline", 28), ("islands", 38), ("powerline", 24), ("meters", 30), ("rings", 30), ("tmux", 22), ("chips", 32),
    ("instrument", 40),
]

/// "Calm", the default, with every item given a value: the web's sample.
private let a2203Calm: [StatusBarItem.ID] = [.host, .branch, .checks, .servers, .needsYou, .cursor, .model, .usage, .update, .notifications]

/// The web's sample (`items.tsx` on the workspace "Standings tie-break"):
/// every item of the catalog, with its words, its detail and its tone. The
/// items with a menu on the web have one; the others a click.
@MainActor
private func a2203Sample(clicks: A2203Clicks = A2203Clicks()) -> [StatusBarItem] {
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
private final class A2203Clicks {
    var count = 0
}

/// The bottom of a window, as the web's pictures crop it: the lower edges of
/// three panels (the side, the work, the tools), then the bar along the
/// bottom at its look's height, as the dock lays it out.
@MainActor
private final class A2203Root: NSView {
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
/// the screen, at the bottom of `A2203Root`.
@MainActor
private final class A2203Rig {
    let suite = "a2203-\(UUID().uuidString)"
    let settings: StatusBarSettings
    let source: StatusBarSample
    let root = A2203Root()
    let bar: StatusBarView
    let window: NSWindow
    let clicks: A2203Clicks
    private let reduces = Motion.systemReduces

    init(look: String, theme: String = "graphite", width: CGFloat = 1600, preset: Int = 0) throws {
        Theme.style = StyleTokens.of(theme)
        settings = StatusBarSettings(defaults: try #require(UserDefaults(suiteName: suite)))
        settings.style = look
        settings.apply(StatusBarCatalog.presets[preset])
        let clicks = A2203Clicks()
        self.clicks = clicks
        source = StatusBarSample(items: a2203Sample(clicks: clicks), settings: settings)
        bar = StatusBarView(source: source)
        root.addSubview(bar)
        window = host(root, size: NSSize(width: width, height: A2203Root.panels + 40))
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

    /// The bottom of the window with the bar, `scale` pixels a point.
    func picture() throws -> Data {
        try Snapshotter.png(of: root, size: NSSize(width: root.bounds.width, height: A2203Root.panels + bar.height))
    }
}

/// An event for the pointer's coming and going.
@MainActor
private func a2203Event() throws -> NSEvent {
    try #require(
        NSEvent.mouseEvent(
            with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
}

/// True when `color` is `rgb` within `tolerance` on each channel, in sRGB.
private func a2203Near(_ color: NSColor?, _ rgb: RGB, _ tolerance: CGFloat = 0.02) -> Bool {
    guard let srgb = color?.usingColorSpace(.sRGB) else { return false }
    let want = rgb.color()
    return abs(srgb.redComponent - want.redComponent) <= tolerance && abs(srgb.greenComponent - want.greenComponent) <= tolerance
        && abs(srgb.blueComponent - want.blueComponent) <= tolerance
}

@MainActor @Test func a2203_theTenLooksHaveTheWebsNamesNotesAndHeightsInTheWebsOrder() throws {
    #expect(StatusBarLooks.all.prefix(10).map(\.style.id) == a2203Looks.map(\.id))
    #expect(
        StatusBarLooks.all.prefix(10).map(\.style.name) == ["Classic", "Quiet", "Hairline", "Islands", "Powerline", "Meters", "Rings", "tmux", "Chips", "Instrument"])
    #expect(
        StatusBarLooks.all.prefix(10).map(\.style.note) == [
            "A bar in the accent color, as in VS Code", "The color of the window, details on hover", "One line above, thin lines between items, as in Zed",
            "Each kind of item in its own raised capsule", "Colored segments that point into each other", "Every share drawn as a bar",
            "Every share drawn as a small ring", "Monospaced, in brackets, as a terminal", "Each item a chip tinted by its state",
            "Two lines: a name above each value",
        ])
    // Classic is the catalog's first look, the one of a new app.
    #expect(StatusBarLooks.all[0].style.id == StatusBarCatalog.styles[0].id)
    for (id, height) in a2203Looks {
        let rig = try A2203Rig(look: id)
        defer { rig.finish() }
        #expect(rig.bar.look.style.id == id)
        #expect(rig.bar.height == height, "\(id)")
        #expect(rig.bar.frame == CGRect(x: 0, y: rig.root.bounds.height - height, width: 1600, height: height), "\(id)")
    }
}

@MainActor @Test func a2203_everyLookDrawsTheItemsTurnedOnInTheirOrderOnTheirSide() throws {
    for (id, _) in a2203Looks {
        let rig = try A2203Rig(look: id)
        defer { rig.finish() }
        let bar = rig.bar
        // The items of "Calm", every one whole, and nothing else.
        #expect(Set(bar.shown.map(\.item.id)) == Set(a2203Calm), "\(id)")
        let frames = bar.shown.map { (id: $0.item.id, frame: $0.convert($0.bounds, to: bar), view: $0) }.sorted { $0.frame.minX < $1.frame.minX }
        // In the catalog's order from the left edge; Islands puts each kind in its capsule, in the order of the kinds, as the web.
        let order: [StatusBarItem.ID] =
            id == "islands" ? [.host, .branch, .checks, .servers, .needsYou, .model, .cursor, .usage, .update, .notifications] : a2203Calm
        #expect(frames.map(\.id) == order, "\(id)")
        // Each on its side: the left side's from the left edge, the right side's up to the right edge.
        let lefts = frames.filter { $0.id.side == .left }
        let rights = frames.filter { $0.id.side == .right }
        #expect((lefts.map(\.frame.maxX).max() ?? 0) < (rights.map(\.frame.minX).min() ?? 0), "\(id)")
        #expect((lefts.first?.frame.minX ?? 99) <= 12 && (rights.last?.frame.maxX ?? 0) >= bar.bounds.width - 12, "\(id)")
        for (item, frame, view) in frames {
            #expect(!view.isHidden && frame.width == view.naturalWidth, "\(id) \(item)")
            #expect(frame.minY >= 0 && frame.maxY <= bar.bounds.height, "\(id) \(item)")
            #expect(!view.text.string.isEmpty, "\(id) \(item)")
        }
        // No two overlap, but Powerline's segments, by the length of a point less two.
        for (before, after) in zip(frames, frames.dropFirst()) {
            #expect(before.frame.maxX - after.frame.minX <= (id == "powerline" ? 7 : 0), "\(id) \(before.id) \(after.id)")
        }
    }
}

@MainActor @Test func a2203_eachLookDrawsItsOwnBarFromTheTheme() throws {
    for theme in ["graphite", "sandstone"] {
        let tokens = StyleTokens.of(theme)
        let grounds: [String: RGB] = [
            "classic": tokens.accent, "quiet": tokens.window, "hairline": tokens.window, "islands": tokens.window, "powerline": tokens.window,
            "meters": tokens.window, "rings": tokens.frame, "tmux": RGB.mix(tokens.window, RGB(red: 0, green: 0, blue: 0), 0.7), "chips": tokens.window,
            "instrument": tokens.window,
        ]
        for (id, _) in a2203Looks {
            let rig = try A2203Rig(look: id, theme: theme)
            defer { rig.finish() }
            let bar = rig.bar
            let png = try Snapshotter.png(of: bar, size: bar.bounds.size)
            // The middle of the bar, between the two sides, is the look's own ground; each side fades into it.
            let middle = CGPoint(x: (bar.left.frame.maxX + bar.right.frame.minX) / 2, y: bar.bounds.height - 3)
            #expect(a2203Near(Snapshotter.color(in: png, at: middle), try #require(grounds[id])), "\(theme) \(id)")
            // Where a side gives way it fades into the bar as the look draws it: its own ground at the inner edge.
            let inner = CGPoint(x: bar.left.frame.maxX - 0.25, y: bar.bounds.height - 3)
            #expect(a2203Near(Snapshotter.color(in: png, at: inner), try #require(grounds[id])), "\(theme) \(id)")
        }
    }
    // The looks with a line above draw it in the theme's line.
    Theme.style = StyleTokens.of("graphite")
    defer { Theme.style = Theme.defaultStyle }
    let tokens = Theme.style
    for id in ["hairline", "meters", "instrument"] {
        let rig = try A2203Rig(look: id)
        defer { rig.finish() }
        let png = try Snapshotter.png(of: rig.bar, size: rig.bar.bounds.size)
        let x = (rig.bar.left.frame.maxX + rig.bar.right.frame.minX) / 2
        #expect(a2203Near(Snapshotter.color(in: png, at: CGPoint(x: x, y: 0.25)), RGB.mix(tokens.line, tokens.window, tokens.lineAlpha)), "\(id)")
    }
}

@MainActor @Test func a2203_aClickOpensAnItemsMenuAndARightClickTheBarsInEveryLook() throws {
    for (id, _) in a2203Looks {
        let rig = try A2203Rig(look: id)
        defer { rig.finish() }
        let pointer = A905Pointer(window: rig.window)
        // A click on the Mac opens its menu above it; a second click closes it.
        try pointer.click(at: try rig.middle(of: .host), in: rig.root)
        #expect(rig.bar.shownMenu?.kind == .item(.host), "\(id)")
        #expect(try rig.view(.host).isOpen, "\(id)")
        try pointer.click(at: try rig.middle(of: .host), in: rig.root)
        #expect(rig.bar.shownMenu == nil, "\(id)")
        // The menu of the right edge's item, and an item's action.
        try pointer.click(at: try rig.middle(of: .notifications), in: rig.root)
        #expect(rig.bar.shownMenu?.kind == .item(.notifications), "\(id)")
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

@MainActor @Test func a2203_powerlinesPointerFollowsTheShapesOfItsSegments() throws {
    let rig = try A2203Rig(look: "powerline")
    defer { rig.finish() }
    let branch = try rig.view(.branch)
    let checks = try rig.view(.checks)
    let branchFrame = branch.convert(branch.bounds, to: rig.root)
    #expect(checks.convert(checks.bounds, to: rig.root).minX == branchFrame.maxX - 7)
    // In the overlap the branch's point is the branch's, the rest the checks'.
    #expect(rig.hit(CGPoint(x: branchFrame.maxX - 2, y: branchFrame.midY)) === branch)
    #expect(rig.hit(CGPoint(x: branchFrame.maxX - 2, y: branchFrame.minY + 1)) === checks)
    // The right side mirrors it: the usage's point lies over the update's notch.
    let usage = try rig.view(.usage)
    let update = try rig.view(.update)
    let updateFrame = update.convert(update.bounds, to: rig.root)
    #expect(rig.hit(CGPoint(x: updateFrame.minX + 2, y: updateFrame.midY)) === update)
    #expect(rig.hit(CGPoint(x: updateFrame.minX + 2, y: updateFrame.minY + 1)) === usage)
    // The segments step from the accent at each edge toward the window.
    let tokens = Theme.style
    #expect(PowerlineBar.fill(0, tokens) == tokens.accent && PowerlineBar.fill(2, tokens) == tokens.raised)
    #expect(PowerlineBar.fill(7, tokens) == RGB.mix(tokens.raised, tokens.window, 0.55))
}

@MainActor @Test func a2203_aChangeOfLookInSettingsRedrawsTheBarAtOnce() throws {
    let rig = try A2203Rig(look: "classic")
    defer { rig.finish() }
    let bar = rig.bar
    let host = try rig.view(.host)
    #expect(bar.edge === host)
    for (id, height) in a2203Looks.dropFirst() + a2203Looks.prefix(1) {
        let before = bar.height
        rig.settings.style = id
        // The bar takes the look at once, and asks the window for its height.
        #expect(bar.look.style.id == id && bar.shown.allSatisfy { $0.look.style.id == id })
        #expect(rig.root.needsLayout || before == height, "\(id)")
        rig.root.layoutSubtreeIfNeeded()
        #expect(bar.frame.height == height && bar.frame.maxY == rig.root.bounds.height, "\(id)")
        // The same views, so an item under the pointer keeps its state; tmux puts the Mac in its block, Classic on its own.
        #expect(try rig.view(.host) === host)
        #expect((bar.edge === host) == (id == "classic" || id == "tmux"), "\(id)")
    }
    // The page's menu lists every look with its note, the one picked checked; a pick changes the bar.
    var picked: [String] = []
    let menu = StatusBarStyleMenu(chosen: "islands", tokens: Theme.style) { picked.append($0) }
    #expect(menu.menu.items.map { $0.attributedTitle?.string ?? "" } == StatusBarLooks.all.map { "\($0.style.name)\t\($0.style.note)" })
    #expect(menu.menu.items.map(\.toolTip) == StatusBarLooks.all.map(\.style.note))
    #expect(menu.menu.items.filter { $0.state == .on }.map { $0.representedObject as? String } == ["islands"])
    menu.menu.performActionForItem(at: 7)
    #expect(picked == ["tmux"])
    let pick = StatusBarStyleMenu(chosen: rig.settings.style, tokens: Theme.style) { rig.settings.style = $0 }
    pick.menu.performActionForItem(at: 5)
    #expect(bar.look.style.id == "meters" && rig.settings.defaults.string(forKey: "statusBar.style") == "meters")
    // "Restore the defaults" brings Classic back.
    #expect(rig.settings.isChanged)
    rig.settings.restore()
    #expect(bar.look.style.id == "classic" && rig.settings.defaults.object(forKey: "statusBar.style") == nil)
}

@MainActor @Test func a2203_anUnknownSavedLookReadsAsClassic() throws {
    let rig = try A2203Rig(look: "islands")
    defer { rig.finish() }
    rig.settings.defaults.set("neon-sign", forKey: StatusBarSettings.styleKey)
    #expect(rig.settings.style == "classic")
    let bar = StatusBarView(source: rig.source)
    #expect(bar.look.style.id == "classic" && bar.height == 24)
    #expect(StatusBarLooks.look("neon-sign").style.id == "classic" && StatusBarLooks.look("").style.id == "classic")
}

@MainActor @Test func a2203_thePagesBarShowsTheLookPickedAtItsHeight() throws {
    let rig = try A2203Rig(look: "instrument")
    defer { rig.finish() }
    let preview = StatusBarPreviewView(settings: rig.settings)
    preview.frame = CGRect(x: 0, y: 0, width: 800, height: 40 * StatusBarPageMetrics.previewScale)
    preview.layoutSubtreeIfNeeded()
    #expect(preview.bar.look.style.id == "instrument" && preview.bar.frame.height == 40)
    rig.settings.style = "tmux"
    preview.refresh()
    preview.layoutSubtreeIfNeeded()
    #expect(preview.bar.look.style.id == "tmux" && preview.bar.frame.height == 22)
}

@MainActor @Test func a2203_lessMotionStillsWhatMoves() async throws {
    let rig = try A2203Rig(look: "quiet")
    defer { rig.finish() }
    let branch = try rig.view(.branch)
    let event = try a2203Event()
    let closed = branch.naturalWidth
    let detail = ceil(NSAttributedString(string: "2 to push", attributes: [.font: StatusBarParts.font(Theme.style, 12)]).size().width)

    // With motion, the detail opens over 200 ms: none of it at first, all of it after.
    Motion.systemReduces = { false }
    try #require(Motion.moves)
    branch.mouseEntered(with: event)
    #expect(branch.naturalWidth < closed + detail / 2)
    try await waitUntil("the detail opens", seconds: 5) { branch.naturalWidth == closed + detail }
    branch.mouseExited(with: event)
    try await waitUntil("the detail closes", seconds: 5) { branch.naturalWidth == closed }

    // With less motion it is open the moment the pointer comes, and shut the moment it goes.
    Motion.systemReduces = { true }
    try #require(!Motion.moves)
    branch.mouseEntered(with: event)
    #expect(branch.naturalWidth == closed + detail)
    #expect(rig.bar.context.still)
    branch.mouseExited(with: event)
    #expect(branch.naturalWidth == closed)
    // A look that does not move keeps no clock.
    #expect(!StatusBarLooks.all.contains { $0.moves(rig.bar.context) })
}

@MainActor @Test func a2203_theItemsCarryTheirSharesDiffsAndFiguresAsTheWebs() throws {
    let items = Dictionary(a2203Sample().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    func item(_ id: StatusBarItem.ID) throws -> StatusBarItem { try #require(items[id]) }
    #expect(try item(.checks).meter == 75 && item(.usage).meter == 21 && item(.context).meter == 29 && item(.fable).meter == 40)
    #expect(try item(.model).meter == nil && item(.branch).meter == nil)
    #expect(StatusBarItem(.checks, text: "0 of 0", tooltip: "").meter == 100)
    #expect(try item(.changes).diff.map { [$0.added, $0.removed] } == [26, 2] && item(.branch).diff == nil)
    #expect(try item(.checks).figure == "3/4" && item(.cursor).figure == "15:22" && item(.servers).figure == "2")
    #expect(try item(.usage).figure == "21%" && item(.update).figure == "0.5.1" && item(.notifications).figure == "3" && item(.cost).figure == "$263")
    #expect(try item(.host).figure == nil && item(.changes).figure == nil && item(.needsYou).figure == "1")
    #expect(try item(.usage).short == "5 hours" && item(.servers).group == .workspace && item(.notifications).group == .app)
    #expect(try item(.needsYou).speaks && !item(.model).speaks)
    #expect(try TmuxBar.block(item(.host)) == "[home-mac]" && TmuxBar.block(item(.notifications)) == "3 new")

    // An agent at work makes the bar busy, though "Working" is off.
    let rig = try A2203Rig(look: "classic")
    defer { rig.finish() }
    #expect(!rig.settings.isOn(.working) && rig.bar.context.busy)

    // The app's items say what they are about, for the looks with room for it.
    var state = AppStatusState(
        machines: [.init(id: "this", name: "This Mac", isLocal: true)], hostID: "this", branch: "bern/standings-tie-break", unpushed: 2,
        checks: .init(passed: 3, failed: 0, running: ["iOS simulator build"]), ports: [.init(port: 3000), .init(port: 41020)],
        waiting: [.init(chatID: "c", workspaceID: "w", chat: "Tie-break rule", workspace: "Standings tie-break")],
        cursor: .init(line: 15, column: 22, file: "score-fight.ts"), model: .init(name: "Opus 5.5", effort: "Extra high"),
        usage: .init(account: "a", fiveHour: 21), unread: 3)
    var words = Dictionary(AppStatusWords.items(state, actions: .none).map { ($0.id, $0.detail) }, uniquingKeysWith: { first, _ in first })
    #expect(words[.host] == "this computer" && words[.branch] == "2 to push" && words[.checks] == "iOS simulator build")
    #expect(words[.servers] == ":3000, :41020" && words[.needsYou] == "Tie-break rule" && words[.cursor] == "score-fight.ts")
    #expect(words[.model] == "Extra high" && words[.usage] == "5-hour window" && words[.notifications] == "to read")
    state.unpushed = 0
    state.checks = .init(passed: 2, failed: 1, running: [])
    words = Dictionary(AppStatusWords.items(state, actions: .none).map { ($0.id, $0.detail) }, uniquingKeysWith: { first, _ in first })
    #expect(words[.branch] == .some(nil) && words[.checks] == "1 failed")
}

/// A row of a picture: the bottom of a window in a theme, the bar in a look,
/// with the branch under the pointer and the model's menu open when `lit`.
@MainActor
private func a2203Row(_ look: String, theme: String, lit: Bool, preset: Int = 0) throws -> NSBitmapImageRep {
    let rig = try A2203Rig(look: look, theme: theme, preset: preset)
    defer { rig.finish() }
    // The pictures show each state whole: nothing on its way.
    Motion.systemReduces = { true }
    if lit {
        try rig.view(.branch).mouseEntered(with: try a2203Event())
        if let model = rig.bar.shown.first(where: { $0.item.id == .model }) { model.isOpen = true }
    }
    rig.root.layoutSubtreeIfNeeded()
    return try #require(NSBitmapImageRep(data: try rig.picture()))
}

@MainActor @Test(arguments: a2203Looks.map(\.id))
func a2203_picturesOfEachLookInGraphiteAndSandstone(_ look: String) throws {
    // Graphite: at rest, then the branch under the pointer and the model's menu open, then the set "Code"
    // (the diff, the terminals, the file); Sandstone, the light accent: at rest, then the same pointer.
    let rows = [
        try a2203Row(look, theme: "graphite", lit: false), try a2203Row(look, theme: "graphite", lit: true),
        try a2203Row(look, theme: "graphite", lit: false, preset: 2), try a2203Row(look, theme: "sandstone", lit: false),
        try a2203Row(look, theme: "sandstone", lit: true),
    ]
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
    try png.write(to: shotsDir.appendingPathComponent("a2203-\(look).png"))
}

@MainActor @Test func a2203_pictureOfThePageWithALookPicked() throws {
    let rig = try A2203Rig(look: "islands")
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
    try Snapshotter.png(of: hosting, size: size).write(to: shotsDir.appendingPathComponent("a2203-page-islands.png"))
}
