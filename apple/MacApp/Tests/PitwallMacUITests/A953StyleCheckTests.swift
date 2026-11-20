import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Card A953. The style check of the plan (docs/SWIFT-PORT.md step 1, "Two
// checks"): the main screens are drawn off screen in three themes whose every
// color differs, and a region whose color stays the same in all three is a
// color written by hand. A second, cheap check scans the sources for colors
// written in a view. What both find today is in named lists here, each with
// its reason: allowed by design, or "to fix" (a ratchet: a new one fails).

// MARK: - The themes

/// Three themes of the catalog with the same shape (`cursor`: flush square
/// tabs), so every screen has the same geometry in each, and whose six colors
/// (window, sheet, raised, text, soft, accent) all differ: by at least 14 in
/// one channel between any two of them. A pixel that is the same in the three
/// was not drawn from the theme.
let a953Themes = ["ember", "ultraviolet", "terminal"]

// MARK: - Drawing

/// One screen drawn in one theme: its pixels, and its views for finding a place.
@MainActor
struct A953Drawing {
    let bitmap: NSBitmapImageRep
    let root: NSView
    /// What must live while `root` is read.
    let keep: AnyObject
}

/// A screen of the check: its name, and how it is drawn in a theme.
@MainActor
struct A953Screen {
    let name: String
    let draw: @MainActor (_ theme: String) throws -> A953Drawing
}

/// The dock window of the fixture in `theme`, after `show`, drawn at 1 pixel a point. `Theme.style` is the
/// theme's while it is made and drawn, and the default again right after, with no wait in between.
@MainActor
private func a953Dock(_ theme: String, _ show: (DockWindowController) -> Void) throws -> A953Drawing {
    let suite = "a953-dock-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
        Theme.style = Theme.defaultStyle
        defaults.removePersistentDomain(forName: suite)
    }
    let style = StyleModel(defaults: defaults)
    style.select(theme)
    let window = try Fixture.dockWindow(style: style)
    show(window)
    let content = try #require(window.window?.contentView)
    let png = try Snapshotter.png(of: content, size: Theme.Metric.referenceSize, scale: 1)
    return A953Drawing(bitmap: try #require(NSBitmapImageRep(data: png)), root: content, keep: window)
}

/// The Settings window on `page` in `theme`, drawn at 1 pixel a point. It reads its own style, not `Theme.style`.
@MainActor
private func a953Settings(_ theme: String, _ page: SettingsPageID) throws -> A953Drawing {
    _ = NSApplication.shared
    let suite = "a953-settings-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let style = StyleModel(defaults: defaults)
    style.select(theme)
    let controller = SettingsWindowController(style: style, drawsLights: true)
    controller.model.appMenu = { NSMenu() }
    controller.model.page = page
    let content = try #require(controller.window?.contentView)
    content.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.03))
    content.layoutSubtreeIfNeeded()
    let png = try Snapshotter.png(of: content, size: content.frame.size, scale: 1)
    return A953Drawing(bitmap: try #require(NSBitmapImageRep(data: png)), root: content, keep: controller)
}

/// The main screens: the dock window of the fixture (chats, a terminal, Changes, the workspaces, the status
/// bar), with Files, with Checks and with the command bar open; part 8's dialogs (A926); the Get started tab
/// (A940); the Settings window on each built page.
@MainActor
func a953Screens() -> [A953Screen] {
    var screens = [
        A953Screen(name: "dock") { try a953Dock($0) { _ in } },
        A953Screen(name: "dock, Files") { try a953Dock($0) { $0.dock.change { $0.activate(DrawerKind.files.rawValue) } } },
        A953Screen(name: "dock, Checks") { try a953Dock($0) { $0.dock.change { $0.activate(DrawerKind.checks.rawValue) } } },
        A953Screen(name: "dock, command bar") { try a953Dock($0) { $0.openPalette(">", animated: false) } },
        A953Screen(name: "move sheet") { try a953Dock($0) { $0.showMoveSample("ready") } },
        A953Screen(name: "Add a machine") { try a953Dock($0) { $0.showAddMachineSample("ready") } },
        A953Screen(name: "Add a machine, failing") { try a953Dock($0) { $0.showAddMachineSample("failing") } },
        A953Screen(name: "old copy") { try a953Dock($0) { $0.showMovedRowsSample("old-copy") } },
        A953Screen(name: "Get started") { try a953Dock($0) { $0.showGetStartedSample(nil) } },
    ]
    for page in SettingsPage.groups.joined() where page.isBuilt {
        screens.append(A953Screen(name: "Settings, \(page.label)") { try a953Settings($0, page.id) })
    }
    return screens
}

