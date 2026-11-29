import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A932: the status bar along the bottom of the dock window, in
// the web's look "Classic" with the items of the preset "Calm".

/// Pictures of the bar that the CLI cannot draw (a narrow bar, the washes
/// under the pointer), for the review.
private let a932Shots = URL(fileURLWithPath: "/tmp/a932-shots")

/// The items of "Calm" that the fixture's sample gives, in the bar's order:
/// every one but "update", which has no value.
private let a932Calm: [StatusBarItem.ID] = [.host, .branch, .checks, .servers, .needsYou, .cursor, .model, .usage, .notifications]

/// True when `color` is `rgb` within `tolerance` on each channel, in sRGB.
@MainActor
private func a932Near(_ color: NSColor?, _ rgb: RGB, _ tolerance: CGFloat = 0.02) -> Bool {
    guard let srgb = color?.usingColorSpace(.sRGB) else { return false }
    let want = rgb.color()
    return abs(srgb.redComponent - want.redComponent) <= tolerance && abs(srgb.greenComponent - want.greenComponent) <= tolerance
        && abs(srgb.blueComponent - want.blueComponent) <= tolerance
}

/// Black at `alpha` over `under`, as the bar's washes draw it.
@MainActor
private func a932Shade(_ alpha: Double, over under: RGB) -> RGB {
    RGB.mix(StatusBarLook.shade, under, alpha)
}

/// The bar of `source` alone, `width` wide, in the theme of `Theme.style`.
/// Each test that sets a theme puts design 15's colors back before it ends,
/// with no wait in between (card A921).
@MainActor
private func a932Bar(_ source: any StatusBarSource, width: CGFloat) -> StatusBarView {
    let bar = StatusBarView(source: source)
    bar.frame = CGRect(x: 0, y: 0, width: width, height: StatusBarLook.height)
    bar.layoutSubtreeIfNeeded()
    return bar
}

/// The fixture's sample, with no click.
@MainActor
private func a932Sample() -> StatusBarSample {
    StatusBarSample(items: Fixture.statusBarItems { _ in })
}

/// `view`'s frame in the bar's coordinates, cut to what its side shows.
@MainActor
private func a932Visible(_ view: StatusBarItemView, in bar: StatusBarView) -> CGRect {
    let frame = view.convert(view.bounds, to: bar)
    guard let side = view.superview, side !== bar else { return frame }
    return frame.intersection(side.frame)
}

