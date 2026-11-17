import Foundation
import SwiftUI
import SwiftTerm
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Tests of card A717 beyond the acceptance tests: each branch that refuses,
// each limit at its limit and one past it.

private let tid = "term-x"

@MainActor
private func a717x_model(_ calls: A717Calls = A717Calls()) -> (PhoneTerminalModel, PhoneRecordingSurface, A717Calls) {
    let surface = PhoneRecordingSurface()
    return (PhoneTerminalModel(terminalID: tid, surface: surface) { calls.add($0) }, surface, calls)
}

private func a717x_upsert(_ id: String, _ cols: UInt32, _ rows: UInt32) -> PWHostMessage {
    var info = PWTerminalInfo()
    info.terminalID = id
    info.cols = cols
    info.rows = rows
    var event = PWHostEvent()
    event.terminalUpserted = info
    var message = PWHostMessage()
    message.hostEvent = event
    return message
}

@MainActor @Test func a717_otherTerminalsChangeNothing() {
    let (model, surface, _) = a717x_model()
    model.receive(.terminalReset(terminalID: "other", cols: 10, rows: 10))
    model.receive(.terminalOutput(terminalID: "other", bytes: Data("x".utf8)))
    model.receive(.terminalCatchingUp(terminalID: "other", false))
    model.receive(.terminalClosed(terminalID: "other"))
    #expect(model.size == nil && model.catchingUp && !model.closed && surface.resets.isEmpty && surface.bytes.isEmpty)
    model.receive(.terminalStreamFailed(terminalID: tid, code: .internal, message: "x"))
    #expect(model.size == nil && !model.closed)
}

@MainActor @Test func a717_hostSizeRules() {
    let (model, surface, _) = a717x_model()
    model.receive(a717x_upsert(tid, 100, 30))
    #expect(model.size == nil, "before a reset the reset gives the size")
    model.receive(.terminalReset(terminalID: tid, cols: 80, rows: 24))
    model.receive(a717x_upsert("other", 100, 30))
    model.receive(a717x_upsert(tid, 80, 24))
    model.receive(a717x_upsert(tid, 0, 24))
    #expect(surface.resizes.isEmpty && model.size == TerminalSizeRule.Size(cols: 80, rows: 24))
    model.receive(a717x_upsert(tid, 90, 20))
    #expect(surface.resizes == [TerminalSizeRule.Size(cols: 90, rows: 20)])
    var terminal = PWTerminalInfo()
    terminal.terminalID = tid
    terminal.cols = 70
    terminal.rows = 40
    var reset = PWResumeReset()
    reset.host.snapshot.terminals = [terminal]
    var message = PWHostMessage()
    message.resumeReset = reset
    model.receive(message)
    #expect(model.size == TerminalSizeRule.Size(cols: 70, rows: 40))
}

@MainActor @Test func a717_closedTerminalTakesNoKey() {
    let (model, _, calls) = a717x_model()
    model.input(Data())
    #expect(calls.all.isEmpty, "no empty input")
    model.receive(.terminalClosed(terminalID: tid))
    model.input(Data("a".utf8))
    #expect(calls.all.isEmpty)
}

@MainActor @Test func a717_limitsOfSizeAndZoom() {
    let low = Limits.minTerminalSize
    let high = Limits.maxTerminalSize
    #expect(PhoneTerminalModel.kept(cols: low - 1, rows: high + 1) == TerminalSizeRule.Size(cols: low, rows: high))
    #expect(PhoneTerminalModel.kept(cols: low, rows: high) == TerminalSizeRule.Size(cols: low, rows: high))
    #expect(PhoneTerminalModel.fitSize(width: .nan, height: .infinity) == TerminalSizeRule.Size(cols: low, rows: low))
    let top = CGFloat(Limits.terminalZoomMax)
    #expect(PhoneTerminalModel.zoom(top) == top && PhoneTerminalModel.zoom(top + 0.01) == top)
    #expect(PhoneTerminalModel.zoom(.nan) == 1 && PhoneTerminalModel.zoom(0.99) == 1)
    #expect(PhoneTerminalModel.fontSize(width: 400, cols: 0) > 0)
}