// MARK: - The regions that keep their color

/// A region of a screen whose color is the same in every theme: its frame in points from the top left, its
/// color, and how many of its pixels kept it.
struct A953Region {
    var frame: NSRect
    var color: UInt32
    var pixels: Int
    /// Its most frequent colors, the first first: the inside of a stroke of text, and its smoothed edges.
    var colors: [UInt32] = []

    var hex: String { String(format: "#%06x", color) }
}

/// The regions of cells of `cell` pixels in which at least `minimum` pixels are the same in every drawing
/// (each channel within `tolerance`), the touching cells together.
func a953KeptRegions(_ maps: [NSBitmapImageRep], cell: Int = 4, minimum: Int = 6, tolerance: Int = 2) -> [A953Region] {
    guard let first = maps.first else { return [] }
    let width = first.pixelsWide
    let height = first.pixelsHigh
    guard maps.allSatisfy({ $0.pixelsWide == width && $0.pixelsHigh == height && $0.samplesPerPixel >= 3 }) else { return [] }
    let data = maps.compactMap { $0.bitmapData }
    guard data.count == maps.count else { return [] }
    let rows = maps.map(\.bytesPerRow)
    let steps = maps.map { $0.bitsPerPixel / 8 }
    let columns = (width + cell - 1) / cell
    let lines = (height + cell - 1) / cell
    var kept = [UInt32?](repeating: nil, count: columns * lines)
    var counts = [Int](repeating: 0, count: columns * lines)
    var cellColors = [[UInt32: Int]](repeating: [:], count: columns * lines)
    for line in 0..<lines {
        for column in 0..<columns {
            var same = 0
            var colors: [UInt32: Int] = [:]
            for y in (line * cell)..<min(height, line * cell + cell) {
                for x in (column * cell)..<min(width, column * cell + cell) {
                    let base = data[0] + y * rows[0] + x * steps[0]
                    let red = Int(base[0])
                    let green = Int(base[1])
                    let blue = Int(base[2])
                    var all = true
                    for index in 1..<data.count {
                        let other = data[index] + y * rows[index] + x * steps[index]
                        if abs(Int(other[0]) - red) > tolerance || abs(Int(other[1]) - green) > tolerance || abs(Int(other[2]) - blue) > tolerance {
                            all = false
                            break
                        }
                    }
                    guard all else { continue }
                    same += 1
                    colors[UInt32(red << 16 | green << 8 | blue), default: 0] += 1
                }
            }
            if same >= minimum, let color = colors.max(by: { $0.value < $1.value })?.key {
                kept[line * columns + column] = color
                counts[line * columns + column] = same
                cellColors[line * columns + column] = colors
            }
        }
    }
    // The touching cells together.
    var seen = [Bool](repeating: false, count: kept.count)
    var regions: [A953Region] = []
    let scaleX = CGFloat(width) / max(1, first.size.width)
    let scaleY = CGFloat(height) / max(1, first.size.height)
    for start in kept.indices where kept[start] != nil && !seen[start] {
        var stack = [start]
        seen[start] = true
        var minX = Int.max, minY = Int.max, maxX = 0, maxY = 0, pixels = 0
        var colors: [UInt32: Int] = [:]
        while let index = stack.popLast() {
            let column = index % columns
            let line = index / columns
            minX = min(minX, column)
            maxX = max(maxX, column)
            minY = min(minY, line)
            maxY = max(maxY, line)
            pixels += counts[index]
            for (color, count) in cellColors[index] { colors[color, default: 0] += count }
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let x = column + dx
                let y = line + dy
                guard x >= 0, x < columns, y >= 0, y < lines else { continue }
                let next = y * columns + x
                if kept[next] != nil, !seen[next] {
                    seen[next] = true
                    stack.append(next)
                }
            }
        }
        let frame = NSRect(
            x: CGFloat(minX * cell) / scaleX, y: CGFloat(minY * cell) / scaleY, width: CGFloat((maxX - minX + 1) * cell) / scaleX,
            height: CGFloat((maxY - minY + 1) * cell) / scaleY)
        let top = colors.sorted { $0.value > $1.value }.prefix(6).map(\.key)
        regions.append(A953Region(frame: frame, color: top.first ?? 0, pixels: pixels, colors: top))
    }
    return regions
}