@MainActor @Test(arguments: ["graphite", "cursor", "clay"])
func a932_theFixturesDockWindowHasTheBar24HighOnTheAccentWithTheItemsOfCalmInTheirOrder(_ theme: String) throws {
    let scene = try A905Scene(theme: theme)
    defer { scene.finish() }
    let root = scene.controller.root
    let bar = try #require(root.statusBar)
    let tokens = StyleTokens.of(theme)

    // Along the whole bottom, 24 high, the dock right above it.
    #expect(bar.frame == CGRect(x: 0, y: root.bounds.height - 24, width: root.bounds.width, height: 24))
    #expect(StatusBarLook.height == 24)
    #expect(scene.dock.frame == CGRect(x: 0, y: DockMetrics.titleBar, width: root.bounds.width, height: root.bounds.height - DockMetrics.titleBar - 24))
    #expect(bar.superview === root)

    // The items of "Calm" in the web catalog's order; "update" has no value and is left out.
    #expect(bar.shown.map(\.item.id) == a932Calm)
    #expect(!bar.shown.contains { $0.item.id == .update })
    #expect(bar.edge?.item.id == .host)
    #expect(bar.left.items.map(\.item.id) == [.branch, .checks, .servers])
    #expect(bar.right.items.map(\.item.id) == [.needsYou, .cursor, .model, .usage, .notifications])
    #expect(bar.shown.map(\.item.text) == ["Home Mac", "bern/standings-tie-break", "3 of 4", "2 running", "1 needs you", "Ln 15, Col 22", "Opus 5.5", "21%", "3"])
    #expect(bar.shown.allSatisfy { $0.toolTip?.isEmpty == false && !$0.isHidden })
    // At the reference width every item is whole: no side gives way.
    #expect(bar.left.frame.width == bar.left.naturalWidth)
    #expect(bar.right.frame.width == bar.right.naturalWidth)
    #expect(bar.right.frame.maxX == bar.bounds.maxX)

    // The theme's accent end to end; the Mac's block and the warning's plate darker; the words in the window's ink.
    let png = try scene.png()
    func color(_ point: CGPoint) -> NSColor? { Snapshotter.color(in: png, at: bar.convert(point, to: root)) }
    let middle = CGPoint(x: (bar.left.frame.maxX + bar.right.frame.minX) / 2, y: 12)
    #expect(a932Near(color(middle), tokens.accent))
    #expect(a932Near(color(CGPoint(x: 1, y: 1)), a932Shade(StatusBarLook.edgeAlpha, over: tokens.accent)))
    let plate = try #require(bar.right.items.first { $0.item.id == .needsYou })
    #expect(plate.item.isLoud)
    let plateFrame = plate.convert(plate.bounds, to: bar)
    #expect(a932Near(color(CGPoint(x: plateFrame.minX + 2, y: 2)), a932Shade(StatusBarLook.plateAlpha, over: tokens.accent)))
    #expect(a932Near(color(CGPoint(x: plateFrame.maxX + 1, y: 2)), tokens.accent))
    // The darkest pixel of the branch's words is the ink. The picture is read once, its bytes compared.
    let branch = try #require(bar.left.items.first { $0.item.id == .branch })
    let words = branch.convert(branch.textRect, to: root)
    let bitmap = try #require(NSBitmapImageRep(data: png))
    var raw = [Int](repeating: 0, count: bitmap.samplesPerPixel)
    var darkest = (sum: Int.max, x: 0, y: 0)
    for x in Int(words.minX * 2)..<Int(words.maxX * 2) {
        for y in Int(words.minY * 2)..<Int(words.maxY * 2) {
            bitmap.getPixel(&raw, atX: x, y: y)
            let sum = raw[0] + raw[1] + raw[2]
            if sum < darkest.sum { darkest = (sum, x, y) }
        }
    }
    #expect(a932Near(Snapshotter.color(in: png, at: CGPoint(x: CGFloat(darkest.x) / 2, y: CGFloat(darkest.y) / 2)), tokens.window, 0.03))
}

@MainActor @Test func a932_withNoSourceTheDockWindowLaysOutExactlyAsBefore() throws {
    let panels = [
        DockPanel(id: "list", title: "List", view: NSView()),
        DockPanel(id: "chat", title: "Chat", isWork: true, view: NSView()),
        DockPanel(id: "tool", title: "Tool", view: NSView()),
        DockPanel(id: "term", title: "Term", monospaced: true, view: NSView()),
    ]
    let layout = DockLayout.standard(left: ["list"], middle: ["chat"], right: ["tool"], bottom: ["term"])
    let scene = try A905Scene(theme: "graphite", panels: panels, layout: layout)
    defer { scene.finish() }
    let root = scene.controller.root
    let size = root.bounds.size

    // The app's window until its model feeds a bar: none, and the dock down to the bottom, as before card A932.
    #expect(scene.controller.statusBar == nil)
    #expect(root.statusBar == nil)
    #expect(!root.subviews.contains { $0 is StatusBarView })
    #expect(scene.dock.frame == CGRect(x: 0, y: DockMetrics.titleBar, width: size.width, height: size.height - DockMetrics.titleBar))
    func frames() -> [String] {
        root.subviews.map { "\(type(of: $0)) \($0.frame)" } + panels.map { "\($0.id) \(scene.dock.placement.rect(of: scene.dock.model.group(holding: $0.id)?.id ?? "") ?? .null)" }
    }
    let before = frames()

    // A bar comes and goes: every frame is back where it was.
    let sample = a932Sample()
    scene.controller.statusBar = sample
    root.layoutSubtreeIfNeeded()
    #expect(scene.controller.statusBar === sample)
    #expect(scene.dock.frame.height == size.height - DockMetrics.titleBar - StatusBarLook.height)
    #expect(try scene.group(holding: "term").maxY == scene.dock.rootRect.maxY)
    scene.controller.statusBar = nil
    root.layoutSubtreeIfNeeded()
    #expect(root.statusBar == nil)
    #expect(frames() == before)
    // A sheet over the whole window is still told from the dock and the bar.
    #expect(!root.hasSheet)
}

