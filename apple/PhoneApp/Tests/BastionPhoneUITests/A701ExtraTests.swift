import Foundation
import SwiftUI
import Testing
@testable import BastionPhoneUI

#if os(macOS)
import AppKit
#endif

// Tests of card A701 beyond the acceptance tests: the order of the rows, the
// start screen, the sample terminal and the small formats.

/// The rows as the screen shows them: by group, then needs you, failed,
/// working, unread, idle, then the newest first.
@Test func a701_workspaceRowsAreInOrder() {
    // The sample is not written in the order of the screen, so the order is real.
    let groups = PhoneWorkspaceOrder.groups(PhoneSample.workspaces.shuffled())
    #expect(groups.map(\.group) == [.inProgress, .inReview, .done])
    #expect(groups.map(\.rows.count) == [6, 2, 3])
    #expect(groups.map(\.group.title) == ["In progress", "In review", "Done"])
    #expect(groups[0].rows.first?.name == "Standings tie-break")
    #expect(groups[0].rows.first?.state == .needsYou)
    #expect(groups[0].rows.first.map { "+\($0.added) -\($0.removed)" } == "+32 -4")
    for entry in groups {
        let keys = entry.rows.map { ($0.state.rawValue, -$0.created) }
        for (a, b) in zip(keys, keys.dropFirst()) {
            #expect(a < b, "\(entry.group): \(a) before \(b)")
        }
    }
    #expect(groups[0].rows.map(\.state) == [.needsYou, .failed, .working, .working, .unread, .idle])
}

@Test func a701_theSampleHasEveryStateAndTwoWorkRows() {
    let rows = PhoneSample.workspaces
    #expect(rows.count == 11)
    #expect(Set(rows.map(\.state)) == Set(PhoneAgentState.allCases))
    #expect(rows.filter { $0.machine == .work }.count >= 2)
    #expect(PhoneSample.host == .home)
    #expect(rows.allSatisfy { !$0.name.localizedCaseInsensitiveContains("conductor") })
}

@Test func a701_theAgeAndTheCountsAreShortLabels() {
    #expect(PhoneFormat.age(seconds: 5) == "now")
    #expect(PhoneFormat.age(seconds: 120) == "2m")
    #expect(PhoneFormat.age(seconds: 3600) == "1h")
    #expect(PhoneFormat.age(seconds: 3 * 86400) == "3d")
    #expect(PhoneFormat.count(4) == "4")
    #expect(PhoneFormat.count(999) == "999")
    #expect(PhoneFormat.count(4130) == "4.1k")
    #expect(PhoneFormat.count(4000) == "4k")
    #expect(PhoneFormat.count(22_400) == "22k")
}

/// The screen at the top of the stack that `--screen` asks for.
@MainActor private func a701_screen(_ arguments: [String]) -> PhoneScreen {
    PhoneRoot.path(for: arguments).last?.screen ?? .workspaces
}

@MainActor @Test func a701_rootOpensTheScreenThatScreenNames() {
    let id = PhoneSample.chatWorkspace.id
    #expect(a701_screen(["Bastion", "--fixture"]) == .workspaces)
    #expect(a701_screen(["--fixture"]) == .workspaces)
    #expect(a701_screen(["Bastion", "--screen", "workspaces"]) == .workspaces)
    #expect(a701_screen(["Bastion", "--screen", "chat"]) == .chat)
    #expect(a701_screen(["Bastion", "--screen", "terminal"]) == .terminal)
    // The path says which workspace is open. The terminal sits over the chat,
    // so its back button goes to the chat.
    #expect(PhoneRoot.path(for: ["--screen", "chat"]) == [.chat(id)])
    #expect(PhoneRoot.path(for: ["--screen", "terminal"]) == [.chat(id), .terminal(id)])
    #expect(PhoneRoot.path(for: ["--fixture"]) == [])
    // A name that is none of the screens, and a flag with no name, are ignored.
    #expect(a701_screen(["--screen", "settings"]) == .workspaces)
    #expect(a701_screen(["--screen"]) == .workspaces)
}