@MainActor @Test func a717_keyBytes() {
    #expect(PhoneTerminalModel.bytes(for: .esc, cursorKeys: false) == Data([0x1b]))
    #expect(PhoneTerminalModel.bytes(for: .tab, cursorKeys: false) == Data([0x09]))
    #expect(PhoneTerminalModel.bytes(for: .ctrl, cursorKeys: false).isEmpty)
    #expect(PhoneTerminalModel.bytes(for: .up, cursorKeys: false) == Data("\u{1b}[A".utf8))
    #expect(PhoneTerminalModel.bytes(for: .down, cursorKeys: true) == Data("\u{1b}OB".utf8))
    #expect(PhoneTerminalModel.bytes(for: .right, cursorKeys: false) == Data("\u{1b}[C".utf8))
    #expect(PhoneTerminalModel.bytes(for: .left, cursorKeys: true) == Data("\u{1b}OD".utf8))
}

@MainActor @Test func a717_typedText() {
    #expect(PhoneTerminalModel.typed("ls\n", ctrl: false) == Data("ls\r".utf8))
    #expect(PhoneTerminalModel.typed("c", ctrl: true) == Data([0x03]))
    #expect(PhoneTerminalModel.typed("C", ctrl: true) == Data([0x03]))
    #expect(PhoneTerminalModel.typed("[", ctrl: true) == Data([0x1b]))
    #expect(PhoneTerminalModel.typed("?", ctrl: true) == Data([0x7f]))
    #expect(PhoneTerminalModel.typed("5", ctrl: true) == Data("5".utf8), "no control character: as typed")
    #expect(PhoneTerminalModel.typed("é", ctrl: false) == Data("é".utf8))
    #expect(PhoneTerminalModel.typed("ab", ctrl: true) == Data([0x01]) + Data("b".utf8), "control holds for one key")
}

@MainActor @Test func a717_screenRules() {
    let calls = A717Calls()
    var sent: [Data] = []
    let actions = TerminalActions(back: {}, selectTerminal: { _ in }, input: { sent.append($0) }, fit: { _, _ in })
    _ = calls
    var values = TerminalValues.sample
    #expect(TerminalScreen.canType(values) && TerminalScreen.canFit(values))
    #expect(TerminalScreen.press(.ctrl, ctrlLit: false, values: values, actions: actions))
    #expect(!TerminalScreen.press(.ctrl, ctrlLit: true, values: values, actions: actions))
    #expect(!TerminalScreen.press(.esc, ctrlLit: true, values: values, actions: actions))
    #expect(!TerminalScreen.type("c", ctrlLit: true, values: values, actions: actions))
    #expect(TerminalScreen.type("", ctrlLit: true, values: values, actions: actions))
    TerminalScreen.delete(values: values, actions: actions)
    #expect(sent == [Data([0x1b]), Data([0x03]), Data([0x7f])])
    sent = []
    values.closed = true
    #expect(!TerminalScreen.canType(values) && !TerminalScreen.canFit(values))
    _ = TerminalScreen.press(.tab, ctrlLit: false, values: values, actions: actions)
    _ = TerminalScreen.type("a", ctrlLit: false, values: values, actions: actions)
    TerminalScreen.delete(values: values, actions: actions)
    values.closed = false
    values.hostRow = PairedHostRow(recordID: "r", name: "Mac", row: .unreachable)
    #expect(!TerminalScreen.canType(values))
    _ = TerminalScreen.press(.tab, ctrlLit: false, values: values, actions: actions)
    #expect(sent.isEmpty, "typing is off")
}

@MainActor @Test func a717_tabSelectsOnlyAnotherTerminal() {
    var chosen: [String] = []
    let actions = TerminalActions(back: {}, selectTerminal: { chosen.append($0) }, input: { _ in }, fit: { _, _ in })
    let values = TerminalValues.sample
    for tab in PhoneTerminalSample.tabs { TerminalScreen.select(tab, values: values, actions: actions) }
    #expect(chosen == [PhoneTerminalSample.tabs[1].id])
}

