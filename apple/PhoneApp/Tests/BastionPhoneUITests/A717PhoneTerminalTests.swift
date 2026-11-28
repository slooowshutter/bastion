import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

#if os(macOS)
import AppKit
#endif

// Acceptance tests of card A717: the terminal of the phone (CONTRACTS-7.md
// 11.3, 11.5, CONTRACTS.md 12). The phone never changes the size of a
// terminal by itself; the one `resize_terminal` that it sends is "Fit to this
// phone". They run bodies of the cards built before (A707, A715, A708) and of
// A717. Each test first calls `PhoneTerminalModel` or the terminal screen, so
// before the card it stops at `notBuilt("A717")`.

private let terminalID = "term-1"

/// Every call that the terminal model made.
@MainActor
final class A717Calls {
    private(set) var all: [ConnectionCall] = []
    func add(_ call: ConnectionCall) { all.append(call) }
    var resizes: [ConnectionCall] { all.filter { if case .resize = $0 { true } else { false } } }
}

@MainActor
final class A717Fits {
    private(set) var all: [TerminalSizeRule.Size] = []
    func add(_ cols: Int, _ rows: Int) { all.append(TerminalSizeRule.Size(cols: cols, rows: rows)) }
}

/// A model with one record of `host` whose terminal is on screen, with a
/// recording surface.
@MainActor
private func a717_watched(_ host: PhoneTestHost) async throws -> (PhoneModel, PhoneTerminalModel, PhoneRecordingSurface, PhoneTempFolder) {
    let folder = try PhoneTempFolder().make()
    await host.set(snapshot: phoneSnapshot())
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let surface = PhoneRecordingSurface()
    let model = phoneModel(folder, host: host, keys: keys, surface: { surface })
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    model.watchTerminal(terminalID, on: record.id)
    let terminal = try #require(model.terminal)
    await phoneEventually("the reset of the stream, current") { terminal.size != nil && !terminal.catchingUp }
    return (model, terminal, surface, folder)
}

@MainActor @Test func a717_phoneNeverResizesByItself() async throws {
    let fit = PhoneTerminalModel.fitSize(width: 402, height: 600)
    let host = PhoneTestHost()
    let (model, terminal, sink, folder) = try await a717_watched(host)
    defer { folder.remove() }
    #expect(terminal.size == TerminalSizeRule.Size(cols: 80, rows: 24))
    #expect(sink.resets.last == TerminalSizeRule.Size(cols: 80, rows: 24))
    #expect(terminal.surface === sink, "the terminal object of the model")

    // Output first, then another device changes the size: the view takes
    // the new grid and keeps what it shows, and no command goes.
    try await host.pushOutput(Data("hi\r\n".utf8), terminal: terminalID)
    await phoneEventually("the output reached the view") { sink.bytes == Data("hi\r\n".utf8) }
    var info = BNTerminalInfo()
    info.terminalID = terminalID
    info.workspaceID = "ws-1"
    info.state = .running
    info.cols = 100
    info.rows = 30
    var upserted = BNHostEvent()
    upserted.terminalUpserted = info
    try await host.pushHostEvent(upserted)
    await phoneEventually("terminal_upserted reached the terminal model") { terminal.size == TerminalSizeRule.Size(cols: 100, rows: 30) }
    #expect(sink.resizes == [TerminalSizeRule.Size(cols: 100, rows: 30)], "a new grid")
    #expect(sink.resets.count == 1 && sink.bytes == Data("hi\r\n".utf8), "what was shown stays")
    // The owner types, the view and the keyboard change size.
    terminal.input(Data("ls\r".utf8))
    terminal.viewSizeChanged(CGSize(width: 402, height: 300))
    terminal.viewSizeChanged(CGSize(width: 874, height: 402))
    await phoneEventually("the input reached the host") { await host.inputs.reduce(Data(), +) == Data("ls\r".utf8) }
    // A reconnect, and a new reset.
    await host.dropAll()
    await phoneEventually("subscribed again and current") {
        let subscribes = await host.subscribes.filter { $0 == "term:\(terminalID)" }.count
        return subscribes == 2 && !terminal.catchingUp
    }
    #expect(await host.resizes.isEmpty, "no resize_terminal at a reset, an upsert, output, input, a change of the view or a reconnect")

    // "Fit to this phone": exactly one.
    terminal.fit(cols: fit.cols, rows: fit.rows)
    await phoneEventually("one resize") { await host.resizes.count == 1 }
    // A later call on the same ordered queue: any second resize would be there before it.
    terminal.input(Data("x".utf8))
    await phoneEventually("the later input") { await host.inputs.reduce(Data(), +) == Data("ls\rx".utf8) }
    #expect(await host.resizes.count == 1)
    let resizes = await host.resizes
    #expect(resizes.first?.terminalID == terminalID)
    #expect(resizes.first.map { Int($0.cols) } == fit.cols && resizes.first.map { Int($0.rows) } == fit.rows)
    await model.stop()
}
@MainActor @Test func a717_fitSendsOne() async throws {
    let size = PhoneTerminalModel.fitSize(width: 402, height: 600)
    #expect((45...75).contains(size.cols), "about 60 columns of 11 points across a phone, not \(size.cols)")
    #expect(size.rows > 20 && size.rows < 60, "\(size.rows) rows")
    #expect(PhoneTerminalModel.fitSize(width: 1, height: 1) == TerminalSizeRule.Size(cols: Limits.minTerminalSize, rows: Limits.minTerminalSize))
    let huge = PhoneTerminalModel.fitSize(width: 100_000, height: 100_000)
    #expect(huge == TerminalSizeRule.Size(cols: Limits.maxTerminalSize, rows: Limits.maxTerminalSize))
    #expect(PhoneTerminalModel.fitSize(width: 804, height: 600).cols >= size.cols * 2 - 1, "rounded down")

    // The button of the screen calls `fit` once, with that size.
    let fits = A717Fits()
    TerminalScreen.fit(
        width: 402, height: 600, actions: TerminalActions(back: {}, selectTerminal: { _ in }, input: { _ in }, fit: { fits.add($0, $1) }))
    #expect(fits.all == [size])

    // The model sends one resize, kept within the limits.
    let calls = A717Calls()
    let terminal = PhoneTerminalModel(terminalID: terminalID, surface: PhoneRecordingSurface()) { calls.add($0) }
    terminal.fit(cols: 1, rows: 5_000)
    #expect(calls.all == [.resize(terminalID: terminalID, cols: Limits.minTerminalSize, rows: Limits.maxTerminalSize)])
}