@Test func a701_theSampleTerminalBytesHaveRealEscapeSequences() throws {
    let bytes = try PhoneTerminalSample.bytes.get()
    let text = String(decoding: bytes, as: UTF8.self)
    #expect(bytes.contains(0x1b))
    #expect(text.contains("\u{1b}[1;32m"))
    #expect(text.contains("npm test -- lib/scoring"))
    #expect(text.components(separatedBy: "ℹ").count - 1 == 4)
    #expect(text.components(separatedBy: "✔").count - 1 == 5)
    #expect(text.hasSuffix("❯\u{1b}[0m "))
    // A line that is wider than the phone would wrap badly.
    let widest = text.components(separatedBy: "\r\n").map { line in
        line.replacingOccurrences(of: "\u{1b}\\[[0-9;]*[a-z]", with: "", options: .regularExpression).count
    }.max() ?? 0
    #expect(widest <= 56, "widest line has \(widest) columns")
    // Read one time: the same value each time.
    #expect(try PhoneTerminalSample.bytes.get() == bytes)
}

@Test func a701_theOrganizationIsPersonal() {
    #expect(PhoneSample.organization == "Personal")
    #expect(PhoneSample.organization.prefix(1) == "P")
}

/// The head of the terminal takes the folder of the workspace it is given,
/// and not its name, and not the sample.
@MainActor @Test func a701_theTerminalHeadShowsTheFolderNotTheTitle() {
    let sample = PhoneSample.chatWorkspace
    #expect(sample.name == "Standings tie-break")
    #expect(sample.folder == "standings-tie-break")
    #expect(PhoneSample.workspaces.allSatisfy { !$0.folder.isEmpty && !$0.folder.contains(" ") })

    var other = sample
    other.name = "A name with spaces"
    other.folder = "a-folder-of-its-own"
    #expect(TerminalScreen(workspace: other).head.folder == "a-folder-of-its-own")
    #expect(TerminalScreen().head.folder == "standings-tie-break")
}

/// The whole answer of `v15-chat.png`, then the owner, the agent and the card.
@Test func a701_theChatSampleHasTheWholeAnswer() {
    let blocks = PhoneChatSample.blocks
    #expect(blocks.count == 7)
    #expect(
        blocks[0].block
            == .agentText([
                .plain("Fixed. "), .code("competitionRank"), .plain(" in "), .file(name: "score-fight.ts", line: 15),
                .plain(
                    " now counts only the people above you, then adds one. Two people at 9,000 are both #1, and the next person is #3."
                ),
            ]))
    #expect(
        blocks[1].block
            == .agentList([
                [.plain("Ties now sort by user id, so the order never jumps between refreshes.")],
                [
                    .plain("Each row has a new "), .code("tiedWith"),
                    .plain(" count. The standings route sends it as "), .code("tied"), .plain(" in "),
                    .file(name: "route.ts", line: 19), .plain("."),
                ],
                [.plain("2 new tests in "), .file(name: "score-fight.test.ts", line: 5), .plain(".")],
            ]))
    #expect(blocks[2].block == .tool(title: "Ran the scoring tests", status: "done"))
    #expect(blocks[3].block == .turnEnd(["Opus 5.5", "2:15 PM", "48s"]))
    if case .owner(_, let text) = blocks[4].block {
        #expect(text == "Nice. Start the dev server so I can check the fight page on my phone.")
    } else {
        Issue.record("the fifth block is not the message of the owner")
    }
    if case .agentText = blocks[5].block {} else { Issue.record("the sixth block is not text of the agent") }
    if case .approval(let approval) = blocks[6].block {
        #expect(approval.command == "npm run dev -- --port 3000")
    } else {
        Issue.record("the last block is not the approval")
    }
}

@Test func a701_theKeysHaveIdentifiersForUITests() {
    #expect(PhoneKey.allCases.map(\.identifier) == [
        "key.esc", "key.tab", "key.ctrl", "key.up", "key.down", "key.left", "key.right",
    ])
}

@Test func a701_theThemeKeepsTheStandardSizeAtTheStandardSetting() {
    #expect(PhoneTheme.factor(.large) == 1)
    #expect(PhoneTheme.Terminal.ansi.count == 16)
    #expect(PhoneKey.allCases.map(\.rawValue) == ["esc", "tab", "ctrl", "↑", "↓", "←", "→"])
}


// MARK: Dynamic Type

