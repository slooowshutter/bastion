import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Extra tests of card A3: the recordings the acceptance tests do not use, an
// empty feed, and a reset on top of a reset.

private struct Meta: Decodable {
    var cols: Int
    var rows: Int
}

private func recording(_ name: String) throws -> (bytes: Data, meta: Meta) {
    let meta = try JSONDecoder().decode(
        Meta.self,
        from: Data(contentsOf: recordingsDir.appendingPathComponent("\(name).json")))
    return (try Data(contentsOf: recordingsDir.appendingPathComponent("\(name).bin")), meta)
}

@MainActor
private func surface(cols: Int, rows: Int) -> SwiftTermSurface {
    _ = NSApplication.shared
    let surface = SwiftTermSurface(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
    surface.reset(cols: cols, rows: rows)
    return surface
}

@MainActor
private func recordedScreen(_ name: String) throws {
    let (bytes, meta) = try recording(name)
    let view = surface(cols: meta.cols, rows: meta.rows)
    view.feed(bytes)
    #expect(trimmed(view.screenLines()) == trimmed(try lines(of: "\(name).screen.txt")))
}

@MainActor @Test func a03_theClaudeRecordingDrawsTheScreenOfTheRecording() throws {
    try recordedScreen("claude")
}

@MainActor @Test func a03_theCodexRecordingDrawsTheScreenOfTheRecording() throws {
    try recordedScreen("codex")
}

@MainActor @Test func a03_aFeedOfZeroBytesChangesNothing() {
    let view = surface(cols: 20, rows: 4)
    view.feed(Data("keep me".utf8))
    let before = view.screenLines()
    let scrollback = view.scrollbackLineCount

    view.feed(Data())

    #expect(view.screenLines() == before)
    #expect(view.scrollbackLineCount == scrollback)
}

@MainActor @Test func a03_aSecondResetAfterAResetIsFine() {
    let view = surface(cols: 40, rows: 8)
    view.feed(Data("first\r\nscreen".utf8))
    view.reset(cols: 40, rows: 8)

    // A reset on an already reset terminal stays at the start state.
    view.reset(cols: 60, rows: 12)

    #expect(view.cols == 60)
    #expect(view.rows == 12)
    #expect(trimmed(view.screenLines()).isEmpty)
    #expect(view.scrollbackLineCount == 0)

    view.feed(Data("after the second reset".utf8))
    #expect(trimmed(view.screenLines()) == ["after the second reset"])
}