@MainActor @Test func a717_viewSizeChangesSendNothing() {
    let calls = A717Calls()
    let terminal = PhoneTerminalModel(terminalID: terminalID, surface: PhoneRecordingSurface()) { calls.add($0) }
    terminal.receive(.terminalReset(terminalID: terminalID, cols: 80, rows: 24))
    terminal.receive(.terminalCatchingUp(terminalID: terminalID, false))
    for size in [CGSize(width: 402, height: 600), CGSize(width: 402, height: 300), CGSize(width: 874, height: 402)] {
        terminal.viewSizeChanged(size)
    }
    #expect(terminal.viewSize == CGSize(width: 874, height: 402))
    terminal.input(Data("a".utf8))
    #expect(calls.all == [.input(Data("a".utf8), terminalID: terminalID)], "a change of the view sends no size")
    #expect(terminal.size == TerminalSizeRule.Size(cols: 80, rows: 24), "the grid stays the size of the host")
}

@MainActor @Test func a717_noticeAndClosed() {
    let terminal = PhoneTerminalModel(terminalID: terminalID, surface: PhoneRecordingSurface()) { _ in }
    terminal.receive(.notice(terminalID: terminalID, text: "2 keys were not sent: the terminal has a new process."))
    #expect(terminal.notice == "2 keys were not sent: the terminal has a new process.")
    terminal.receive(.notice(terminalID: "other", text: "not this one"))
    #expect(terminal.notice == "2 keys were not sent: the terminal has a new process.")
    terminal.receive(.terminalReset(terminalID: terminalID, cols: 80, rows: 24))
    #expect(terminal.notice == "2 keys were not sent: the terminal has a new process.", "a notice that comes with a reset stays")
    terminal.input(Data("a".utf8))
    #expect(terminal.notice == nil, "it goes when the owner types again")
    #expect(terminal.closed == false)
    terminal.receive(.terminalClosed(terminalID: terminalID))
    #expect(terminal.closed)
}

@MainActor @Test func a717_outputIsBounded() throws {
    // The real surface keeps at most `Limits.clientScrollbackLines` lines.
    let real = PhoneTerminalModel.makeSurface()
    let terminal = PhoneTerminalModel(terminalID: terminalID, surface: real) { _ in }
    terminal.receive(.terminalReset(terminalID: terminalID, cols: 80, rows: 24))
    var lines = Data()
    for index in 0..<(Limits.clientScrollbackLines + 2_000) { lines += Data("line \(index)\r\n".utf8) }
    terminal.receive(.terminalOutput(terminalID: terminalID, bytes: lines))
    #expect(real.scrollbackLines > 0)
    #expect(real.scrollbackLines <= Limits.clientScrollbackLines)

    // Every byte reaches the surface once, in order, chunk by chunk.
    let recorder = PhoneRecordingSurface()
    let recorded = PhoneTerminalModel(terminalID: terminalID, surface: recorder) { _ in }
    recorded.receive(.terminalReset(terminalID: terminalID, cols: 80, rows: 24))
    var stream = Data()
    for index in 0..<200 {
        let bytes = Data(repeating: UInt8(index % 251), count: 65_536)
        stream += bytes
        recorded.receive(.terminalOutput(terminalID: terminalID, bytes: bytes))
    }
    #expect(recorder.bytes == stream)
}