@Test func a701_theTextFactorsGrowFromTheStandardSetting() {
    let all = DynamicTypeSize.allCases
    #expect(all.count == 12)
    let factors = all.map(PhoneTheme.factor)
    for (a, b) in zip(factors, factors.dropFirst()) { #expect(a < b) }
    #expect(PhoneTheme.factor(.large) == 1)
    #expect(PhoneTheme.factor(.accessibility1) > PhoneTheme.factor(.xxxLarge))
    #expect(PhoneTheme.largestTextSize == .accessibility1)
}

/// A tab, the pill of the host, a button of the card and a key are as high
/// as their line of text at the largest size, and as drawn at the standard one.
@Test func a701_controlsHoldTheirLineAtTheLargestSize() {
    typealias W = PhoneTheme.Workspaces
    typealias K = PhoneTheme.Chat
    typealias A = PhoneTheme.Approval
    typealias T = PhoneTheme.Terminal
    let standard = PhoneTheme.factor(.large)
    let largest = PhoneTheme.factor(PhoneTheme.largestTextSize)
    let controls: [(base: CGFloat, text: CGFloat, mono: Bool)] = [
        (K.tabHeight, K.tabSize, false), (T.tabHeight, T.tabTitleSize, true), (W.pillHeight, W.pillSize, false),
        (A.buttonHeight, A.buttonSize, false), (T.keyHeight, T.keySize, true), (T.keyHeight, T.keySize, false),
    ]
    for control in controls {
        #expect(PhoneTheme.controlHeight(control.base, text: control.text, mono: control.mono, factor: standard) == control.base)
        let line = PhoneTheme.naturalLine(control.text, mono: control.mono, factor: largest)
        let height = PhoneTheme.controlHeight(control.base, text: control.text, mono: control.mono, factor: largest)
        #expect(height >= line, "a control of \(control.base) has \(height) for a line of \(line)")
        #expect(height >= control.base)
    }
    // The line of text really grows with the setting.
    #expect(PhoneTheme.naturalLine(K.tabSize, factor: largest) > 1.5 * PhoneTheme.naturalLine(K.tabSize, factor: standard))
}

#if os(macOS)
/// Every screen draws at the largest size of the app, and nothing runs past
/// the edge of the screen: the strips at its two sides stay black.
@MainActor @Test func a701_nothingIsCutAtTheLargestSize() throws {
    let largest = PhoneTheme.largestTextSize
    for screen in PhoneScreen.allCases {
        let png = try PhoneSnapshot.png(of: screen, dynamicTypeSize: largest)
        try a701_keep(png, as: "a701-largest-\(screen.rawValue).png")
        let bitmap = try #require(NSBitmapImageRep(data: png))
        #expect(bitmap.pixelsWide == 1206 && bitmap.pixelsHigh == 2622, "\(screen)")
        let colors = a701_colors(bitmap, x: 0..<bitmap.pixelsWide, y: 0..<bitmap.pixelsHigh)
        #expect(colors > 40, "\(screen) drew \(colors) colors")
        a701_expectEdgesDark(bitmap, "\(screen) at the largest size", rightEdge: screen != .drawer)
        // The text is larger than at the standard size: more is lit.
        let standard = try #require(NSBitmapImageRep(data: try PhoneSnapshot.png(of: screen)))
        #expect(a701_lit(bitmap) != a701_lit(standard), "\(screen) did not change with the text size")
    }

    // The buttons of the card are as high as their text line.
    let chat = try #require(NSBitmapImageRep(data: try PhoneSnapshot.png(of: .chat, dynamicTypeSize: largest)))
    let line = PhoneTheme.naturalLine(PhoneTheme.Approval.buttonSize, factor: PhoneTheme.factor(largest))
    let allow = a701_tallest(chat, matching: try a701_drawn(PhoneTheme.Color.text))
    #expect(allow / PhoneSnapshot.scale >= line, "Allow is \(allow / PhoneSnapshot.scale) points high for a line of \(line)")
}

/// A word that is wider than the line wraps inside it, at both sizes.
@MainActor @Test func a701_aWordWiderThanTheLineStaysInsideTheScreen() throws {
    let wide = String(repeating: "competitionRank", count: 8)
    let entry = PhoneChatEntry(
        id: "wide", block: .agentText([.plain("See "), .code(wide), .plain(" and "), .plain(wide), .plain(".")]))
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        let png = try PhoneSnapshot.png(drawing: ChatScreen(blocks: [entry]), dynamicTypeSize: size)
        let bitmap = try #require(NSBitmapImageRep(data: png))
        a701_expectEdgesDark(bitmap, "a wide word at \(size)")
        // The word is there: a short chat sits at the bottom of the list, so
        // the whole list is searched for text.
        let top = Int(PhoneSnapshot.safeTop + PhoneTheme.Head.height + PhoneTheme.Chat.tabsHeight) * Int(PhoneSnapshot.scale)
        let bottom = Int(PhoneSnapshot.points.height - PhoneSnapshot.safeBottom - 100) * Int(PhoneSnapshot.scale)
        #expect(a701_colors(bitmap, x: 0..<bitmap.pixelsWide, y: top..<bottom) > 10, "\(size)")
    }
}