// MARK: - Where a region is

/// Views that cover others and draw nothing of their own there (a drop target, the groups' edges, a sheet's
/// scrim, the margin of the command bar's card that holds its shadow): the search for a place looks into their
/// children, and else under them.
let a953SeeThrough: Set<String> = ["DockDropOverlay", "DockGroupEdges", "SheetOverlay", "PaletteCardView"]

/// The deepest view under `root` that is shown at `point` (from the top left of `root`, in points). A view of
/// `a953SeeThrough` counts only through its children (a dialog in its scrim); elsewhere the search goes under it.
@MainActor
func a953View(at point: NSPoint, in root: NSView) -> NSView {
    a953Place(at: point, in: root).view
}

/// `a953View`, and whether the point is behind a sheet's scrim (under a `SheetOverlay`, out of its dialog).
@MainActor
func a953Place(at point: NSPoint, in root: NSView) -> (view: NSView, behindScrim: Bool) {
    var behindScrim = false
    func topFrame(_ view: NSView) -> NSRect {
        let frame = view.convert(view.bounds, to: root)
        return root.isFlipped ? frame : NSRect(x: frame.minX, y: root.bounds.height - frame.maxY, width: frame.width, height: frame.height)
    }
    func deepest(in view: NSView) -> NSView? {
        for child in view.subviews.reversed() where !child.isHidden && child.alphaValue > 0.01 && topFrame(child).contains(point) {
            if a953SeeThrough.contains(String(describing: type(of: child))) {
                if let inside = deepest(in: child) { return inside }
                if child is SheetOverlay { behindScrim = true }
                continue
            }
            return deepest(in: child) ?? child
        }
        return nil
    }
    let view = deepest(in: root) ?? root
    return (view, behindScrim)
}

/// A view as the check names it: its class, and the nearest identifier up from it.
@MainActor
func a953Name(_ view: NSView) -> String {
    var identifier: String?
    var walk: NSView? = view
    while let current = walk, identifier == nil {
        identifier = current.identifier?.rawValue
        walk = current.superview
    }
    let name = String(describing: type(of: view))
    return identifier.map { "\(name) in \($0)" } ?? name
}

// MARK: - Allowed by design

/// A color that may stay the same in every theme, by design: where (a screen whose name starts with `screens`,
/// a place whose name holds `place`; empty: anywhere), which colors (empty: any), and why.
struct A953Allowed {
    var reason: String
    var colors: [UInt32] = []
    var screens = ""
    var place = ""
    /// How far a region's color may be from one of `colors`, in each channel: text is drawn with its edges
    /// smoothed, and a small region's most frequent color is then a little off the color itself.
    var tolerance = 6
}

/// `color` as `0xrrggbb`, in sRGB.
func a953Hex(_ color: NSColor) -> UInt32 {
    guard let rgb = color.usingColorSpace(.sRGB) else { return 0 }
    func part(_ value: CGFloat) -> UInt32 { UInt32(max(0, min(255, (value * 255).rounded()))) }
    return part(rgb.redComponent) << 16 | part(rgb.greenComponent) << 8 | part(rgb.blueComponent)
}

/// The colors of every theme of the catalog, as its tokens give them: the cards of the Theme page draw each
/// theme in its own colors.
@MainActor
let a953CatalogColors: [UInt32] = Themes.all.flatMap { theme -> [UInt32] in
    let tokens = StyleTokens(ThemeLook(theme))
    return [tokens.window, tokens.sheet, tokens.frame, tokens.work, tokens.raised, tokens.text, tokens.soft, tokens.faint, tokens.accent, tokens.line]
        .map { UInt32($0.red) << 16 | UInt32($0.green) << 8 | UInt32($0.blue) }
}