@MainActor @Test func a717_viewMadeAgainShowsTheSameTerminal() async throws {
    #expect(PhoneTerminalModel.zoom(1) == 1)
    let host = PhoneTestHost()
    let (model, terminal, surface, folder) = try await a717_watched(host)
    defer { folder.remove() }
    try await host.pushOutput(Data("kept\r\n".utf8), terminal: terminalID)
    await phoneEventually("shown") { surface.bytes == Data("kept\r\n".utf8) }
    // SwiftUI makes the screen again (back and forth in the stack): the same
    // terminal object, with its content, and no reset.
    var values = TerminalValues.sample
    values.content = .live(terminal)
    _ = TerminalScreen(values: values, actions: .none)
    _ = TerminalScreen(values: values, actions: .none)
    #expect(model.terminal === terminal)
    #expect(terminal.surface === surface)
    #expect(surface.resets.count == 1 && surface.bytes == Data("kept\r\n".utf8))
    await model.stop()
}

@MainActor @Test func a717_zoomBounds() {
    #expect(PhoneTerminalModel.zoom(0.4) == 1, "1 is fit, the smallest")
    #expect(PhoneTerminalModel.zoom(1) == 1)
    #expect(PhoneTerminalModel.zoom(2.5) == 2.5)
    #expect(PhoneTerminalModel.zoom(9) == CGFloat(Limits.terminalZoomMax))
    // The grid fits the width: half the columns, twice the font.
    let eighty = PhoneTerminalModel.fontSize(width: 400, cols: 80)
    #expect(eighty > 0)
    #expect(abs(PhoneTerminalModel.fontSize(width: 400, cols: 40) - eighty * 2) < 0.001)
    #expect(abs(PhoneTerminalModel.fontSize(width: 200, cols: 40) - eighty) < 0.001)
}

@MainActor @Test func a717_fixtureTerminalShowsTheSampleBytes() async throws {
    #expect(PhoneTerminalModel.zoom(1) == 1)
    let keys = try FixtureHost.keys()
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let sink = PhoneRecordingSurface()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { _ in FixtureDialer() }, hasTailnet: { true }, timing: phoneTestTiming, makeTerminalSurface: { sink })
    model.start()
    await phoneEventually("the fixture is ready") { model.hosts.first?.state == .ready }
    model.watchTerminal(PhoneTerminalSample.tabs[0].id, on: FixtureHost.recordID)
    let bytes = try PhoneTerminalSample.bytes.get()
    await phoneEventually("the sample bytes, once, in order") { sink.bytes == bytes }
    await model.stop()
}

// The wiring of card A708 for the terminal (`terminalValues`,
// `terminalActions`), tested here: it runs the terminal model of A717, which
// is built after A708.

@MainActor @Test func a717_terminalValuesFromTheModel() async throws {
    #expect(PhoneTerminalModel.zoom(1) == 1)
    let host = PhoneTestHost()
    let (model, terminal, _, folder) = try await a717_watched(host)
    defer { folder.remove() }
    let values = try #require(PhoneRoot.terminalValues(of: model, workspaceID: "ws-1"))
    #expect(values.content == .live(terminal))
    #expect(values.terminalID == terminalID)
    #expect(values.size == terminal.size)
    #expect(values.catchingUp == false)
    await host.dropAll()
    await phoneEventually("subscribed again") { await host.subscribes.filter { $0 == "term:\(terminalID)" }.count == 2 }
    await phoneEventually("catchingUp follows the model") {
        PhoneRoot.terminalValues(of: model, workspaceID: "ws-1")?.catchingUp == terminal.catchingUp && !terminal.catchingUp
    }
    model.unwatchTerminal()
    #expect(PhoneRoot.terminalValues(of: model, workspaceID: "ws-1") == nil)
    await model.stop()
}

@MainActor @Test func a717_terminalActionsReachTheModel() async throws {
    #expect(PhoneTerminalModel.zoom(1) == 1)
    let host = PhoneTestHost()
    let (model, terminal, _, folder) = try await a717_watched(host)
    defer { folder.remove() }
    let actions = PhoneRoot.terminalActions(of: model, back: {})
    actions.input(Data("ls\r".utf8))
    actions.fit(40, 20)
    await phoneEventually("input and one resize") {
        let input = await host.inputs.reduce(Data(), +) == Data("ls\r".utf8)
        let resizes = await host.resizes.map { [Int($0.cols), Int($0.rows)] }
        return input && resizes == [[40, 20]]
    }
    actions.selectTerminal("term-2")
    #expect(model.terminal?.terminalID == "term-2")
    #expect(model.terminal !== terminal)
    await phoneEventually("the other terminal is watched") { await host.activeStreams().contains("term:term-2") }
    await model.stop()
}

#if os(macOS)
@MainActor @Test func a717_pictureWithTheFitButton() throws {
    var values = TerminalValues.sample
    values.size = TerminalSizeRule.Size(cols: 80, rows: 24)
    expectThemePicture(try phonePicture(TerminalScreen(values: values, actions: .none)), "a terminal of 80 columns, scaled to the width", colors: 20)
    #expect(TerminalScreen.fitLabel == "Fit to this phone")
}

@MainActor @Test func a717_pictureWhileCatchingUp() throws {
    var values = TerminalValues.sample
    values.catchingUp = true
    values.notice = "1 key was not sent: the terminal has a new process."
    expectThemePicture(try phonePicture(TerminalScreen(values: values, actions: .none)), "a terminal that catches up, with a notice", colors: 20)
}
#endif