// MARK: What each picture holds

/// The chat is scrolled to its end: the fill of Allow is in the band just
/// above the composer.
@MainActor @Test func a701_theChatEndsWithTheAllowButtonAboveTheComposer() throws {
    typealias Z = PhoneTheme.Composer
    let bitmap = try #require(NSBitmapImageRep(data: try PhoneSnapshot.png(of: .chat)))
    let scale = Int(PhoneSnapshot.scale)
    let composerHeight = Z.textTop + Z.textLine + Z.rowHeight + Z.bottom
    let composerTop = PhoneSnapshot.points.height - PhoneSnapshot.safeBottom - composerHeight
    // The button, the inside of the card and the space under the last block.
    let reach = PhoneTheme.Approval.buttonHeight + PhoneTheme.Approval.inside + PhoneTheme.Chat.listBottom + 20
    let band = Int(composerTop - reach) * scale..<Int(composerTop) * scale
    let text = try a701_drawn(PhoneTheme.Color.text)
    let fill = a701_count(bitmap, x: 0..<bitmap.pixelsWide, y: band) { a701_near($0, text) }
    #expect(fill > 30_000, "the band above the composer has \(fill) pixels of the fill of Allow")
}

/// The first row of the workspaces has the dot of needs you, and no dot of
/// unread (`blue`) is there.
@MainActor @Test func a701_theFirstWorkspaceRowHasTheOrangeDot() throws {
    typealias W = PhoneTheme.Workspaces
    let bitmap = try #require(NSBitmapImageRep(data: try PhoneSnapshot.png(of: .workspaces)))
    let scale = Int(PhoneSnapshot.scale)
    // Under the head and the first group head, one row high; the dot column.
    let groupHead = PhoneTheme.naturalLine(W.groupSize, factor: 1)
    let rowTop = PhoneSnapshot.safeTop + W.headHeight + W.groupTopFirst + groupHead + W.groupBottom
    let band = Int(rowTop) * scale..<Int(rowTop + W.rowMinHeight) * scale
    // The dot sits inside the card of the group (Graphite, 24 Nov 2026).
    let dotLeft = PhoneTheme.Metric.side + PhoneTheme.Metric.cardInside
    let column = Int(dotLeft) * scale..<Int(dotLeft + W.rowDot) * scale
    let orangeColor = try a701_drawn(PhoneTheme.Color.orange)
    let blueColor = try a701_drawn(PhoneTheme.Color.blue)
    let orange = a701_count(bitmap, x: column, y: band) { a701_near($0, orangeColor) }
    let blue = a701_count(bitmap, x: column, y: band) { a701_near($0, blueColor) }
    #expect(orange > 200, "the first row has \(orange) pixels of the orange dot")
    #expect(blue == 0, "the first row has \(blue) pixels of blue")
}

/// The sample bytes reach the picture: it has the green of the prompt inside
/// the terminal, under the tab row, and the terminal is not empty (a builder
/// once sent an empty terminal picture). The dots of the tab row have the same
/// green, so the band starts under it. Card A942: the green at nine tenths of
/// its strength or more over the terminal's black: the picture takes the
/// terminal at the scale of the Mac's screen, and from a 1x screen the
/// stretch to 3 pixels a point blends the edges of its glyphs into the
/// ground, so few pixels keep the exact green (97 there, more on a Retina
/// screen), but they keep its hue.
@MainActor @Test func a701_theTerminalPictureHasTheGreenOfThePrompt() throws {
    let bitmap = try #require(NSBitmapImageRep(data: try PhoneSnapshot.png(of: .terminal)))
    let scale = Int(PhoneSnapshot.scale)
    let top = Int(PhoneSnapshot.safeTop + PhoneTheme.Head.height + PhoneTheme.Terminal.tabsHeight) * scale
    let bottom = Int(PhoneSnapshot.points.height - PhoneSnapshot.safeBottom - PhoneTheme.Terminal.keyBarHeight) * scale
    let green = a701_count(bitmap, x: 0..<bitmap.pixelsWide, y: top..<bottom) { a701_onBlack($0, (0x4a, 0xde, 0x80), share: 0.9, 8) }
    let lit = a701_count(bitmap, x: 0..<bitmap.pixelsWide, y: top..<bottom) { $0.0 + $0.1 + $0.2 > 150 }
    #expect(green > 100, "the terminal has \(green) pixels of the green of the prompt")
    #expect(lit > 2_000, "the terminal has \(lit) lit pixels")
}

