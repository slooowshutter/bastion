import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of part 22, card A2201 (CONTRACTS-22.md section 4): the Notion parts in SwiftUI. Each tone's
// fill and words; a heading's count; a fold that opens and closes its content while its triangle
// turns; the segmented choices that report the one clicked; every part that takes a click, reached
// by its accessibility label; the page's column at 900, 1,400 and 2,000 wide; the spinner standing
// still with less motion; and a sheet of every part in the Notion theme and in Graphite, as pictures
// in apple/MacApp/.build/shots (a2201-parts-notion.png, a2201-parts-graphite.png).

// MARK: - Helpers

/// The Notion theme: the catalog's once it is there (CONTRACTS-22.md 2.2, built beside this card), else
/// its colors as the web's (`theme-explorer.tsx` 67) on a shape with flush panels.
private func a2201NotionTokens() throws -> StyleTokens {
    if let theme = Themes.named("notion") { return StyleTokens(ThemeLook(theme)) }
    func rgb(_ hex: String) throws -> RGB { try #require(RGB(hex: hex)) }
    let colors = ThemeColors(
        window: try rgb("#252525"), sheet: try rgb("#191919"), raised: try rgb("#262626"), text: try rgb("#d4d4d4"),
        soft: try rgb("#9b9b9b"), accent: try rgb("#2383e2"))
    let theme = ThemeDef(
        id: "notion", name: "Notion", note: "Notion's warm greys, flush panels and quiet tabs.", shape: .underline, colors: colors,
        display: .system, ui: nil)
    return StyleTokens(ThemeLook(theme))
}

private func a2201Graphite() throws -> StyleTokens {
    StyleTokens(ThemeLook(try #require(Themes.named("graphite"))))
}

/// `view` in `tokens` on the tab's color, in a window never shown, at `size`.
@MainActor
private func a2201Host(_ view: some View, tokens: StyleTokens, size: NSSize) -> (NSHostingView<AnyView>, NSWindow) {
    let hosting = NSHostingView(
        rootView: AnyView(
            view.notionTokens(tokens).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Color(tokens.work))))
    let window = host(hosting, size: size)
    a2201Settle(hosting)
    return (hosting, window)
}

/// Lets SwiftUI take a change of state (a click) and lay out again.
@MainActor
private func a2201Settle(_ view: NSView) {
    for _ in 0..<3 {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        view.layoutSubtreeIfNeeded()
    }
}

/// `view` drawn at `scale` pixels a point.
@MainActor
private func a2201Pixels(_ view: some View, tokens: StyleTokens, size: NSSize, scale: CGFloat = 2) throws -> NSBitmapImageRep {
    let (hosting, window) = a2201Host(view, tokens: tokens, size: size)
    defer { window.close() }
    let png = try Snapshotter.png(of: hosting, size: size, scale: scale)
    return try #require(NSBitmapImageRep(data: png))
}

/// The pixel at `x`, `y` (from the top left, in pixels) as 0 to 255 channels, as drawn: SwiftUI writes the sRGB
/// values of its colors into the picture as they are, so they are read with no change of color space.
private func a2201Pixel(_ bitmap: NSBitmapImageRep, _ x: Int, _ y: Int) -> (red: Int, green: Int, blue: Int)? {
    guard x >= 0, y >= 0, x < bitmap.pixelsWide, y < bitmap.pixelsHigh, bitmap.samplesPerPixel >= 3 else { return nil }
    var samples = [Int](repeating: 0, count: bitmap.samplesPerPixel)
    bitmap.getPixel(&samples, atX: x, y: y)
    return (samples[0], samples[1], samples[2])
}

private func a2201Near(_ pixel: (red: Int, green: Int, blue: Int)?, _ rgb: RGB, tolerance: Int = 3) -> Bool {
    guard let pixel else { return false }
    return abs(pixel.red - Int(rgb.red)) <= tolerance && abs(pixel.green - Int(rgb.green)) <= tolerance
        && abs(pixel.blue - Int(rgb.blue)) <= tolerance
}

/// One element that assistive apps read. SwiftUI's elements answer the methods of `NSAccessibility` without
/// declaring the protocol, so they are asked by name.
@MainActor
private struct A2201Node {
    let object: AnyObject

    var children: [A2201Node] { ((object.accessibilityChildren?() ?? nil) ?? []).map { A2201Node(object: $0 as AnyObject) } }
    /// What it says: its label, or the words of a text (its value).
    var words: String? {
        if let label = object.accessibilityLabel?() ?? nil, !label.isEmpty { return label }
        let value: (() -> Any?)? = object.accessibilityValue
        return (value?() ?? nil) as? String
    }
    var role: NSAccessibility.Role? { object.accessibilityRole?() ?? nil }
    var selected: Bool { object.isAccessibilitySelected?() ?? false }
    var enabled: Bool { object.isAccessibilityEnabled?() ?? false }
    /// On the screen's coordinates: y grows up.
    var frame: NSRect { object.accessibilityFrame?() ?? .zero }
    func press() -> Bool { object.accessibilityPerformPress?() ?? false }
}

/// Every element under `root`, the root first.
@MainActor
private func a2201Nodes(_ root: NSView) -> [A2201Node] {
    var out: [A2201Node] = []
    var queue = [A2201Node(object: root)]
    while !queue.isEmpty {
        let next = queue.removeFirst()
        out.append(next)
        queue += next.children
    }
    return out
}

/// The elements under `root` that say `words`.
@MainActor
private func a2201Saying(_ root: NSView, _ words: String) -> [A2201Node] {
    a2201Nodes(root).filter { $0.words == words }
}

/// `body` while the app is read as by VoiceOver (`AXEnhancedUserInterface`): only then does SwiftUI make the
/// elements of its views. The app's own value is back after, at once.
@MainActor
private func a2201Reading<T>(_ root: NSView, _ body: () throws -> T) throws -> T {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    for _ in 0..<100 where (root.accessibilityChildren() ?? []).isEmpty {
        a2201Settle(root)
    }
    return try body()
}

/// `body` with less motion (the owner's "Motion" set to Less), the app's own back after, at once.
@MainActor
private func a2201Still<T>(_ body: () throws -> T) throws -> T {
    let suite = "a2201-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let still = AppearanceSettings(defaults: defaults)
    still.motion = .less
    let app = AppearanceSettings.current
    AppearanceSettings.current = still
    defer {
        AppearanceSettings.current = app
        defaults.removePersistentDomain(forName: suite)
    }
    return try body()
}

/// What a test's clicks said, in order.
@MainActor
private final class A2201Said {
    var said: [String] = []
}

/// One at a time: some of these tests put their own Motion in front of the app's while SwiftUI draws, so
/// none of them may run inside another.
@Suite(.serialized)
struct A2201NotionPartsTests {
    // MARK: - Tones

    /// The web's `tones` (notion.tsx): the fill, the dot and the wash of each, as hex and alpha.
    private let a2201WebTones: [NotionTone: (fill: String, fillAlpha: Double, dot: String, wash: String, washAlpha: Double)] = [
        .default: ("#ffffff", 0.094, "#9b9b9b", "#ffffff", 0.035),
        .gray: ("#4a4a4a", 1, "#9b9b9b", "#9b9b9b", 0.1),
        .blue: ("#28456c", 1, "#5b9be6", "#5b9be6", 0.11),
        .green: ("#2b593f", 1, "#64b886", "#64b886", 0.1),
        .orange: ("#854c1d", 1, "#e99a5c", "#e99a5c", 0.11),
        .yellow: ("#89632a", 1, "#e2b455", "#e2b455", 0.1),
        .red: ("#6e3630", 1, "#ee6f66", "#ee6f66", 0.1),
        .purple: ("#492f64", 1, "#ae85e0", "#ae85e0", 0.11),
    ]

    @Test func a2201_eachToneHasNotionsColors() throws {
        #expect(NotionTone.allCases.map(\.rawValue) == ["default", "gray", "blue", "green", "orange", "yellow", "red", "purple"])
        for tone in NotionTone.allCases {
            let web = try #require(a2201WebTones[tone])
            #expect(tone.fill == NotionPaint(try #require(RGB(hex: web.fill)), web.fillAlpha), "the fill of \(tone)")
            #expect(tone.dot == NotionPaint(try #require(RGB(hex: web.dot))), "the dot of \(tone)")
            #expect(tone.wash == NotionPaint(try #require(RGB(hex: web.wash)), web.washAlpha), "the wash of \(tone)")
        }
        #expect(NotionTone.text == NotionPaint(RGB(red: 255, green: 255, blue: 255), 0.88), "white at 88% on every tag")
    }

    @MainActor @Test func a2201_aTagIsDrawnInItsTonesFillWithWhiteWords() throws {
        let tokens = try a2201NotionTokens()
        for tone in NotionTone.allCases {
            let bitmap = try a2201Pixels(NotionTag("Building", tone: tone), tokens: tokens, size: NSSize(width: 120, height: 30))
            // The fill, in the tag's padding at the left, halfway down: the tone over the tab's color.
            let fill = RGB.mix(tone.fill.rgb, tokens.work, tone.fill.alpha)
            #expect(a2201Near(a2201Pixel(bitmap, 6, 21), fill), "the fill of \(tone): \(String(describing: a2201Pixel(bitmap, 6, 21))), not \(fill.hex)")
            // The words: their brightest pixel is white at 88% over the fill.
            var brightest = (red: 0, green: 0, blue: 0)
            for y in 8..<34 {
                for x in 12..<110 {
                    if let pixel = a2201Pixel(bitmap, x, y), pixel.red + pixel.green + pixel.blue > brightest.red + brightest.green + brightest.blue {
                        brightest = pixel
                    }
                }
            }
            let words = RGB.mix(NotionTone.text.rgb, fill, NotionTone.text.alpha)
            #expect(a2201Near(brightest, words, tolerance: 8), "the words of \(tone): \(brightest), not \(words.hex)")
        }
    }

    // MARK: - The heading

    @MainActor @Test func a2201_aHeadingSaysItsCountFaintBesideIt() throws {
        let tokens = try a2201NotionTokens()
        let (counted, window) = a2201Host(NotionHeading("Needs you", count: 12), tokens: tokens, size: NSSize(width: 300, height: 40))
        defer { window.close() }
        let (plain, other) = a2201Host(NotionHeading("Workspaces"), tokens: tokens, size: NSSize(width: 300, height: 40))
        defer { other.close() }
        try a2201Reading(counted) {
            let heading = try #require(a2201Saying(counted, "Needs you, 12").first, "the title, then its count")
            #expect(heading.role == NSAccessibility.Role(rawValue: "AXHeading"), "a heading: \(String(describing: heading.role))")
        }
        try a2201Reading(plain) {
            #expect(a2201Saying(plain, "Workspaces").count == 1, "no count, no number in its label")
        }

        // The count is drawn right of the title, in the faint color: never brighter than it.
        @MainActor func drawn(_ heading: NotionHeading) throws -> NSBitmapImageRep {
            try a2201Pixels(heading, tokens: tokens, size: NSSize(width: 300, height: 40))
        }
        func inked(_ pixel: (red: Int, green: Int, blue: Int)?) -> Bool { !a2201Near(pixel, tokens.work, tolerance: 12) }
        let title = try drawn(NotionHeading("Needs you"))
        let titleEnd = (0..<title.pixelsWide).last { x in (0..<title.pixelsHigh).contains { inked(a2201Pixel(title, x, $0)) } } ?? 0
        #expect(titleEnd > 100, "the title is drawn (to \(titleEnd))")
        let both = try drawn(NotionHeading("Needs you", count: 12))
        var brightest = (red: 0, green: 0, blue: 0)
        var ink = 0
        for x in (titleEnd + 6)..<both.pixelsWide {
            for y in 0..<both.pixelsHigh {
                guard let pixel = a2201Pixel(both, x, y), inked(pixel) else { continue }
                ink += 1
                if pixel.red > brightest.red { brightest = pixel }
            }
        }
        #expect(ink > 40, "the count is drawn right of the title (\(ink) pixels)")
        #expect(a2201Near(brightest, tokens.faint, tolerance: 8), "in the faint color: \(brightest), not \(tokens.faint.hex)")
    }

    // MARK: - The fold

    /// A group as the Data page draws it: a heading that takes the click, its triangle, and what it folds.
    private struct A2201FoldHost: View {
        @State private var open = false

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    open.toggle()
                } label: {
                    HStack(spacing: 6) {
                        NotionCaret(open: open)
                        Text("Postgres")
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Postgres")
                NotionFold(open: open) {
                    Text("fitfight, Supabase Postgres").frame(height: 44)
                }
                Text("Redis")
            }
        }
    }

    @MainActor @Test func a2201_aFoldOpensAndClosesItsContentInPlace() throws {
        try a2201Still {
            let tokens = try a2201NotionTokens()
            let (view, window) = a2201Host(A2201FoldHost(), tokens: tokens, size: NSSize(width: 400, height: 200))
            defer { window.close() }
            try a2201Reading(view) { try a2201FoldOpensAndCloses(view) }
        }
    }

    @MainActor
    private func a2201FoldOpensAndCloses(_ view: NSView) throws {
        let content = "fitfight, Supabase Postgres"
        #expect(a2201Saying(view, content).isEmpty, "closed, its content is not there")
        let closedRedis = try #require(a2201Saying(view, "Redis").first).frame

        #expect(try #require(a2201Saying(view, "Postgres").first).press())
        a2201Settle(view)
        #expect(a2201Saying(view, content).count == 1, "open, its content is there")
        let openRedis = try #require(a2201Saying(view, "Redis").first).frame
        #expect(abs(abs(openRedis.minY - closedRedis.minY) - 44) < 1, "what is under it moved by the content's height: \(closedRedis.minY) to \(openRedis.minY)")

        #expect(try #require(a2201Saying(view, "Postgres").first).press())
        a2201Settle(view)
        #expect(a2201Saying(view, content).isEmpty, "closed again, its content is gone")
        #expect(abs(try #require(a2201Saying(view, "Redis").first).frame.minY - closedRedis.minY) < 1, "and takes no room")
    }

    /// The heights a fold took, as it drew them, and whether it is open.
    @MainActor
    private final class A2201Heights: ObservableObject {
        @Published var open = false
        var seen: [CGFloat] = []
    }

    private struct A2201HeightsHost: View {
        @ObservedObject var heights: A2201Heights

        var body: some View {
            VStack(spacing: 0) {
                NotionFold(open: heights.open) { Color.clear.frame(height: 100) }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights.seen.append($0) }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    @MainActor @Test func a2201_withMotionTheFoldGrowsAndShrinksOverTime() throws {
        let suite = "a2201-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let full = AppearanceSettings(defaults: defaults)
        full.motion = .full
        let app = AppearanceSettings.current
        AppearanceSettings.current = full
        defer {
            AppearanceSettings.current = app
            defaults.removePersistentDomain(forName: suite)
        }
        let heights = A2201Heights()
        let view = NSHostingView(rootView: A2201HeightsHost(heights: heights))
        let window = host(view, size: NSSize(width: 200, height: 300))
        defer { window.close() }
        a2201Settle(view)
        // 0.5 s for each way, more than the 0.18 s of the fold.
        func wait() {
            for _ in 0..<25 { a2201Settle(view) }
        }
        heights.open = true
        wait()
        let opening = heights.seen
        #expect(opening.last == 100, "open: \(opening)")
        #expect(opening.contains { $0 > 0 && $0 < 100 }, "it grew through the heights between: \(opening)")
        heights.seen = []
        heights.open = false
        wait()
        #expect(heights.seen.last == 0, "closed: \(heights.seen)")
        #expect(heights.seen.contains { $0 > 0 && $0 < 100 }, "it shrank through the heights between, in place: \(heights.seen)")
    }

    /// The middle of the triangle's pixels, as shares of the square of 20 it sits in (0.5 is the middle).
    @MainActor
    private func a2201CaretMiddle(open: Bool, tokens: StyleTokens) throws -> (x: Double, y: Double) {
        let scale: CGFloat = 10
        let bitmap = try a2201Pixels(NotionCaret(open: open), tokens: tokens, size: NSSize(width: 20, height: 20), scale: scale)
        var sumX = 0.0
        var sumY = 0.0
        var count = 0.0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide where a2201Near(a2201Pixel(bitmap, x, y), tokens.soft, tolerance: 4) {
                sumX += Double(x)
                sumY += Double(y)
                count += 1
            }
        }
        #expect(count > 100, "the triangle is drawn in the quiet text color (\(count) pixels)")
        let side = Double(bitmap.pixelsWide)
        return (sumX / max(1, count) / side, sumY / max(1, count) / side)
    }

    @MainActor @Test func a2201_theFoldTriangleTurnsDownWhenOpen() throws {
        try a2201Still {
            let tokens = try a2201NotionTokens()
            let closed = try a2201CaretMiddle(open: false, tokens: tokens)
            #expect(closed.x < 0.47 && abs(closed.y - 0.5) < 0.02, "closed, it points right: \(closed)")
            let open = try a2201CaretMiddle(open: true, tokens: tokens)
            #expect(open.y < 0.47 && abs(open.x - 0.5) < 0.02, "open, it points down: \(open)")
        }
    }

    // MARK: - Choices and clicks

    private struct A2201SegmentedHost: View {
        let said: A2201Said
        @State private var value = "kind"

        var body: some View {
            NotionSegmented("Group by", options: [.init("kind", "By kind"), .init("file", "By file")], value: value) { choice in
                value = choice
                said.said.append(choice)
            }
        }
    }

    @MainActor @Test func a2201_theSegmentedChoicesReportTheOneClicked() throws {
        let tokens = try a2201NotionTokens()
        let said = A2201Said()
        let (view, window) = a2201Host(A2201SegmentedHost(said: said), tokens: tokens, size: NSSize(width: 300, height: 40))
        defer { window.close() }
        try a2201Reading(view) { try a2201ChoosesByFile(view, said) }
    }

    @MainActor
    private func a2201ChoosesByFile(_ view: NSView, _ said: A2201Said) throws {
        #expect(a2201Saying(view, "Group by").count == 1, "the group says what it chooses")
        #expect(try #require(a2201Saying(view, "By kind").first).selected, "the one in front is selected")
        #expect(try #require(a2201Saying(view, "By file").first).selected == false)

        #expect(try #require(a2201Saying(view, "By file").first).press())
        a2201Settle(view)
        #expect(said.said == ["file"], "the click reports its choice")
        #expect(try #require(a2201Saying(view, "By file").first).selected, "and it comes in front")
        #expect(try #require(a2201Saying(view, "By kind").first).selected == false)
    }

    /// Every part that takes a click: the three kinds of button, large and small, one with an icon, one that
    /// cannot be clicked, the actions of a callout, and the segmented choices.
    private struct A2201Clickables: View {
        let said: A2201Said

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    NotionButton("Allow", kind: .primary) { said.said.append("Allow") }
                    NotionButton("Deny") { said.said.append("Deny") }
                    NotionButton("Set aside", kind: .ghost) { said.said.append("Set aside") }
                }
                HStack {
                    NotionButton("Looks good", kind: .primary, small: true) { said.said.append("Looks good") }
                    NotionButton("Done", small: true) { said.said.append("Done") }
                    NotionButton("Open Needs you", kind: .ghost, small: true) { said.said.append("Open Needs you") }
                    NotionButton("New connection", kind: .primary) {
                        Image(systemName: "plus")
                    } action: {
                        said.said.append("New connection")
                    }
                    NotionButton("Connect", kind: .primary) { said.said.append("Connect") }.disabled(true)
                }
                NotionCallout(tone: .red) {
                    Image(systemName: "exclamationmark.circle")
                } content: {
                    Text("Could not connect")
                } actions: {
                    NotionButton("Try again") { said.said.append("Try again") }
                    NotionButton("Send to agent", kind: .ghost) { said.said.append("Send to agent") }
                }
                NotionSegmented("Group by", options: [.init("kind", "By kind"), .init("file", "By file")], value: "kind") {
                    said.said.append($0)
                }
            }
        }
    }

    @MainActor @Test func a2201_everyClickablePartIsReachedByItsLabel() throws {
        let tokens = try a2201NotionTokens()
        let said = A2201Said()
        let (view, window) = a2201Host(A2201Clickables(said: said), tokens: tokens, size: NSSize(width: 900, height: 300))
        defer { window.close() }
        try a2201Reading(view) { try a2201PressesEach(view, said) }
    }

    @MainActor
    private func a2201PressesEach(_ view: NSView, _ said: A2201Said) throws {
        let labels = ["Allow", "Deny", "Set aside", "Looks good", "Done", "Open Needs you", "New connection", "Try again", "Send to agent"]
        for label in labels {
            let found = a2201Saying(view, label)
            #expect(found.count == 1, "one \(label)")
            let button = try #require(found.first)
            #expect(button.role == .button, "\(label) is a button")
            #expect(button.press(), "\(label) takes the press")
        }
        for (label, choice) in [("By kind", "kind"), ("By file", "file")] {
            let button = try #require(a2201Saying(view, label).first)
            #expect(button.role == .button || button.role == .radioButton, "\(label) is a choice")
            #expect(button.press(), "\(label) takes the press")
            #expect(said.said.last == choice)
        }
        #expect(said.said == labels + ["kind", "file"], "each press clicked its own part: \(said.said)")

        // The button that cannot be clicked is there, and says so; a press does nothing.
        let connect = try #require(a2201Saying(view, "Connect").first)
        #expect(connect.enabled == false, "Connect cannot be clicked")
        _ = connect.press()
        a2201Settle(view)
        #expect(!said.said.contains("Connect"))
    }

    @MainActor @Test func a2201_onTheAccentTheWordsAreWhiteOrTheWindowsColor() throws {
        let notion = try a2201NotionTokens()
        #expect(NotionButton<EmptyView>.onAccent(notion) == RGB(red: 255, green: 255, blue: 255), "white on Notion's deep blue")
        let graphite = try a2201Graphite()
        #expect(NotionButton<EmptyView>.onAccent(graphite) == graphite.window, "the window's color on Graphite's light sand")
    }

    // MARK: - The page

    /// The place of a page's column, as the page lays it out.
    @MainActor
    private final class A2201Column {
        var frame = CGRect.zero
    }

    @MainActor @Test func a2201_thePageColumnIsCenteredWithFourPercentAtEachSide() throws {
        let tokens = try a2201NotionTokens()
        // 4% at each side, between 20 and 56; the column up to 1,120.
        for (width, inset, column) in [(900.0, 36.0, 828.0), (1400.0, 56.0, 1120.0), (2000.0, 56.0, 1120.0), (400.0, 20.0, 360.0)] {
            #expect(abs(NotionPage<EmptyView>.inset(width: width) - inset) < 0.001, "the side at \(width)")
            #expect(abs(NotionPage<EmptyView>.column(width: width) - column) < 0.001, "the column at \(width)")
            let place = A2201Column()
            let page = NotionPage(tokens: tokens) {
                Color.clear.frame(height: 40)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place.frame = $0 }
            }
            let (view, window) = a2201Host(page, tokens: tokens, size: NSSize(width: width, height: 300))
            defer { window.close() }
            a2201Settle(view)
            #expect(abs(place.frame.width - column) < 0.5, "laid out \(place.frame.width) wide at \(width), not \(column)")
            #expect(abs(place.frame.minX - (width - column) / 2) < 0.5, "centered at \(width): \(place.frame.minX)")
            #expect(abs(place.frame.minY - NotionMetrics.pageTop) < 0.5, "28 above the first line: \(place.frame.minY)")
        }
    }

    // MARK: - Motion

    @MainActor @Test func a2201_withLessMotionTheSpinnerStandsStillArcOnTop() throws {
        try a2201Still {
            let tokens = try a2201NotionTokens()
            @MainActor func arc() throws -> (top: Int, bottom: Int, png: Data?) {
                let bitmap = try a2201Pixels(NotionSpinner(), tokens: tokens, size: NSSize(width: 12, height: 12), scale: 10)
                var top = 0
                var bottom = 0
                for y in 0..<bitmap.pixelsHigh {
                    for x in 0..<bitmap.pixelsWide where a2201Near(a2201Pixel(bitmap, x, y), tokens.text, tolerance: 10) {
                        if y < bitmap.pixelsHigh / 2 { top += 1 } else { bottom += 1 }
                    }
                }
                return (top, bottom, bitmap.representation(using: .png, properties: [:]))
            }
            let first = try arc()
            #expect(first.top > 50 && first.bottom == 0, "the arc in the text color is on top: \(first.top) above, \(first.bottom) under")
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            #expect(try arc().png == first.png, "and stays there")
        }
    }

    // MARK: - The sheet of every part

    /// Lucide's icons that the sheet shows, on their grid of 24 (lucide-react), stroked at 1.75 as the web.
    private struct A2201Lucide: Shape {
        let draw: @Sendable (inout SettingsPen) -> Void

        func path(in rect: CGRect) -> Path {
            var pen = SettingsPen(rect: rect)
            draw(&pen)
            return pen.path
        }

        func icon(_ size: CGFloat) -> some View {
            stroke(style: StrokeStyle(lineWidth: 1.75 * size / 24, lineCap: .round, lineJoin: .round)).frame(width: size, height: size)
        }

        static let circleAlert = A2201Lucide { pen in
            pen.circle(12, 12, 10)
            pen.move(12, 8)
            pen.line(12, 12)
            pen.dot(12, 16)
        }
        static let lock = A2201Lucide { pen in
            pen.rect(3, 11, 18, 11, radius: 2)
            pen.move(7, 11)
            pen.line(7, 7)
            pen.arc(5, sweep: true, 17, 7)
            pen.line(17, 11)
        }
        static let power = A2201Lucide { pen in
            pen.move(12, 2)
            pen.line(12, 12)
            pen.move(18.4, 6.6)
            pen.arc(9, large: true, sweep: true, 5.63, 6.64)
        }
        static let rotate = A2201Lucide { pen in
            pen.move(21, 12)
            pen.arc(9, large: true, sweep: true, 12, 3)
            pen.curve(14.52, 3, 16.93, 4, 18.74, 5.74)
            pen.line(21, 8)
            pen.move(21, 3)
            pen.line(21, 8)
            pen.line(16, 8)
        }
        static let plus = A2201Lucide { pen in
            pen.move(5, 12)
            pen.line(19, 12)
            pen.move(12, 5)
            pen.line(12, 19)
        }
        static let play = A2201Lucide { pen in
            pen.move(6, 3)
            pen.line(20, 12)
            pen.line(6, 21)
            pen.close()
        }
        static let check = A2201Lucide { pen in
            pen.circle(12, 12, 10)
            pen.move(9, 12)
            pen.line(11, 14)
            pen.line(15, 10)
        }
        static let info = A2201Lucide { pen in
            pen.circle(12, 12, 10)
            pen.move(12, 16)
            pen.line(12, 12)
            pen.dot(12, 8)
        }
        static let pause = A2201Lucide { pen in
            pen.circle(12, 12, 10)
            pen.move(10, 15)
            pen.line(10, 9)
            pen.move(14, 15)
            pen.line(14, 9)
        }
        static let todo = A2201Lucide { pen in
            pen.rect(3, 5, 6, 6, radius: 1)
            pen.move(3, 17)
            pen.line(5, 19)
            pen.line(9, 15)
            for y: CGFloat in [6, 12, 18] {
                pen.move(13, y)
                pen.line(21, y)
            }
        }
        static let archive = A2201Lucide { pen in
            pen.rect(2, 3, 20, 5, radius: 1)
            pen.move(4, 8)
            pen.line(4, 19)
            pen.arc(2, sweep: false, 6, 21)
            pen.line(18, 21)
            pen.arc(2, sweep: false, 20, 19)
            pen.line(20, 8)
            pen.move(10, 12)
            pen.line(14, 12)
        }
    }

    /// Every part in every tone, every kind of button, a fold open and one closed, a status at work: the
    /// sheet of the pictures, built as a page would be.
    private struct A2201Sheet: View {
        @Environment(\.notionTokens) private var tokens

        private func words(_ text: String, _ size: CGFloat = NotionMetrics.rowFont, soft: Bool = false) -> some View {
            Text(text).font(tokens.ui(size)).foregroundStyle(Color(soft ? tokens.soft : tokens.text))
        }

        private func code(_ text: String) -> some View {
            Text(text).font(tokens.mono(NotionMetrics.codeFont))
        }

        private func group(_ title: String, count: Int, open: Bool) -> some View {
            HStack(spacing: 6) {
                NotionCaret(open: open)
                Text(title).font(tokens.ui(NotionMetrics.rowFont, .medium)).foregroundStyle(Color(tokens.text))
                Text("\(count)").font(tokens.ui(13.5)).monospacedDigit().foregroundStyle(Color(tokens.faint))
            }
            .padding(.leading, 4)
            .padding(.trailing, 8)
            .frame(height: 32)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                // The line at the top, as Home starts.
                HStack(alignment: .center) {
                    Text("Sunday 15 November, 6:42 PM")
                        .font(tokens.ui(NotionMetrics.lineFont, .semibold)).tracking(-0.18).foregroundStyle(Color(tokens.text))
                    Spacer()
                    NotionStatus("6 agents at work", tone: .blue, busy: true)
                }
                HStack(spacing: 8) {
                    words("Since you looked at 4:05 PM", soft: true).padding(.trailing, 2)
                    NotionStatus("11 done", tone: .green)
                    NotionStatus("1 need you", tone: .orange)
                    NotionStatus("2 failed", tone: .red)
                }
                .padding(.top, 8)

                NotionHeading("Tags", count: NotionTone.allCases.count).padding(.top, NotionMetrics.partGap)
                HStack(spacing: 8) {
                    NotionTag("Default")
                    NotionTag("Gray", tone: .gray)
                    NotionTag("Building", tone: .blue)
                    NotionTag("Merged", tone: .green)
                    NotionTag("Waits on you", tone: .orange)
                    NotionTag("Paused", tone: .yellow)
                    NotionTag("Production", tone: .red)
                    NotionTag("In review", tone: .purple)
                }
                .padding(.top, NotionMetrics.headingGap)

                NotionHeading("Statuses", count: NotionTone.allCases.count + 1).padding(.top, NotionMetrics.partGap)
                HStack(spacing: 8) {
                    NotionStatus("Not running", tone: .default)
                    NotionStatus("Archived", tone: .gray)
                    NotionStatus("Connecting", tone: .blue, busy: true)
                    NotionStatus("Building", tone: .blue)
                    NotionStatus("Connected", tone: .green)
                    NotionStatus("Needs a password", tone: .orange)
                    NotionStatus("Paused", tone: .yellow)
                    NotionStatus("Could not connect", tone: .red)
                    NotionStatus("To do", tone: .purple)
                }
                .padding(.top, NotionMetrics.headingGap)

                NotionHeading("Callouts", count: NotionTone.allCases.count).padding(.top, NotionMetrics.partGap)
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        NotionCallout {
                            A2201Lucide.power.icon(18)
                        } content: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Not running").fontWeight(.medium)
                                code("docker compose up -d db").foregroundStyle(Color(tokens.soft))
                            }
                        } actions: {
                            NotionButton("Start", kind: .primary) { A2201Lucide.play.icon(NotionMetrics.buttonIcon) } action: {}
                        }
                        NotionCallout(tone: .blue) {
                            A2201Lucide.info.icon(18)
                        } content: {
                            Text("Building: writing the 20 design variants.")
                        }
                        NotionCallout(tone: .orange) {
                            A2201Lucide.lock.icon(18)
                        } content: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Needs a password").fontWeight(.medium)
                                Text("The address in .env.preview has no password for app. It is kept in the Keychain of Home Mac, never in a file.")
                                    .foregroundStyle(Color(tokens.soft))
                            }
                        }
                        NotionCallout(tone: .yellow) {
                            A2201Lucide.pause.icon(18)
                        } content: {
                            Text("Paused until the usage limit resets at 9:00 PM.")
                        }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        NotionCallout(tone: .red) {
                            A2201Lucide.circleAlert.icon(18)
                        } content: {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Could not connect").fontWeight(.medium)
                                code("no pg_hba.conf entry for host \"82.65.14.201\", user \"app\", no encryption")
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(tokens.window, alpha: 0.5)))
                            }
                        } actions: {
                            NotionButton("Try again") { A2201Lucide.rotate.icon(NotionMetrics.buttonIcon) } action: {}
                            NotionButton("Send to agent", kind: .ghost) {}
                        }
                        NotionCallout(tone: .green) {
                            A2201Lucide.check.icon(18)
                        } content: {
                            Text("Merged into main: Standings tie-break.")
                        }
                        NotionCallout(tone: .gray) {
                            A2201Lucide.archive.icon(18)
                        } content: {
                            Text("Archived 2 days ago. Nothing runs.")
                        }
                        NotionCallout(tone: .purple) {
                            A2201Lucide.todo.icon(18)
                        } content: {
                            Text("A task to do: update the Mac Mini to the new engine.")
                        } actions: {
                            NotionButton("Done", small: true) {}
                        }
                    }
                }
                .padding(.top, NotionMetrics.headingGap)

                NotionHeading("Buttons", count: NotionButtonKind.allCases.count).padding(.top, NotionMetrics.partGap)
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        NotionButton("Allow", kind: .primary) {}
                        NotionButton("Deny") {}
                        NotionButton("Set aside", kind: .ghost) {}
                        NotionButton("New connection", kind: .primary) { A2201Lucide.plus.icon(NotionMetrics.buttonIcon) } action: {}
                        NotionButton("Try again") { A2201Lucide.rotate.icon(NotionMetrics.buttonIcon) } action: {}
                    }
                    HStack(spacing: 6) {
                        NotionButton("Allow", kind: .primary, small: true) {}
                        NotionButton("Deny", small: true) {}
                        NotionButton("Looks good", kind: .ghost, small: true) {}
                        NotionButton("Connect", kind: .primary) {}.disabled(true)
                        NotionButton("Trying again…") {}.disabled(true)
                        NotionButton("Cancel", kind: .ghost) {}.disabled(true)
                    }
                }
                .padding(.top, NotionMetrics.headingGap)

                NotionHeading("Choices").padding(.top, NotionMetrics.partGap)
                HStack(spacing: 16) {
                    NotionSegmented("Group by", options: [.init("kind", "By kind"), .init("file", "By file")], value: "kind") { _ in }
                    NotionSegmented("Show", options: [.init("day", "Day"), .init("week", "Week"), .init("month", "Month")], value: "week") { _ in }
                }
                .padding(.top, NotionMetrics.headingGap)

                NotionHeading("Folds", count: 2).padding(.top, NotionMetrics.partGap)
                VStack(alignment: .leading, spacing: 4) {
                    group("Postgres", count: 5, open: true)
                    NotionFold(open: true) {
                        VStack(alignment: .leading, spacing: 20) {
                            NotionFacts([
                                NotionFact("Kind", "Postgres on Scaleway"),
                                NotionFact("Holds") { Text("Not known yet").foregroundStyle(Color(tokens.faint)) },
                                NotionFact("Found in") {
                                    HStack(spacing: 6) {
                                        code(".env.staging")
                                        code("DATABASE_URL").foregroundStyle(Color(tokens.soft))
                                    }
                                },
                                NotionFact("Address") { code("postgresql://app:••••@51.159.27.104:5432/fitfight") },
                                NotionFact("Edits", "Off. Edits off until you turn them on."),
                            ])
                            .frame(width: 460, alignment: .leading)
                            HStack(spacing: 10) {
                                NotionSpinner(size: 13, label: "Connecting")
                                words("Connecting…", NotionMetrics.bodyFont)
                            }
                        }
                        .padding(.leading, 30)
                        .padding(.top, 8)
                        .padding(.bottom, 12)
                    }
                    Rectangle().fill(tokens.lineShade).frame(height: 1)
                    group("Redis", count: 2, open: false)
                    NotionFold(open: false) {
                        words("Upstash Redis")
                    }
                    Rectangle().fill(tokens.lineShade).frame(height: 1)
                }
                .padding(.top, NotionMetrics.headingGap)
            }
        }
    }

    @MainActor @Test func a2201_aSheetOfEveryPartInNotionAndGraphite() throws {
        try a2201Still {
            for (name, tokens) in [("notion", try a2201NotionTokens()), ("graphite", try a2201Graphite())] {
                let width: CGFloat = 1100
                // The sheet's height at the page's column, so the picture ends under its last part.
                let measure = NSHostingView(rootView: A2201Sheet().notionTokens(tokens).frame(width: NotionPage<EmptyView>.column(width: width)))
                let height = NotionMetrics.pageTop + measure.fittingSize.height + 40
                let page = NotionPage(tokens: tokens) { A2201Sheet() }
                let (view, window) = a2201Host(page, tokens: tokens, size: NSSize(width: width, height: height))
                defer { window.close() }
                let png = try Snapshotter.png(of: view, size: NSSize(width: width, height: height))
                try png.write(to: shotsDir.appendingPathComponent("a2201-parts-\(name).png"))
                #expect(inkShare(of: png, background: tokens.work.color()) > 0.05, "the sheet in \(name) is drawn")
            }
        }
    }
}