@MainActor @Test(arguments: ["graphite", "cursor", "clay"])
func a932_aNarrowWindowGivesWayOnBothSidesFadedAtTheMiddleAndNothingOverlaps(_ theme: String) throws {
    Theme.style = StyleTokens.of(theme)
    defer { Theme.style = Theme.defaultStyle }
    let wide = a932Bar(a932Sample(), width: Theme.Metric.referenceSize.width)
    let leftNatural = wide.left.naturalWidth
    let rightNatural = wide.right.naturalWidth
    let edgeWidth = try #require(wide.edge).frame.width

    for width: CGFloat in [760, 560, 360] {
        let bar = a932Bar(a932Sample(), width: width)
        let edge = try #require(bar.edge)
        // The Mac stays whole at the left edge, outside the two sides.
        #expect(edge.frame == CGRect(x: 0, y: 0, width: edgeWidth, height: 24))
        #expect(bar.left.frame.minX == edge.frame.maxX)
        // Both sides give way, in proportion to their length, and never meet.
        let room = width - edgeWidth
        #expect(bar.left.frame.width < leftNatural && bar.right.frame.width < rightNatural)
        #expect(bar.left.frame.width + bar.right.frame.width <= room)
        #expect(room - bar.left.frame.width - bar.right.frame.width < 2)
        #expect(abs(bar.left.frame.width / leftNatural - bar.right.frame.width / rightNatural) < 0.01)
        #expect(bar.left.frame.maxX <= bar.right.frame.minX)
        #expect(bar.right.frame.maxX == width)
        // The left side starts at its left, the right side ends at the right edge with the bell whole.
        #expect(bar.left.items.first?.frame.minX == 0)
        let bell = try #require(bar.right.items.last)
        #expect(bell.item.id == .notifications)
        #expect(bell.convert(bell.bounds, to: bar).maxX == width)
        #expect(a932Visible(bell, in: bar).width == bell.frame.width)
        // What shows of each item lies in its own room: no two overlap.
        let visible = bar.shown.filter { !$0.isHidden }.map { a932Visible($0, in: bar) }.filter { !$0.isEmpty }
        for (index, rect) in visible.enumerated() {
            #expect(rect.minX >= 0 && rect.maxX <= width)
            for other in visible[(index + 1)...] { #expect(rect.intersection(other).width <= 0, "\(rect) \(other)") }
        }
        // An item wholly cut away is hidden: not under the pointer, not read aloud.
        for view in bar.left.items + bar.right.items {
            let frame = view.frame
            let side = try #require(view.superview)
            #expect(view.isHidden == (frame.maxX <= 0 || frame.minX >= side.bounds.width), "\(view.item.id)")
        }

        // Each side fades into the accent at its inner edge.
        let png = try Snapshotter.png(of: bar, size: bar.bounds.size)
        let accent = StyleTokens.of(theme).accent
        #expect(a932Near(Snapshotter.color(in: png, at: CGPoint(x: bar.left.frame.maxX - 0.25, y: 12)), accent))
        #expect(a932Near(Snapshotter.color(in: png, at: CGPoint(x: bar.right.frame.minX + 0.25, y: 12)), accent))
        if width == 560 {
            try FileManager.default.createDirectory(at: a932Shots, withIntermediateDirectories: true)
            try png.write(to: a932Shots.appending(path: "narrow-\(Int(width))-\(theme).png"))
        }
    }
}

@MainActor @Test func a932_theSidesGiveWayInProportionToTheirLength() {
    #expect(StatusBarView.spread(left: 300, right: 200, room: 600) == (300, 200))
    #expect(StatusBarView.spread(left: 300, right: 200, room: 500) == (300, 200))
    #expect(StatusBarView.spread(left: 300, right: 200, room: 400) == (240, 160))
    #expect(StatusBarView.spread(left: 300, right: 100, room: 200) == (150, 50))
    #expect(StatusBarView.spread(left: 300, right: 200, room: -10) == (0, 0))
}

@MainActor @Test func a932_anItemComesWhenTheSourceGivesItAValueInTheCatalogsOrderAndGoesWithIt() throws {
    Theme.style = StyleTokens.of("graphite")
    defer { Theme.style = Theme.defaultStyle }
    let sample = a932Sample()
    let bar = a932Bar(sample, width: 1512)
    let host = try #require(bar.edge)
    #expect(bar.shown.map(\.item.id) == a932Calm)

    // An update: between the usage and the bell, as the catalog orders them.
    sample.items.append(StatusBarItem(.update, text: "Restart to update", tooltip: "Bastion 0.5.1 is ready", tone: .accent))
    bar.layoutSubtreeIfNeeded()
    #expect(bar.shown.map(\.item.id) == [.host, .branch, .checks, .servers, .needsYou, .cursor, .model, .usage, .update, .notifications])
    let update = try #require(bar.right.items.first { $0.item.id == .update })
    #expect(update.frame.width == update.naturalWidth && update.superview === bar.right)
    // The items that stay keep their views.
    #expect(bar.edge === host)

    // No file in front: the cursor has no words and is not drawn. A source's order does not matter.
    sample.items = sample.items.reversed().map { item in
        var item = item
        if item.id == .cursor { item.text = "" }
        return item
    }
    bar.layoutSubtreeIfNeeded()
    #expect(bar.shown.map(\.item.id) == [.host, .branch, .checks, .servers, .needsYou, .model, .usage, .update, .notifications])
    #expect(!bar.right.subviews.contains { ($0 as? StatusBarItemView)?.item.id == .cursor })

    // A new value of an item is drawn: the checks fail.
    sample.items = sample.items.map { item in
        guard item.id == .checks else { return item }
        return StatusBarItem(.checks, text: "3 of 4", tooltip: "Checks: 3 of 4 passed, 1 failed", tone: .error)
    }
    let checks = try #require(bar.left.items.first { $0.item.id == .checks })
    #expect(checks.item.isLoud && checks.toolTip == "Checks: 3 of 4 passed, 1 failed")
    #expect(checks.text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont == StatusBarLook.font(loud: true))

    // With no host, the left side starts at the edge with no block.
    sample.items.removeAll { $0.id == .host }
    bar.layoutSubtreeIfNeeded()
    #expect(bar.edge == nil && host.superview == nil && !host.isEdge)
    #expect(bar.left.frame.minX == 0)
    #expect(bar.left.items.first?.item.id == .branch)
}

@MainActor @Test func a932_aClickRunsTheItemsActionAndTheBranchAndTheChecksBringTheirTabForward() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let bar = try #require(scene.controller.root.statusBar)
    let pointer = A905Pointer(window: scene.window)
    func middle(of id: StatusBarItem.ID) throws -> CGPoint {
        let view = try #require(bar.shown.first { $0.item.id == id })
        let frame = view.convert(view.bounds, to: scene.root)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    scene.dock.change { $0.activate("files") }
    #expect(scene.dock.model.group(holding: "changes")?.active == "files")
    try pointer.click(at: middle(of: .checks), in: scene.root)
    #expect(scene.dock.model.group(holding: "checks")?.active == "checks")
    try pointer.click(at: middle(of: .branch), in: scene.root)
    #expect(scene.dock.model.group(holding: "changes")?.active == "changes")

    // A closed tab opens again beside the review's other tabs.
    scene.dock.change { $0.close("checks") }
    #expect(scene.dock.model.group(holding: "checks") == nil)
    try pointer.click(at: middle(of: .checks), in: scene.root)
    #expect(scene.dock.model.group(holding: "checks")?.id == scene.dock.model.group(holding: "changes")?.id)

    // A press that leaves the item before its release does nothing.
    scene.dock.change { $0.activate("files") }
    try pointer.press(at: middle(of: .branch), in: scene.root)
    try pointer.move(to: middle(of: .model), in: scene.root)
    try pointer.release(at: middle(of: .model), in: scene.root)
    #expect(scene.dock.model.group(holding: "changes")?.active == "files")

    // The click gets the item's view, where a menu opens; VoiceOver presses it the same way.
    var anchors: [NSView] = []
    let sample = StatusBarSample(items: [StatusBarItem(.model, text: "Opus 5.5", tooltip: "Opus 5.5", click: { anchors.append($0) })])
    scene.controller.statusBar = sample
    scene.root.layoutSubtreeIfNeeded()
    let model = try #require(scene.controller.root.statusBar?.shown.first)
    try pointer.click(at: model.convert(CGPoint(x: model.bounds.midX, y: model.bounds.midY), to: scene.root), in: scene.root)
    #expect(model.accessibilityPerformPress())
    #expect(anchors.count == 2 && anchors.allSatisfy { $0 === model })
    #expect(model.accessibilityRole() == .button && model.accessibilityLabel() == "Opus 5.5")
}

@MainActor @Test(arguments: ["graphite", "cursor", "clay"])
func a932_anItemWithAClickTakesTheWashUnderThePointerAndWhilePressedAndAPlainOneDoesNot(_ theme: String) throws {
    Theme.style = StyleTokens.of(theme)
    defer { Theme.style = Theme.defaultStyle }
    let accent = StyleTokens.of(theme).accent
    let sample = StatusBarSample(items: [
        StatusBarItem(.host, text: "Home Mac", tooltip: "Runs on Home Mac", tone: .ok, click: { _ in }),
        StatusBarItem(.branch, text: "bern/standings-tie-break", tooltip: "On bern/standings-tie-break", click: { _ in }),
        StatusBarItem(.checks, text: "3 of 4", tooltip: "Checks", tone: .busy, click: { _ in }),
        StatusBarItem(.servers, text: "2 running", tooltip: "2 servers and browsers run in this workspace", tone: .ok),
        StatusBarItem(.needsYou, text: "1 needs you", tooltip: "Waiting for you", tone: .warn, click: { _ in }),
        StatusBarItem(.model, text: "Opus 5.5", tooltip: "Opus 5.5", click: { _ in }),
        StatusBarItem(.notifications, text: "3", tooltip: "3 notifications", tone: .accent, click: { _ in }),
    ])
    let bar = a932Bar(sample, width: 900)
    func view(_ id: StatusBarItem.ID) throws -> StatusBarItemView { try #require(bar.shown.first { $0.item.id == id }) }
    let event = try #require(
        NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1,
            pressure: 1))
    try view(.host).mouseEntered(with: event)
    try view(.branch).mouseEntered(with: event)
    try view(.servers).mouseEntered(with: event)
    try view(.needsYou).mouseEntered(with: event)
    try view(.model).mouseDown(with: event)
    let png = try Snapshotter.png(of: bar, size: bar.bounds.size)
    func color(_ id: StatusBarItem.ID) throws -> NSColor? {
        let item = try view(id)
        return Snapshotter.color(in: png, at: item.convert(CGPoint(x: 2, y: 2), to: bar))
    }
    // The washes add up over the Mac's block and the warning's plate.
    #expect(a932Near(try color(.host), a932Shade(StatusBarLook.hoverAlpha, over: a932Shade(StatusBarLook.edgeAlpha, over: accent))))
    #expect(a932Near(try color(.branch), a932Shade(StatusBarLook.hoverAlpha, over: accent)))
    #expect(a932Near(try color(.servers), accent))
    #expect(a932Near(try color(.needsYou), a932Shade(StatusBarLook.hoverAlpha, over: a932Shade(StatusBarLook.plateAlpha, over: accent))))
    #expect(a932Near(try color(.model), a932Shade(StatusBarLook.pressedAlpha, over: accent)))
    #expect(a932Near(try color(.checks), accent))
    try FileManager.default.createDirectory(at: a932Shots, withIntermediateDirectories: true)
    try png.write(to: a932Shots.appending(path: "washes-\(theme).png"))

    // The pointer leaves: the washes go.
    for id in [StatusBarItem.ID.host, .branch, .needsYou] { try view(id).mouseExited(with: event) }
    #expect(try !view(.branch).hovered && view(.model).pressed)
}

@MainActor @Test func a932_aNewThemeRepaintsTheBarWithItsAccentAndInk() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let bar = try #require(scene.controller.root.statusBar)
    for theme in ["cursor", "clay", "graphite"] {
        scene.style.select(theme)
        scene.root.layoutSubtreeIfNeeded()
        let tokens = StyleTokens.of(theme)
        let png = try scene.png()
        let middle = bar.convert(CGPoint(x: (bar.left.frame.maxX + bar.right.frame.minX) / 2, y: 12), to: scene.root)
        #expect(a932Near(Snapshotter.color(in: png, at: middle), tokens.accent), "\(theme)")
        #expect(bar.shown.allSatisfy { $0.text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == tokens.window.color() })
    }
}