// MARK: The terminal view

@MainActor private func a701_surface(_ bytes: Data) -> (surface: PhoneTerminalSurface, window: NSWindow) {
    let surface = PhoneTerminalSurface(bytes: bytes)
    let size = NSSize(width: 300, height: 200)
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = surface
    surface.frame = NSRect(origin: .zero, size: size)
    for _ in 0..<3 {
        surface.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    }
    return (surface, window)
}

/// More bytes: only the new part is fed. Other bytes: the terminal is reset
/// and fed whole.
@MainActor @Test func a701_theTerminalViewFeedsTheNewPartAndResetsOnOtherBytes() {
    let first = Data("one\r\n".utf8)
    let (surface, window) = a701_surface(first)
    defer { withExtendedLifetime(window) {} }
    #expect(surface.bytesFed == first.count)
    #expect(surface.resets == 0)
    #expect(surface.text.contains("one"))

    // The same bytes again feed nothing.
    surface.set(bytes: first)
    #expect(surface.bytesFed == first.count)

    // A longer value that starts with the old one: only the new part.
    let longer = first + Data("two\r\n".utf8)
    surface.set(bytes: longer)
    #expect(surface.bytesFed == longer.count)
    #expect(surface.resets == 0)
    #expect(surface.text.components(separatedBy: "one").count == 2)
    #expect(surface.text.contains("two"))

    // Other bytes: a reset, then all of them and nothing of the old.
    let other = Data("other\r\n".utf8)
    surface.set(bytes: other)
    #expect(surface.resets == 1)
    #expect(surface.bytesFed == longer.count + other.count)
    #expect(surface.text.contains("other"))
    #expect(!surface.text.contains("one"))
    #expect(!surface.text.contains("two"))

    // A shorter value is other bytes too.
    surface.set(bytes: Data("oth".utf8))
    #expect(surface.resets == 2)
    #expect(!surface.text.contains("other"))
}

// MARK: Reading a picture

private func a701_pixel(_ bitmap: NSBitmapImageRep, _ x: Int, _ y: Int) -> (Int, Int, Int) {
    var raw = [Int](repeating: 0, count: bitmap.samplesPerPixel)
    bitmap.getPixel(&raw, atX: x, y: y)
    return (raw[0], raw[1], raw[2])
}

/// `color` as a picture holds it, read as `a701_pixel` reads: the colors of
/// the theme, never their hex (the owner's Graphite of 24 Nov 2026).
@MainActor private func a701_drawn(_ color: Color) throws -> (Int, Int, Int) {
    let bitmap = try phonePicture(color.ignoresSafeArea())
    return a701_pixel(bitmap, bitmap.pixelsWide / 2, bitmap.pixelsHigh / 2)
}

private func a701_near(_ pixel: (Int, Int, Int), _ color: (Int, Int, Int), _ spread: Int = 3) -> Bool {
    abs(pixel.0 - color.0) <= spread && abs(pixel.1 - color.1) <= spread && abs(pixel.2 - color.2) <= spread
}

/// Card A942. Whether `pixel` is `color` over black (the terminal's ground,
/// `PhoneTheme.Color.bg`) at `share` of its strength or more, each channel
/// within `spread`: the color as the edge of a glyph blends it into the ground.
private func a701_onBlack(_ pixel: (Int, Int, Int), _ color: (Int, Int, Int), share: Double, _ spread: Int) -> Bool {
    let strongest = max(color.0, color.1, color.2)
    let amount = Double(max(pixel.0, pixel.1, pixel.2)) / Double(strongest)
    guard amount >= share else { return false }
    func close(_ value: Int, _ full: Int) -> Bool { abs(Double(value) - amount * Double(full)) <= Double(spread) }
    return close(pixel.0, color.0) && close(pixel.1, color.1) && close(pixel.2, color.2)
}

