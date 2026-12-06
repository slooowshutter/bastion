import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

#if os(macOS)
import AppKit
#endif

// Test support of the phone cards, owned by S7e: the seams that the tests
// fill (the life of the app, the name of the phone, a temp folder, a paired
// record), events of a chat, and the check of a picture. No acceptance test
// of a card here (the `s7e_` tests of the bars are in `S7eBarsTests.swift`).
// A later card does not change this file: a card that needs more adds a
// support file of its own, named with its prefix.

/// The life of the app, told by the test.
@MainActor
final class FakeLife: PhoneLife {
    let phases: AsyncStream<PhoneScenePhase>
    private let emit: AsyncStream<PhoneScenePhase>.Continuation
    private(set) var begun = 0
    private(set) var ended = 0
    private var expire: (@MainActor @Sendable () -> Void)?

    init() {
        (phases, emit) = AsyncStream.makeStream(of: PhoneScenePhase.self)
    }

    func send(_ phase: PhoneScenePhase) { emit.yield(phase) }
    func finish() { emit.finish() }

    /// iOS ends the background task now, sooner than the app did.
    func expireNow() { expire?() }

    func beginBackground(_ expired: @escaping @MainActor @Sendable () -> Void) -> @MainActor @Sendable () -> Void {
        begun += 1
        expire = expired
        return { [weak self] in self?.ended += 1 }
    }
}

/// The name of the phone, given by the test.
@MainActor
final class FakeName: DeviceName {
    var name = "Marc's iPhone"
}

/// A temp folder for one test.
struct PhoneTempFolder {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("s7e-\(UUID().uuidString.prefix(8).lowercased())")

    func make() throws -> PhoneTempFolder {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return self
    }

    var folder: PhoneFolder { PhoneFolder(url: url) }
    var records: HostRecordFile { HostRecordFile(url: url.appendingPathComponent("hosts.json")) }
    var pairing: PairingFile { PairingFile(url: url.appendingPathComponent("pairing.json")) }

    func remove() { try? FileManager.default.removeItem(at: url) }
}

struct PhoneTestFailure: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}

/// A record paired with `host`: its key made in `keys` under its ID, and its
/// device registered on `host` with that key, as `devices.json` would hold it.
func pairedRecord(
    id: String = BastionID.make(), name: String = "Home Mac", color: String = "#4ade80", url: URL? = phoneTestURL, host: PhoneTestHost,
    keys: MemoryDeviceKeys
) async throws -> HostRecord {
    let key = try keys.makeKey(account: id)
    guard let url else { throw PhoneTestFailure("no test URL") }
    var record = HostRecord(
        id: id, name: name, shortName: String(name.prefix(8)), colorHex: color, endpoint: .webSocket(url: url), deviceID: BastionID.make())
    record.firstHostID = phoneTestHostID
    record.hostKey = KeyProofs.hex(await host.publicKey)
    await host.register(deviceID: record.deviceID, key: key)
    return record
}

/// A model on `folder`, whose every endpoint dials `host`. `surface` makes
/// the terminal object of a watched terminal (the SwiftTerm surface of card
/// A717 when not given).
@MainActor
func phoneModel(
    _ folder: PhoneTempFolder, host: PhoneTestHost, keys: MemoryDeviceKeys, life: FakeLife = FakeLife(),
    colorFor: @escaping @Sendable ([HostRecord]) -> String = { _ in "#4ade80" }, hasTailnet: @escaping @Sendable () -> Bool = { true },
    surface: (@MainActor () -> any PhoneTerminalSink)? = nil
) -> PhoneModel {
    PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: life, names: FakeName(), colorFor: colorFor, build: "test",
        makeDialer: { PhoneTestDialer(host: host, url: $0) }, hasTailnet: hasTailnet, timing: phoneTestTiming,
        makeTerminalSurface: surface ?? PhoneTerminalModel.makeSurface)
}