/// Every color that may stay the same in every theme, by design, with its reason.
@MainActor
let a953Allowed: [A953Allowed] = [
    A953Allowed(reason: "the window's lights, and the pictures of them (Get started's window, the Theme page's preview)", colors: [0xff5f57, 0xfebc2e, 0x28c840]),
    A953Allowed(
        reason:
            "the colors of a change and of a signal, the same in every theme by design (Theme.Palette: add, del, amber, orange, and approvalWarm, orange and amber mixed)",
        colors: [Theme.Color.add, Theme.Color.del, Theme.Color.amber, Theme.Color.orange, Theme.Chat.approvalWarm].map(a953Hex), tolerance: 16),
    A953Allowed(
        reason: "the colors of code, a token of their own that stays in every theme (Theme.Code, card A916)",
        colors: [Theme.Code.fg, Theme.Code.comment, Theme.Code.keyword, Theme.Code.string, Theme.Code.number].map(a953Hex)),
    A953Allowed(
        reason: "the one blue of the settings controls and of a dialog's main button, the web's `c.blue` in every theme (v11-palette.tsx)",
        colors: [0x4f86ec]),
    A953Allowed(reason: "the white knob of a switch, as the web's `bg-white`", colors: [0xffffff], screens: "Settings, "),
    A953Allowed(reason: "a terminal's text, in the colors its program asks for", place: "SurfaceTerminalView"),
    A953Allowed(reason: "the Theme page's cards and preview: each theme drawn in its own colors", colors: a953CatalogColors, screens: "Settings, Theme"),
    A953Allowed(
        reason: "the Theme page's preview: its code in the web's first code colors and its change counts (SettingsMetrics.Code, .added, .removed)",
        colors: [
            SettingsMetrics.Code.text, SettingsMetrics.Code.comment, SettingsMetrics.Code.keyword, SettingsMetrics.Code.storage,
            SettingsMetrics.Code.function, SettingsMetrics.Code.name, SettingsMetrics.Code.punctuation, SettingsMetrics.Code.type,
            SettingsMetrics.Code.property, SettingsMetrics.Code.number, SettingsMetrics.Code.string, SettingsMetrics.added, SettingsMetrics.removed,
        ].map { UInt32($0.red) << 16 | UInt32($0.green) << 8 | UInt32($0.blue) }, screens: "Settings, Theme", tolerance: 12),
    A953Allowed(
        reason: "code in the diff: the colors of code (Theme.Code) and of a change (add, del) over the wash of its line",
        place: "changes.diffRow"),
    A953Allowed(reason: "a terminal's text seen through the fade at its edge", place: "TerminalFadeView"),
    A953Allowed(
        reason:
            "the Status bar page's preview is the app's own bar, in the app's theme (Theme.style), which a Settings window drawn alone does not set; the screens of the dock check that bar",
        screens: "Settings, Status bar", place: "dock.statusBar"),
]

/// True when two colors are within `tolerance` in each channel.
func a953Near(_ a: UInt32, _ b: UInt32, tolerance: Int = 6) -> Bool {
    for shift in [16, 8, 0] where abs(Int((a >> UInt32(shift)) & 0xff) - Int((b >> UInt32(shift)) & 0xff)) > tolerance { return false }
    return true
}

/// The reason a region may keep its colors, or nil: one of its most frequent colors is an allowed one (the
/// inside of a stroke of text is its color; the edges are smoothed).
@MainActor
func a953Reason(screen: String, place: String, colors: [UInt32]) -> String? {
    a953Allowed.first { allowed in
        guard screen.hasPrefix(allowed.screens), allowed.place.isEmpty || place.contains(allowed.place) else { return false }
        return allowed.colors.isEmpty
            || allowed.colors.contains { color in colors.contains { a953Near(color, $0, tolerance: allowed.tolerance) || a953Shaded($0, color) } }
    }?.reason
}

/// True when `color` is `allowed` under a shadow or a scrim: the same color, darker by one factor in each channel.
func a953Shaded(_ color: UInt32, _ allowed: UInt32) -> Bool {
    stride(from: 0.3, through: 0.98, by: 0.02).contains { factor in
        func part(_ shift: UInt32) -> UInt32 { UInt32((Double((allowed >> shift) & 0xff) * factor).rounded()) }
        return a953Near(color, part(16) << 16 | part(8) << 8 | part(0), tolerance: 3)
    }
}

/// A finding's name in the lists: its screen, its place, and its color to 4 bits a channel.
func a953Key(screen: String, place: String, color: UInt32) -> String {
    let coarse = String(format: "#%x%x%x", (color >> 20) & 0xf, (color >> 12) & 0xf, (color >> 4) & 0xf)
    return "\(screen) | \(place) | \(coarse)"
}

// MARK: - Today's findings (the ratchet)

/// A region found today, by its name (`a953Key`), with why it keeps its color. Each is "to fix" by the card
/// that holds its file: a new one fails, and one that is fixed only prints a note to take it off.
struct A953Known {
    var key: String
    var reason: String
}

