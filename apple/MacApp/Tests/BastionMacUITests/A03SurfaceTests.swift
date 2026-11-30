import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Acceptance tests of card A3: the terminal view on SwiftTerm.

private struct Meta: Decodable {
    struct Checkpoint: Decodable {
        var name: String
        var bytes: Int
        var screen: String
    }
    var cols: Int
    var rows: Int
    var checkpoints: [Checkpoint]?
}

private func recording(_ name: String) throws -> (bytes: Data, meta: Meta) {
    let meta = try JSONDecoder().decode(Meta.self, from: Data(contentsOf: recordingsDir.appendingPathComponent("\(name).json")))
    return (try Data(contentsOf: recordingsDir.appendingPathComponent("\(name).bin")), meta)
}

@MainActor
private func surface(cols: Int, rows: Int) -> SwiftTermSurface {
    _ = NSApplication.shared
    let surface = SwiftTermSurface(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
    surface.reset(cols: cols, rows: rows)
    return surface
}

@MainActor @Test func a03_aNewSurfaceIsEightyByTwentyFourAndEmpty() {
    _ = NSApplication.shared
    let surface = SwiftTermSurface(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
    #expect(surface.cols > 0 && surface.rows > 0)
    surface.reset(cols: 80, rows: 24)
    #expect(surface.cols == 80)
    #expect(surface.rows == 24)
    #expect(trimmed(surface.screenLines()).isEmpty)
    #expect(surface.scrollbackLineCount == 0)
    #expect(surface.selectedText() == nil)
}

@MainActor @Test func a03_theVimRecordingDrawsTheScreenOfTheRecording() throws {
    let (bytes, meta) = try recording("vim")
    let checkpoint = try #require(meta.checkpoints?.first)
    let view = surface(cols: meta.cols, rows: meta.rows)

    // Inside vim: the alternate screen.
    view.feed(bytes.prefix(checkpoint.bytes))
    #expect(trimmed(view.screenLines()) == trimmed(try lines(of: checkpoint.screen)), "the screen inside vim")
    let png = try Snapshotter.png(of: view, size: view.frame.size)
    try png.write(to: shotsDir.appendingPathComponent("a03-vim.png"))
    // The screenshot must show the text: the fixture mode of the app and the review of the lead depend on it.
    let ink = inkShare(of: png, background: Theme.Color.bg)
    #expect(ink > 0.005 && ink < 0.5, "the screenshot of vim shows no text: \(ink) of its pixels differ from the background")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: view.frame.width - 3, y: 3)), Theme.Color.bg), "the background is drawn, and it is the black of the sheet")

    // After vim: the earlier screen is back (ARCHITECTURE.md section 16, test 3).
    view.feed(bytes.dropFirst(checkpoint.bytes))
    #expect(trimmed(view.screenLines()) == trimmed(try lines(of: "vim.screen.txt")), "the screen after vim")
}

@MainActor @Test func a03_feedInPiecesOfAnySizeGivesTheSameScreen() throws {
    let (bytes, meta) = try recording("htop")
    let whole = surface(cols: meta.cols, rows: meta.rows)
    whole.feed(bytes)
    let pieces = surface(cols: meta.cols, rows: meta.rows)
    var at = bytes.startIndex
    var step = 1
    while at < bytes.endIndex {
        let end = min(at + step, bytes.endIndex)
        pieces.feed(bytes[at..<end])
        at = end
        step = step % 97 + 3
    }
    #expect(pieces.screenLines() == whole.screenLines())
    #expect(trimmed(whole.screenLines()) == trimmed(try lines(of: "htop.screen.txt")))
}

@MainActor @Test func a03_theShellRecordingFillsTheScrollback() throws {
    let (bytes, meta) = try recording("shell")
    let view = surface(cols: meta.cols, rows: meta.rows)
    view.feed(bytes)
    #expect(trimmed(view.screenLines()) == trimmed(try lines(of: "shell.screen.txt")))
    #expect(view.scrollbackLineCount >= 30, "60 lines of `seq` on 30 rows: at least 30 lines are above the screen")
}

@MainActor @Test func a03_resetGivesAnEmptyTerminalOfTheNewSize() throws {
    let (bytes, meta) = try recording("vim")
    let view = surface(cols: meta.cols, rows: meta.rows)
    view.feed(bytes.prefix(try #require(meta.checkpoints?.first).bytes))  // stops inside vim: alternate screen, modes set
    view.reset(cols: 60, rows: 12)
    #expect(view.cols == 60)
    #expect(view.rows == 12)
    #expect(trimmed(view.screenLines()).isEmpty)
    #expect(view.scrollbackLineCount == 0)
    view.feed(Data("after reset\r\n".utf8))
    #expect(trimmed(view.screenLines()) == ["after reset"], "the normal screen is active again after a reset")
}

@MainActor @Test func a03_nulBytesDrawNothing() {
    // The host replaces a terminal query by NUL bytes (CONTRACTS.md section 7.5).
    let view = surface(cols: 20, rows: 4)
    view.feed(Data([0x61, 0x00, 0x00, 0x00, 0x62, 0x0d, 0x0a, 0x00, 0x63]))
    #expect(trimmed(view.screenLines()) == ["ab", "c"])
}

@MainActor @Test func a03_theSurfaceNeverAnswersAQuery() {
    // Only keys and paste are input. An answer to a query from the terminal
    // library must not reach `onInput`: the host answers queries.
    let view = surface(cols: 20, rows: 4)
    var input: [Data] = []
    view.onInput = { input.append($0) }
    view.feed(Data("\u{1b}[6n\u{1b}[c\u{1b}[>c\u{1b}[5n\u{1b}]11;?\u{07}".utf8))
    #expect(input.isEmpty, "the surface answered a query: \(input.map { String(decoding: $0, as: UTF8.self) })")
}

@MainActor @Test func a03_selectionAndCopy() throws {
    let (bytes, meta) = try recording("shell")
    let view = surface(cols: meta.cols, rows: meta.rows)
    view.feed(bytes)
    view.selectAll()
    let text = try #require(view.selectedText())
    #expect(text.contains("hello from the shell"), "the selection holds the scrollback")
    #expect(text.contains("green bold orange underline"))

    let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.marclamy.bastion.tests.\(UUID().uuidString)"))
    defer { pasteboard.releaseGlobally() }
    #expect(view.copySelection(to: pasteboard))
    #expect(pasteboard.string(forType: .string) == text)

    let empty = surface(cols: 20, rows: 4)
    #expect(empty.selectedText() == nil)
    #expect(!empty.copySelection(to: pasteboard))
}

@MainActor @Test func a03_pasteUsesBracketsOnlyWhenTheProgramAskedForThem() {
    let view = surface(cols: 40, rows: 4)
    var input = Data()
    view.onInput = { input.append($0) }

    view.paste("one\ntwo")
    #expect(input == Data("one\rtwo".utf8) || input == Data("one\ntwo".utf8), "a plain paste: the text, with no marks")

    input.removeAll()
    view.feed(Data("\u{1b}[?2004h".utf8))
    view.paste("one\ntwo")
    let text = String(decoding: input, as: UTF8.self)
    #expect(text.hasPrefix("\u{1b}[200~") && text.hasSuffix("\u{1b}[201~"), "a bracketed paste: \(text.debugDescription)")
    #expect(text.contains("one") && text.contains("two"))
}

@MainActor @Test func a03_shiftEnterIsEscapeReturn() {
    let returnKey: UInt16 = 36
    let keypadEnter: UInt16 = 76
    #expect(SwiftTermSurface.specialInput(keyCode: returnKey, modifiers: [.shift]) == SpecialKeys.shiftEnter)
    #expect(SwiftTermSurface.specialInput(keyCode: returnKey, modifiers: [.option]) == SpecialKeys.shiftEnter)
    #expect(SwiftTermSurface.specialInput(keyCode: keypadEnter, modifiers: [.shift]) == SpecialKeys.shiftEnter)
    #expect(SwiftTermSurface.specialInput(keyCode: returnKey, modifiers: []) == nil, "plain Return is the business of the terminal view")
    #expect(SwiftTermSurface.specialInput(keyCode: returnKey, modifiers: [.command]) == nil)
    #expect(SwiftTermSurface.specialInput(keyCode: 0, modifiers: [.shift]) == nil, "Shift+A is not special")
    #expect(SpecialKeys.shiftEnter == Data([0x1b, 0x0d]))
}

@MainActor @Test func a03_aNewFrameChangesTheSizeInCellsAndTellsTheOwner() {
    _ = NSApplication.shared
    let view = SwiftTermSurface(frame: NSRect(x: 0, y: 0, width: 800, height: 480))
    _ = host(view, size: NSSize(width: 800, height: 480))
    let before = (view.cols, view.rows)
    var reported: [(Int, Int)] = []
    view.onResize = { cols, rows in reported.append((cols, rows)) }
    view.setFrameSize(NSSize(width: 400, height: 240))
    view.layoutSubtreeIfNeeded()
    #expect(view.cols < before.0 && view.rows < before.1, "half the size in points is fewer cells")
    let last = try? #require(reported.last)
    #expect(last?.0 == view.cols && last?.1 == view.rows, "onResize got the new size")
}

@MainActor @Test func a03_theSurfaceHasTheLookOfTheSheet() throws {
    let view = surface(cols: 40, rows: 6)
    view.feed(Data("plain text".utf8))
    let png = try Snapshotter.png(of: view, size: view.frame.size)
    // The bottom right corner has no text: the background of the terminal is the black of the window.
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: view.frame.width - 4, y: view.frame.height - 4)), Theme.Color.bg))
}