/// A terminal object that records what it was given.
@MainActor
final class PhoneRecordingSurface: PhoneTerminalSink {
    private(set) var resets: [TerminalSizeRule.Size] = []
    private(set) var resizes: [TerminalSizeRule.Size] = []
    /// What the screen holds since the last reset.
    private(set) var bytes = Data()
    func reset(cols: Int, rows: Int) {
        resets.append(TerminalSizeRule.Size(cols: cols, rows: rows))
        bytes = Data()
    }
    func resize(cols: Int, rows: Int) { resizes.append(TerminalSizeRule.Size(cols: cols, rows: rows)) }
    func feed(_ bytes: Data) { self.bytes += bytes }
    var scrollbackLines: Int { 0 }
}

/// Waits until `condition` holds, or records an issue after `seconds`.
///
/// The seconds count only the turns this wait really had. A test that draws
/// pictures holds the main actor for seconds with no `await`, and such tests
/// run back to back: neither this loop nor the readers of the model get a
/// turn meanwhile. Counted by the wall clock, the wait ended before the
/// model had run at all (found by the check of A715). So a sleep that another
/// test held up counts for a few steps at most, and the condition is read
/// once more at the end.
@MainActor
func phoneEventually(_ what: String, seconds: Double = 10, _ condition: @MainActor () async -> Bool) async {
    let clock = ContinuousClock()
    let step = Duration.milliseconds(5)
    var left = Duration.seconds(seconds)
    while left > .zero {
        if await condition() { return }
        let before = clock.now
        try? await Task.sleep(for: step)
        left -= min(clock.now - before, step * 4)
    }
    if await condition() { return }
    Issue.record("not in \(seconds) seconds: \(what)")
}

/// A host snapshot with one ready workspace and one chat in it.
func phoneSnapshot(
    workspace: String = "ws-1", name: String = "Standings tie-break", chat: String = "chat-1", chatState: BNSessionState = .idle,
    lastSeq: UInt64 = 0
) -> BNHostSnapshot {
    var snapshot = BNHostSnapshot()
    var project = BNProject()
    project.projectID = "proj-1"
    project.name = "bastion"
    snapshot.projects = [project]
    var space = BNWorkspace()
    space.workspaceID = workspace
    space.projectID = project.projectID
    space.name = name
    space.branch = "bern/standings-tie-break"
    space.state = .ready
    snapshot.workspaces = [space]
    var record = BNChat()
    record.chatID = chat
    record.workspaceID = workspace
    record.title = "Tie-break rule"
    record.state = chatState
    record.lastSeq = lastSeq
    snapshot.chats = [record]
    return snapshot
}

/// The reset of a chat with that record, at `seq`.
func phoneSession(chat: String = "chat-1", seq: UInt64 = 0) -> BNSessionReset {
    var reset = BNSessionReset()
    reset.seq = seq
    reset.chat = phoneSnapshot(chat: chat).chats[0]
    return reset
}

/// A turn that starts (`seq`) and ends with `status` (`seq + 1`).
func phoneTurn(_ id: String, from seq: UInt64, status: BNTurnStatus) -> [BNAgentEvent] {
    var started = BNAgentEvent()
    started.seq = seq
    started.turnID = id
    started.turnStarted = BNTurnStarted()
    var ended = BNAgentEvent()
    ended.seq = seq + 1
    ended.turnID = id
    ended.turnCompleted.status = status
    return [started, ended]
}

/// An approval request of the tool `tool`, at `seq`.
func phoneApproval(_ requestID: String, tool: String, seq: UInt64) -> BNAgentEvent {
    var event = BNAgentEvent()
    event.seq = seq
    event.itemID = "item-\(requestID)"
    event.approvalRequested.requestID = requestID
    event.approvalRequested.toolName = tool
    event.approvalRequested.options = [.allowOnce, .deny]
    return event
}

#if os(macOS)
/// `view` drawn as a screen of the phone, through `PhoneSnapshot`, as it is:
/// no background is added, so a view that draws a wrong one shows it.
@MainActor
func phonePicture<Screen: View>(_ view: Screen) throws -> NSBitmapImageRep {
    let png = try PhoneSnapshot.png(drawing: view)
    guard let bitmap = NSBitmapImageRep(data: png) else { throw PhoneTestFailure("the picture is not a PNG") }
    return bitmap
}

private func phoneRGBA(_ bitmap: NSBitmapImageRep, _ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
    guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return (0, 0, 0, 0) }
    return (Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255), Int(c.alphaComponent * 255))
}