let a953ScreensToFix: [A953Known] = [
    A953Known(
        key: "Get started | GSMiniWindow in getStarted.page | #d95",
        reason: "to fix (A940, Onboarding/): the welcome's small window marks its first line in GS.apricot, #f2a65a written by hand (GetStartedParts.swift:31)"),
]

/// A color written in a view's source, found today: its file (under Sources/PitwallMacUI), what the scan
/// matched, how many times, and why.
struct A953SourceKnown {
    var file: String
    var match: String
    var count: Int
    var reason: String
}

let a953SourcesKnown: [A953SourceKnown] = [
    A953SourceKnown(
        file: "Work/WorkspaceListView.swift", match: "NSColor.black", count: 2,
        reason: "allowed: the alpha mask that fades the end of a long name (black at 0 to 1): its colors are never seen"),
    A953SourceKnown(
        file: "Onboarding/GetStartedView.swift", match: "NSColor(srgbRed:", count: 2,
        reason:
            "one allowed: the lights of the small window, a picture of the window's lights; one to fix (A940): a wash of removed lines, #e5857b at 12 percent, where Theme.Color.del is the theme's"),
    A953SourceKnown(
        file: "Onboarding/GetStartedView.swift", match: "NSColor(white:", count: 1,
        reason: "to fix (A940): a field of the small window, black at 25 percent"),
    A953SourceKnown(
        file: "Onboarding/GetStartedParts.swift", match: "NSColor(srgbRed:", count: 3,
        reason: "to fix (A940): GS.green #7bc58f, GS.warm #e9c29c and GS.apricot #f2a65a, the Get started tab's own colors"),
    A953SourceKnown(
        file: "Onboarding/GetStartedParts.swift", match: "NSColor.white", count: 1,
        reason: "to fix (A940): the main button's hover, the text mixed with white"),
    A953SourceKnown(
        file: "Pairing/PairingController.swift", match: "NSColor.black", count: 1,
        reason: "to fix (A911): a sheet's scrim, black at 60 percent, written by hand here and in WorkController (no token holds it)"),
    A953SourceKnown(
        file: "Work/WorkController.swift", match: "NSColor.black", count: 1,
        reason: "to fix (A926, A927): the scrim of SheetOverlay, black at 60 percent (see PairingController)"),
    A953SourceKnown(
        file: "Chat/ComposerView.swift", match: "NSColor.black", count: 1,
        reason: "to fix (A951): the shadow of the composer's menu, black, where the theme has its shadows (StyleTokens.cardShadow)"),
]

// MARK: - The checks