@MainActor @Test func a03_fitTakesTheSizeOfTheFrameBackAfterAReset() {
    _ = NSApplication.shared
    let view = SwiftTermSurface(frame: NSRect(x: 0, y: 0, width: 800, height: 480))
    _ = host(view, size: NSSize(width: 800, height: 480))
    let own = (view.cols, view.rows)
    #expect(own.0 > 10 && own.1 > 5)

    var reported: [(Int, Int)] = []
    view.onResize = { cols, rows in reported.append((cols, rows)) }

    // A snapshot arrives for a host terminal of another size.
    view.reset(cols: own.0 + 37, rows: own.1 + 11)
    #expect(view.cols == own.0 + 37 && view.rows == own.1 + 11, "reset gives the size of the host, whatever the frame is")
    view.feed(Data("from the snapshot".utf8))

    view.fit()
    #expect(view.cols == own.0 && view.rows == own.1, "fit takes the size back that the frame can show")
    #expect(reported.last?.0 == own.0 && reported.last?.1 == own.1, "and tells the owner, who tells the host")
    #expect(trimmed(view.screenLines()).first == "from the snapshot", "the text stays")

    let count = reported.count
    view.fit()
    #expect(reported.count == count, "a fit that changes nothing reports nothing")
}

@MainActor @Test func a03_theScrollbackHoldsASnapshotOfTheLargestSize() {
    // A snapshot holds up to 5,000 lines above the screen (CONTRACTS.md
    // section 5). The default of the terminal library is far less.
    #expect(Limits.clientScrollbackLines >= 5_000)
    let view = surface(cols: 40, rows: 10)
    var text = ""
    for line in 1...6_000 { text += "line \(line)\r\n" }
    view.feed(Data(text.utf8))
    #expect(view.scrollbackLineCount >= 5_900, "only \(view.scrollbackLineCount) lines are kept above the screen")
    #expect(view.scrollbackLineCount <= Limits.clientScrollbackLines)

    // The limit holds after a reset too.
    view.reset(cols: 40, rows: 10)
    #expect(view.scrollbackLineCount == 0)
    view.feed(Data(text.utf8))
    #expect(view.scrollbackLineCount >= 5_900, "the scrollback limit was lost in reset")
}