private func a701_count(
    _ bitmap: NSBitmapImageRep, x: Range<Int>, y: Range<Int>, where test: ((Int, Int, Int)) -> Bool
) -> Int {
    var count = 0
    for row in y.clamped(to: 0..<bitmap.pixelsHigh) {
        for column in x.clamped(to: 0..<bitmap.pixelsWide) where test(a701_pixel(bitmap, column, row)) { count += 1 }
    }
    return count
}

private func a701_colors(_ bitmap: NSBitmapImageRep, x: Range<Int>, y: Range<Int>) -> Int {
    var colors = Set<[Int]>()
    for row in stride(from: y.lowerBound, to: min(y.upperBound, bitmap.pixelsHigh), by: 9) {
        for column in stride(from: x.lowerBound, to: min(x.upperBound, bitmap.pixelsWide), by: 9) {
            let pixel = a701_pixel(bitmap, column, row)
            colors.insert([pixel.0, pixel.1, pixel.2])
        }
    }
    return colors.count
}

/// The number of pixels brighter than the theme background.
@MainActor private func a701_lit(_ bitmap: NSBitmapImageRep) -> Int {
    let bg = (try? a701_drawn(PhoneTheme.Color.bg)) ?? (0x26, 0x26, 0x24)
    let floor = bg.0 + bg.1 + bg.2 + 30
    return a701_count(bitmap, x: 0..<bitmap.pixelsWide, y: 0..<bitmap.pixelsHigh) { $0.0 + $0.1 + $0.2 > floor }
}

/// The strips of 4 points at the two sides hold nothing but the fills of the
/// theme (up to `hover`, which a key of the terminal has when its row
/// scrolls to the edge) and the thin lines: no text runs past the margin.
/// (The icon of the terminal button sits 5 points from the edge at the
/// largest size: its touch area is flush with the screen.)
@MainActor private func a701_expectEdgesDark(_ bitmap: NSBitmapImageRep, _ what: String, rightEdge: Bool = true) {
    let strip = 4 * Int(PhoneSnapshot.scale)
    let sides = rightEdge ? [0..<strip, (bitmap.pixelsWide - strip)..<bitmap.pixelsWide] : [0..<strip]
    let fill = (try? a701_drawn(PhoneTheme.Color.hover)) ?? (0x3a, 0x3a, 0x37)
    let most = max(fill.0, fill.1, fill.2) + 8
    for side in sides {
        let lit = a701_count(bitmap, x: side, y: 0..<bitmap.pixelsHigh) {
            $0.0 > most || $0.1 > most || $0.2 > most
        }
        #expect(lit == 0, "\(what): \(lit) lit pixels at the edge")
    }
}

/// The longest run of a color down one column, in pixels, over the picture.
private func a701_tallest(_ bitmap: NSBitmapImageRep, matching color: (Int, Int, Int)) -> CGFloat {
    var best = 0
    for column in stride(from: 0, to: bitmap.pixelsWide, by: 3) {
        var run = 0
        for row in 0..<bitmap.pixelsHigh {
            if a701_near(a701_pixel(bitmap, column, row), color) {
                run += 1
                best = max(best, run)
            } else {
                run = 0
            }
        }
    }
    return CGFloat(best)
}

/// Keeps a picture in the temporary folder, for a person who wants to look.
private func a701_keep(_ png: Data, as name: String) throws {
    try png.write(to: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name))
}
#endif

// MARK: VoiceOver

@Test func a701_voiceOverSaysTheStateFirst() {
    #expect(PhoneAgentState.allCases.map(\.spoken) == ["Needs you", "Failed", "Working", "Unread", "Idle"])
    #expect(PhoneFormat.spokenCounts(added: 32, removed: 4) == "32 added, 4 removed")
    let row = PhoneSample.chatWorkspace.spoken(host: .home)
    #expect(row.hasPrefix("Needs you, Standings tie-break, Wants to run a command"))
    #expect(row.hasSuffix("32 added, 4 removed"))
    // A workspace on another machine says which one; with no change it has no counts.
    let voice = PhoneSample.workspaces.first { $0.id == "ws-voice" }
    #expect(voice?.spoken(host: .home).contains("Work Mac") == true)
    #expect(voice?.spoken(host: .home).contains("added") == false)
    #expect(voice?.spoken(host: .work).contains("Work Mac") == false)
}