/// The themes differ in every color and share their shape: so a region that keeps its color, in the same
/// place in the three, was not drawn from the theme.
@MainActor @Test func a953_theThemesDifferInEveryColorAndShareTheirShape() throws {
    let themes = try a953Themes.map { try #require(Themes.named($0)) }
    #expect(Set(themes.map(\.shape)).count == 1, "one shape, so one layout")
    for (a, b) in [(0, 1), (0, 2), (1, 2)] {
        for key in ColorKey.allCases {
            let x = themes[a].colors[key]
            let y = themes[b].colors[key]
            let apart = max(abs(Int(x.red) - Int(y.red)), abs(Int(x.green) - Int(y.green)), abs(Int(x.blue) - Int(y.blue)))
            #expect(apart >= 14, "\(themes[a].id) and \(themes[b].id) are \(apart) apart in \(key)")
        }
    }
}

@MainActor @Test func a953_noScreenKeepsAColorWrittenByHand() throws {
    var found: [String: (box: NSRect, colors: Set<String>, regions: Int)] = [:]
    for screen in a953Screens() {
        let drawings = try a953Themes.map { try screen.draw($0) }
        for region in a953KeptRegions(drawings.map(\.bitmap)) {
            let spot = a953Place(at: NSPoint(x: region.frame.midX, y: region.frame.midY), in: drawings[0].root)
            // Behind a sheet's scrim is the dock, which the screens without a sheet check.
            guard !spot.behindScrim else { continue }
            let place = a953Name(spot.view)
            guard a953Reason(screen: screen.name, place: place, colors: region.colors) == nil else { continue }
            let key = a953Key(screen: screen.name, place: place, color: region.color)
            var entry = found[key] ?? (region.frame, [], 0)
            entry.box = entry.box.union(region.frame)
            entry.colors.insert(region.hex)
            entry.regions += 1
            found[key] = entry
        }
        withExtendedLifetime(drawings) {}
    }
    let known = Set(a953ScreensToFix.map(\.key))
    for (key, entry) in found.sorted(by: { $0.key < $1.key }) where !known.contains(key) {
        let box = entry.box
        Issue.record(
            Comment(
                rawValue:
                    "a color written by hand: \(key) keeps \(entry.colors.sorted().joined(separator: ", ")) in \(entry.regions) places within x \(Int(box.minX)), y \(Int(box.minY)), \(Int(box.width)) by \(Int(box.height)) points from the window's top left, the same in \(a953Themes.joined(separator: ", ")). Draw it from the theme (Theme.Color, the style's tokens), or name it in a953Allowed with its reason."
            ))
    }
    for gone in a953ScreensToFix where found[gone.key] == nil {
        print("A953: \(gone.key) keeps its color no more: take it off a953ScreensToFix")
    }
}

/// What the scan of the sources looks for: a color written in a view.
let a953SourcePattern =
    #"NSColor\((?:red|calibratedRed|deviceRed|srgbRed|displayP3Red|white|calibratedWhite|deviceWhite|hue|calibratedHue|deviceHue|srgbHex):|(?<![A-Za-z.])Color\((?:red|white|hue|\.sRGB|\.displayP3)|#colorLiteral|NSColor\.(?:system[A-Z][A-Za-z]*|white|black|red|green|blue|yellow|orange|purple|brown|gray|lightGray|darkGray|cyan|magenta|labelColor|secondaryLabelColor|tertiaryLabelColor|quaternaryLabelColor|textColor|controlAccentColor|windowBackgroundColor|controlBackgroundColor|selectedContentBackgroundColor|separatorColor)\b|(?<![A-Za-z.])Color\.(?:white|black|red|green|blue|yellow|orange|purple|gray|primary|secondary|accentColor)\b|CGColor\((?:red|gray|srgbRed|genericGrayGamma2_2Gray):|CGColor\.(?:white|black)\b|(?:foregroundStyle|foregroundColor|fill|stroke|background|tint|color:)\(?\s*\.(?:white|black)\b"#

/// The files that make the colors, which the scan leaves out: `Theme.swift`, `Style/`, and the metrics files.
func a953MakesTokens(_ file: String) -> Bool {
    file == "Theme.swift" || file.hasPrefix("Style/") || file.hasSuffix("Metrics.swift")
}

@MainActor @Test func a953_noViewWritesAColorInItsSource() throws {
    let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/PitwallMacUI")
    let pattern = try NSRegularExpression(pattern: a953SourcePattern)
    let walker = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
    var found: [String: [String]] = [:]
    var files = 0
    for case let url as URL in walker where url.pathExtension == "swift" {
        let file = String(url.path.dropFirst(sources.path.count + 1))
        guard !a953MakesTokens(file) else { continue }
        files += 1
        let text = try String(contentsOf: url, encoding: .utf8)
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            guard !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") else { continue }
            let string = String(line)
            for match in pattern.matches(in: string, range: NSRange(string.startIndex..., in: string)) {
                guard let range = Range(match.range, in: string) else { continue }
                found["\(file) | \(string[range])", default: []].append("\(file):\(index + 1): \(string.trimmingCharacters(in: .whitespaces))")
            }
        }
    }
    #expect(files > 100, "the sources were read (\(files) files)")
    let known = Dictionary(a953SourcesKnown.map { ("\($0.file) | \($0.match)", $0) }, uniquingKeysWith: { first, _ in first })
    for (key, lines) in found.sorted(by: { $0.key < $1.key }) {
        let listed = known[key]?.count ?? 0
        if lines.count > listed {
            Issue.record(
                Comment(
                    rawValue:
                        "a color written in a view: \(lines.count) of \(key), \(listed) listed in a953SourcesKnown:\n\(lines.joined(separator: "\n"))\nDraw it from the theme (Theme.Color, the style's tokens), or list it with its reason."
                ))
        } else if lines.count < listed {
            print("A953: \(key) is \(lines.count), \(listed) listed: take the fixed ones off a953SourcesKnown")
        }
    }
    for entry in a953SourcesKnown where found["\(entry.file) | \(entry.match)"] == nil {
        print("A953: \(entry.file) | \(entry.match) is gone: take it off a953SourcesKnown")
    }
}