@MainActor @Test func a717_linksOpenOnlyThroughSafeLink() {
    #expect(PhoneLiveTerminal.link("https://example.com/a")?.url.host == "example.com")
    #expect(PhoneLiveTerminal.link("mailto:a@b.c") != nil)
    for text in ["file:///etc/passwd", "javascript:alert(1)", "ssh://host", "https://user@host/", "no scheme", ""] {
        #expect(PhoneLiveTerminal.link(text) == nil, "\(text)")
    }
}

@MainActor @Test func a717_gridOriginStaysInTheRoom() {
    let room = CGSize(width: 100, height: 100)
    func origin(_ x: CGFloat, _ y: CGFloat, _ content: CGSize) -> CGPoint {
        PhoneLiveTerminal.origin(offset: CGPoint(x: x, y: y), content: content, viewport: room)
    }
    #expect(origin(-50, -50, CGSize(width: 80, height: 100)) == .zero, "smaller than the room: top left")
    #expect(origin(5, 5, CGSize(width: 300, height: 300)) == .zero)
    #expect(origin(-250, -250, CGSize(width: 300, height: 300)) == CGPoint(x: -200, y: -200))
    #expect(origin(-120, -30, CGSize(width: 300, height: 300)) == CGPoint(x: -120, y: -30))
    #expect(PhoneLiveTerminal.origin(offset: CGPoint(x: -9, y: -9), content: CGSize(width: 300, height: 300), viewport: .zero) == .zero)
}

@MainActor @Test func a717_realSurfaceKeepsContentThroughAResize() {
    let surface = PhoneLiveTerminal()
    let model = PhoneTerminalModel(terminalID: tid, surface: surface) { _ in }
    model.receive(.terminalReset(terminalID: tid, cols: 40, rows: 10))
    model.receive(.terminalOutput(terminalID: tid, bytes: Data("one\r\ntwo\r\n".utf8)))
    surface.layout(viewport: CGSize(width: 300, height: 400))
    model.receive(a717x_upsert(tid, 50, 12))
    #expect(surface.cols == 50 && surface.rows == 12)
    #expect(surface.terminal.terminalDimensions.cols == 50 && surface.terminal.terminalDimensions.rows == 12)
    #expect(String(decoding: surface.terminal.getBufferAsData(), as: UTF8.self).contains("two"), "content stays")
    surface.setZoom(2)
    #expect(surface.zoom == 2 && surface.terminal.terminalDimensions.cols == 50)
    surface.setZoom(99)
    #expect(surface.zoom == CGFloat(Limits.terminalZoomMax))
    surface.resetZoom()
    #expect(surface.zoom == 1)
    model.receive(.terminalReset(terminalID: tid, cols: 30, rows: 8))
    #expect(!String(decoding: surface.terminal.getBufferAsData(), as: UTF8.self).contains("two"), "a reset empties it")
    #expect(!surface.applicationCursorKeys)
}

// MARK: Second round

/// Waits until what SwiftTerm handed to the main queue has run.
@MainActor
private func a717x_mainQueueTurn() async {
    await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
}

@MainActor
private func a717x_live(cols: Int = 40, rows: Int = 10, viewport: CGSize = CGSize(width: 300, height: 400)) -> (PhoneLiveTerminal, PhoneTerminalModel, A717Calls) {
    let calls = A717Calls()
    let surface = PhoneLiveTerminal()
    let model = PhoneTerminalModel(terminalID: tid, surface: surface) { calls.add($0) }
    model.receive(.terminalReset(terminalID: tid, cols: cols, rows: rows))
    surface.layout(viewport: viewport)
    return (surface, model, calls)
}

private struct A717Modes: Equatable {
    var applicationCursor: Bool
    var bracketed: Bool
    var alternate: Bool
    var dims: TerminalDimensions
}

@MainActor
private func a717x_modes(_ live: PhoneLiveTerminal) -> A717Modes {
    let state = live.terminal.terminalInputStateSnapshot()
    return A717Modes(
        applicationCursor: state?.applicationCursor ?? false, bracketed: state?.bracketedPasteMode ?? false,
        alternate: state?.isAlternateBuffer ?? false, dims: live.terminal.terminalDimensions)
}