/// `color` as `phonePicture` draws it. The picture goes through the color
/// space of the Mac, which moves the dark greys of the theme by a few steps,
/// so a test compares with the drawn value, never with the hex of the theme.
@MainActor func drawnColor(_ color: Color, dimmed: Double = 0) -> (r: Int, g: Int, b: Int) {
    let key = "\(color)/\(dimmed)"
    if let known = drawnColors[key] { return known }
    guard let bitmap = try? phonePicture(color.overlay(Color.black.opacity(dimmed)).ignoresSafeArea()) else { return (-99, -99, -99) }
    let p = phoneRGBA(bitmap, bitmap.pixelsWide / 2, bitmap.pixelsHigh / 2)
    drawnColors[key] = (p.r, p.g, p.b)
    return (p.r, p.g, p.b)
}

@MainActor private var drawnColors: [String: (r: Int, g: Int, b: Int)] = [:]

/// True when `p` is within `spread` of `color` in each channel.
func phoneNear(_ p: (r: Int, g: Int, b: Int), _ color: (r: Int, g: Int, b: Int), _ spread: Int = 3) -> Bool {
    abs(p.r - color.r) <= spread && abs(p.g - color.g) <= spread && abs(p.b - color.b) <= spread
}

/// A picture of a new screen state is not blank and is in the colors of the
/// theme. The part that the view drew is the box around every pixel that is
/// not clear (sampled every third pixel) (a full screen fills the picture; a bar is a strip): every
/// pixel of that box is opaque, its four corners are the `bg` of the theme
/// (or `surface`, for a part that sits on a card, `bg` behind a sheet, or
/// the black of another app behind the card of the share extension),
/// it has more than `least` colors, and some of it is a text color of the
/// theme (`text`, `body`, `soft` or `mute`). A view on a wrong background, or
/// with clear holes, fails. The colors are those of Graphite since the
/// owner's redesign of 24 Nov 2026 (they were design 15's black before).
@MainActor func expectThemePicture(_ bitmap: NSBitmapImageRep, _ what: String, colors least: Int = 8) {
    typealias C = PhoneTheme.Color
    let texts = [C.text, C.body, C.soft, C.mute].map { drawnColor($0) }
    // Black: the app behind the card of the share extension, in its pictures.
    let grounds = [drawnColor(C.bg), drawnColor(C.drawer), drawnColor(C.surface), drawnColor(C.bg, dimmed: 0.55), drawnColor(C.bg, dimmed: 0.6), (r: 0, g: 0, b: 0)]
    var (minX, minY, maxX, maxY) = (Int.max, Int.max, -1, -1)
    for y in stride(from: 0, to: bitmap.pixelsHigh, by: 3) {
        for x in stride(from: 0, to: bitmap.pixelsWide, by: 3) where phoneRGBA(bitmap, x, y).a > 0 {
            (minX, minY, maxX, maxY) = (min(minX, x), min(minY, y), max(maxX, x), max(maxY, y))
        }
    }
    guard maxX >= 0 else {
        Issue.record("\(what) drew nothing")
        return
    }
    var colors = Set<Int>()
    var themeText = false
    var clear = 0
    for y in stride(from: minY, through: maxY, by: 3) {
        for x in stride(from: minX, through: maxX, by: 3) {
            let p = phoneRGBA(bitmap, x, y)
            if p.a < 255 { clear += 1 }
            colors.insert(p.r << 16 | p.g << 8 | p.b)
            if !themeText, texts.contains(where: { phoneNear((p.r, p.g, p.b), $0) }) { themeText = true }
        }
    }
    #expect(clear == 0, "\(what): \(clear) pixels of what it drew are not opaque")
    for (x, y) in [(minX, minY), (maxX, minY), (minX, maxY), (maxX, maxY)] {
        let p = phoneRGBA(bitmap, x, y)
        let ground = grounds.contains { phoneNear((p.r, p.g, p.b), $0, 2) }
        #expect(ground && p.a == 255, "\(what): the corner \(x),\(y) is not bg or surface but \(p)")
    }
    #expect(colors.count > least, "\(what) drew \(colors.count) colors")
    #expect(themeText, "\(what) has no text in the colors of the theme")
}
#endif