@MainActor @Test func a717_tabShowsItsOwnTerminal() {
    let first = PhoneLiveTerminal()
    let second = PhoneLiveTerminal()
    let surface = PhoneTerminalSurface(live: first)
    #expect(surface.live === first && first.terminal.superview?.superview === surface)
    surface.show(second)
    #expect(surface.live === second)
    #expect(second.terminal.superview?.superview === surface, "the new terminal is in the view")
    #expect(first.terminal.superview?.superview !== surface, "the old one is gone")
    surface.show(second)
    #expect(second.terminal.superview?.superview === surface)
}

@MainActor @Test func a717_zoomAndRotationKeepTheModes() {
    let (live, model, calls) = a717x_live()
    model.receive(.terminalOutput(terminalID: tid, bytes: Data("\u{1b}[?1h\u{1b}[?2004h\u{1b}[?1049h\u{1b}[?25lalt".utf8)))
    let before = a717x_modes(live)
    #expect(before.applicationCursor && before.bracketed && before.alternate, "the modes are on")
    #expect(live.applicationCursorKeys && live.bracketedPaste)
    live.setZoom(3, around: CGPoint(x: 100, y: 100))
    live.settleSharpness()
    #expect(a717x_modes(live) == before, "a zoom")
    live.pan(CGSize(width: -40, height: -20))
    live.layout(viewport: CGSize(width: 600, height: 280))
    live.layout(viewport: CGSize(width: 300, height: 150))
    #expect(a717x_modes(live) == before, "a rotation and the keyboard")
    live.resetZoom()
    #expect(a717x_modes(live) == before, "a double tap")
    // A new size of the host changes the grid and keeps the modes.
    model.receive(a717x_upsert(tid, 50, 12))
    let after = a717x_modes(live)
    #expect(after.dims == TerminalDimensions(cols: 50, rows: 12))
    #expect(after.applicationCursor && after.bracketed && after.alternate, "a new size of the host")
    #expect(calls.resizes.isEmpty)
}

@MainActor @Test func a717_zoomDoesNotReflowTheScrollback() {
    let (live, model, _) = a717x_live(cols: 40, rows: 10)
    var text = ""
    for index in 0..<60 { text += "line \(index) " + String(repeating: "x", count: 50) + "\r\n" }
    model.receive(.terminalOutput(terminalID: tid, bytes: Data(text.utf8)))
    func rows() -> [String] { live.terminal.terminalContentSnapshot(region: .all, buffer: .active)?.rows.map(\.text) ?? [] }
    let before = rows()
    #expect(before.count > 60)
    live.setZoom(4)
    live.layout(viewport: CGSize(width: 500, height: 300))
    live.resetZoom()
    #expect(rows() == before)
    #expect(live.terminal.terminalDimensions == TerminalDimensions(cols: 40, rows: 10))
}

@MainActor @Test func a717_linkAsksBeforeItOpens() {
    let (live, _, _) = a717x_live()
    var asked: [SafeLink] = []
    var opened: [URL] = []
    live.opener = { opened.append($0) }
    live.requestLink("https://example.com/a")
    #expect(asked.isEmpty && opened.isEmpty, "nobody to ask: nothing opens")
    live.onLink = { asked.append($0) }
    live.requestLink("https://example.com/a")
    live.requestLink("file:///etc/passwd")
    live.requestLink("https://user@example.com/")
    #expect(asked.map(\.url.absoluteString) == ["https://example.com/a"], "the target is shown, a bad one is not")
    #expect(opened.isEmpty, "nothing opened before the answer")
    asked.first?.open(with: live.opener)
    #expect(opened.map(\.absoluteString) == ["https://example.com/a"])
}

@MainActor @Test func a717_clipboardTitleAndQueriesChangeNothing() async {
    let (live, model, calls) = a717x_live()
    let before = live.terminal.terminalContentSnapshot(region: .all, buffer: .active)?.rows.map(\.text)
    model.receive(.terminalOutput(terminalID: tid, bytes: Data("\u{1b}]52;c;aGVsbG8=\u{07}\u{1b}]0;a title\u{07}\u{1b}[c\u{1b}[6n\u{1b}[?u".utf8)))
    await a717x_mainQueueTurn()
    await a717x_mainQueueTurn()
    #expect(live.terminal.terminalContentSnapshot(region: .all, buffer: .active)?.rows.map(\.text) == before)
    #expect(live.ignoredRequests >= 1, "the write and the title reached the delegate and were ignored")
    #expect(calls.all.isEmpty, "the answers to the queries of the program are not sent")
}

@MainActor @Test func a717_noticeGoesWhenTheOwnerTypesOrTaps() {
    let (model, _, calls) = a717x_model()
    model.receive(.notice(terminalID: tid, text: "one"))
    model.receive(.terminalReset(terminalID: tid, cols: 80, rows: 24))
    #expect(model.notice == "one")
    model.receive(.notice(terminalID: tid, text: "two"))
    #expect(model.notice == "two")
    model.dismissNotice()
    #expect(model.notice == nil)
    model.receive(.notice(terminalID: tid, text: "three"))
    var values = TerminalValues.sample
    values.content = .live(model)
    TerminalScreen.dismissNotice(values: values)
    #expect(model.notice == nil)
    model.receive(.notice(terminalID: tid, text: "four"))
    model.input(Data())
    #expect(model.notice == "four", "no key, no change")
    model.input(Data("x".utf8))
    #expect(model.notice == nil && calls.all.count == 1)
}

@MainActor @Test func a717_pasteAndRawBytes() {
    #expect(PhoneTerminalModel.pasted("a\nb\r\nc", bracketed: false) == Data("a\rb\rc".utf8))
    #expect(PhoneTerminalModel.pasted("hi\n", bracketed: true) == Data("\u{1b}[200~hi\n\u{1b}[201~".utf8))
    #expect(PhoneTerminalModel.pasted("a\u{1b}[201~b", bracketed: true) == Data("\u{1b}[200~a[201~b\u{1b}[201~".utf8), "the text cannot end the paste")
    var sent: [Data] = []
    let actions = TerminalActions(back: {}, selectTerminal: { _ in }, input: { sent.append($0) }, fit: { _, _ in })
    var values = TerminalValues.sample
    TerminalScreen.send(Data("p".utf8), values: values, actions: actions)
    TerminalScreen.send(Data(), values: values, actions: actions)
    values.closed = true
    TerminalScreen.send(Data("q".utf8), values: values, actions: actions)
    #expect(sent == [Data("p".utf8)])
}

@MainActor @Test func a717_fitNeedsASize() {
    var fits: [TerminalSizeRule.Size] = []
    let actions = TerminalActions(back: {}, selectTerminal: { _ in }, input: { _ in }, fit: { fits.append(TerminalSizeRule.Size(cols: $0, rows: $1)) })
    TerminalScreen.fit(width: 0, height: 0, actions: actions)
    TerminalScreen.fit(width: 300, height: 0, actions: actions)
    #expect(fits.isEmpty, "no size yet: no resize")
    TerminalScreen.fit(width: 300, height: 400, actions: actions)
    #expect(fits.count == 1)
}

@MainActor @Test func a717_cursorStaysInViewWhenTheKeyboardShows() {
    let (live, model, calls) = a717x_live(cols: 40, rows: 30, viewport: CGSize(width: 300, height: 700))
    var text = ""
    for index in 0..<29 { text += "row \(index)\r\n" }
    text += "prompt> "
    model.receive(.terminalOutput(terminalID: tid, bytes: Data(text.utf8)))
    #expect(live.placed.y == 0, "the grid fits: at the top")
    live.layout(viewport: CGSize(width: 300, height: 120))
    let line = live.contentSize.height / 30
    #expect(29 * line + live.placed.y >= 0 && 30 * line + live.placed.y <= 120 + 0.01, "the row of the cursor shows whole")
    #expect(live.cols == 40 && live.rows == 30 && calls.all.isEmpty, "nothing is resized")
}

@Test func a717_fixtureEchoesReturnAsALineEnd() {
    #expect(FixtureTransport.echoed(Data("ls\r".utf8)) == Data("ls\r\n".utf8))
    #expect(FixtureTransport.echoed(Data("a\r\nb\rc".utf8)) == Data("a\r\nb\r\nc".utf8))
    #expect(FixtureTransport.echoed(Data("x".utf8)) == Data("x".utf8))
}
