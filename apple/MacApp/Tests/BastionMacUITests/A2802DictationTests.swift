import AppKit
import BastionKit
import Foundation
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A2802 (CONTRACTS-28.md 1, 4.1, 4.2, 4.4): the mic of every
// chat composer of the Mac app, and the Dictation row of Settings → Voice.
// The composer alone in each phase of a dictation; the chat of the fixture
// window joined to a host in memory, so a tap of the mic is checked by the
// `dictate:` stream that the host got and the words by the draft they land
// in; and the row of the Voice page. Pictures in `shotsDir` ("a2802-*.png").

private typealias Look = Theme.Chat

// MARK: - The composer alone

/// The moment of the tap, and the clock of the composer 12 seconds later.
private let tap = Date(timeIntervalSince1970: 1_794_493_380)

private var reference: ComposerModel {
    var model = ComposerModel()
    model.modelList = .loaded(AgentSamples.claudeModels)
    model.modelID = "opus"
    model.effort = "xhigh"
    model.account = "a"
    model.accounts = ["a", "work"]
    model.hostName = "Home Mac"
    model.hostColorHex = "#4ade80"
    return model
}

/// A composer in a window that is never shown, owned as the chat owns it:
/// `.draftChanged` sets the draft of its model.
@MainActor
private final class Bench {
    let composer: ComposerView
    let seen = Seen<ComposerAction>()
    let width: CGFloat
    var clock = tap.addingTimeInterval(12.4)
    private var window: NSWindow?

    init(_ model: ComposerModel = reference, width: CGFloat = Theme.Metric.referenceSize.width) {
        composer = ComposerView(model: model)
        self.width = width
        composer.now = { [weak self] in self?.clock ?? tap }
        composer.onAction = { [seen, weak composer] action in
            seen.actions.append(action)
            guard let composer, case .draftChanged(let text) = action else { return }
            var next = composer.model
            next.draft = text
            composer.model = next
        }
        window = host(composer, size: NSSize(width: width, height: composer.preferredHeight))
    }

    func layout() {
        composer.frame = NSRect(x: 0, y: 0, width: width, height: composer.preferredHeight)
        composer.layoutSubtreeIfNeeded()
    }

    func set(_ change: (inout ComposerModel) -> Void) {
        var model = composer.model
        change(&model)
        composer.model = model
        layout()
    }

    var textView: NSTextView? { find(composer, ComposerID.text) as? NSTextView }

    func type(_ text: String) {
        guard let view = textView else { return }
        view.insertText(text, replacementRange: NSRange(location: (view.string as NSString).length, length: 0))
        layout()
    }

    func key(_ code: UInt16, _ characters: String) -> Bool {
        guard
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
        else { return false }
        let taken = composer.handleKey(event)
        layout()
        return taken
    }

    func enabled(_ id: String) -> Bool {
        isShown(composer, id) && (find(composer, id) as? NSControl)?.isEnabled == true
    }
}

private let a2802Escape: UInt16 = 53
private let a2802Return: UInt16 = 36

/// The controls of the normal row, which the dictation bar replaces.
private let normalRow = [
    ComposerID.model, ComposerID.effort, ComposerID.account, ComposerID.attach, ComposerID.dictate, ComposerID.host, ComposerID.send,
    ComposerID.stop,
]
/// The parts of the dictation bar.
private let barParts = [
    ComposerID.dictateCancel, ComposerID.dictateLevel, ComposerID.dictateTime, ComposerID.dictateSpinner, ComposerID.dictateStatus,
    ComposerID.dictateDone,
]

/// The parts of the row that are on the screen, with their frames in `composer`.
@MainActor
private func shownParts(_ composer: NSView) -> [(id: String, frame: NSRect)] {
    (barParts + normalRow).compactMap { id in
        guard let view = find(composer, id), !view.isHiddenOrHasHiddenAncestor else { return nil }
        return (id, topFrame(view, in: composer))
    }
}

/// The pairs of parts of the row that touch, as "<id> & <id>".
@MainActor
private func overlaps(_ composer: NSView) -> [String] {
    let parts = shownParts(composer)
    var out: [String] = []
    for (index, first) in parts.enumerated() {
        for second in parts.dropFirst(index + 1) where first.frame.intersects(second.frame) {
            out.append("\(first.id) & \(second.id)")
        }
    }
    return out
}

/// A level of the mic that sounds like someone who speaks: words of 300 to
/// 800 ms that rise and fall, a short breath between two, now and then a
/// pause. The same on every run.
private func speech(_ count: Int) -> [Float] {
    var seed: UInt32 = 2802
    func random() -> Float {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        return Float(seed >> 8) / Float(1 << 24)
    }
    var levels: [Float] = (0..<6).map { _ in 0.03 + random() * 0.05 }
    while levels.count < count {
        let length = 3 + Int(random() * 6)
        let peak = 0.45 + random() * 0.3
        for step in 0..<length {
            let shape = sin(Float.pi * (Float(step) + 0.5) / Float(length))
            levels.append(0.12 + (peak - 0.12) * shape * (0.7 + 0.3 * random()))
        }
        let pause = random() < 0.15 ? 5 + Int(random() * 4) : 1 + Int(random() * 2)
        for _ in 0..<pause { levels.append(0.03 + random() * 0.06) }
    }
    return Array(levels.prefix(count))
}

/// The composer on the ground of the window, as the chat shows it, for a picture.
@MainActor
private func picture(_ bench: Bench, _ name: String) throws -> Data {
    let page = NSView()
    page.wantsLayer = true
    page.layer?.backgroundColor = Theme.Color.bg.cgColor
    // The box touches the top of the composer: some of the chat above it.
    let height = bench.composer.preferredHeight
    let above = Look.composerBottomPadding
    page.addSubview(bench.composer)
    bench.composer.frame = NSRect(x: 0, y: 0, width: bench.width, height: height)
    let png = try Snapshotter.png(of: page, size: NSSize(width: bench.width, height: height + above))
    try png.write(to: shotsDir.appendingPathComponent(name))
    return png
}

@MainActor @Test func a2802_theMicOfTheComposerAsksForADictation() throws {
    let bench = Bench()
    #expect(bench.enabled(ComposerID.dictate))
    #expect(barParts.allSatisfy { find(bench.composer, $0) == nil }, "no bar before the tap")
    #expect(press(bench.composer, ComposerID.dictate))
    #expect(bench.seen.actions == [.dictate])
    let png = try picture(bench, "a2802-composer-idle.png")
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.005)

    // A composer that is off has its mic off (4.1).
    bench.set { $0.isEnabled = false }
    #expect(isShown(bench.composer, ComposerID.dictate) && !bench.enabled(ComposerID.dictate))
}

@MainActor @Test func a2802_whileItListensTheRowIsTheDictationBar() throws {
    let bench = Bench()
    bench.set { $0.dictation = ComposerDictation(startedAt: tap, level: 0.6) }
    let composer = bench.composer

    // ✕ at the left, the level, the time since the tap, ✓ in the place of send.
    for id in [ComposerID.dictateCancel, ComposerID.dictateDone] { #expect(bench.enabled(id), "\(id)") }
    #expect(isShown(composer, ComposerID.dictateLevel) && isShown(composer, ComposerID.dictateTime))
    #expect(text(composer, ComposerID.dictateTime) == "0:12")
    #expect(!isShown(composer, ComposerID.dictateSpinner) && !isShown(composer, ComposerID.dictateStatus))
    // The pickers, attach, the mic and "Runs on" are gone: the row is the bar.
    #expect(normalRow.allSatisfy { !isShown(composer, $0) }, "\(normalRow.filter { isShown(composer, $0) })")
    let frames = Dictionary(uniqueKeysWithValues: shownParts(composer).map { ($0.id, $0.frame) })
    let cancel = try #require(frames[ComposerID.dictateCancel])
    let level = try #require(frames[ComposerID.dictateLevel])
    let time = try #require(frames[ComposerID.dictateTime])
    let done = try #require(frames[ComposerID.dictateDone])
    #expect(cancel.maxX < level.minX && level.maxX < time.minX && time.maxX < done.minX, "from the left: ✕, the level, the time, ✓")
    #expect(abs(cancel.width - Look.attachButton) < 0.5 && abs(done.width - Look.sendButton) < 0.5)
    #expect(overlaps(composer).isEmpty, "\(overlaps(composer))")
    let box = topFrame(try #require(find(composer, ComposerID.box)), in: composer)
    #expect(shownParts(composer).allSatisfy { box.contains($0.frame) })
    #expect(cutLabels(composer).isEmpty && strays(composer).isEmpty, "\(cutLabels(composer)) \(strays(composer))")
    // An empty box says that it listens.
    #expect(text(composer, ComposerID.placeholder) == "Listening…" && isShown(composer, ComposerID.placeholder))

    // ✕ and ✓ send their actions; Escape is ✕ and Return is ✓.
    #expect(press(composer, ComposerID.dictateCancel) && press(composer, ComposerID.dictateDone))
    #expect(bench.key(a2802Escape, "\u{1b}") && bench.key(a2802Return, "\r"))
    #expect(bench.seen.actions == [.dictateCancel, .dictateDone, .dictateCancel, .dictateDone])

    // The level moves the bars alone: no part of the bar is made again.
    let meter = try #require(find(composer, ComposerID.dictateLevel) as? DictationMeter)
    let cancelButton = find(composer, ComposerID.dictateCancel)
    bench.set { $0.dictation?.level = 0.95 }
    #expect(meter.level == 0.95 && find(composer, ComposerID.dictateLevel) === meter && find(composer, ComposerID.dictateCancel) === cancelButton)
    // The end of a turn meanwhile does not make the bar again either.
    bench.set { $0.isRunning = true }
    #expect(find(composer, ComposerID.dictateLevel) === meter)

    // The time says the whole seconds of the clock.
    bench.clock = tap.addingTimeInterval(65.9)
    composer.refreshDictationTime()
    bench.layout()
    #expect(text(composer, ComposerID.dictateTime) == "1:05")
    #expect(ComposerView.elapsedText(0) == "0:00" && ComposerView.elapsedText(599.99) == "9:59" && ComposerView.elapsedText(600) == "10:00")

    // The owner may type meanwhile: the bar stays.
    bench.type("Fix")
    #expect(bench.seen.actions.last == .draftChanged("Fix") && isShown(composer, ComposerID.dictateDone))

    meter.record(speech(260))
    bench.clock = tap.addingTimeInterval(12.4)
    composer.refreshDictationTime()
    bench.set { $0.draft = "Make the tie-break use goal difference, then" }
    let png = try picture(bench, "a2802-composer-listening.png")
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.005)

    // The bar ends: the normal row is back.
    bench.set { $0.dictation = nil }
    #expect(barParts.allSatisfy { !isShown(composer, $0) } && bench.enabled(ComposerID.dictate) && bench.enabled(ComposerID.send))
}

@MainActor @Test func a2802_afterDoneTheBarSaysTranscribing() throws {
    let bench = Bench()
    bench.set {
        $0.draft = "Make the tie-break use goal difference."
        $0.dictation = ComposerDictation(isFinishing: true, startedAt: tap)
    }
    let composer = bench.composer
    #expect(isShown(composer, ComposerID.dictateSpinner) && text(composer, ComposerID.dictateStatus) == "Transcribing…")
    #expect(!isShown(composer, ComposerID.dictateLevel) && !isShown(composer, ComposerID.dictateTime))
    #expect(isShown(composer, ComposerID.dictateDone) && !bench.enabled(ComposerID.dictateDone), "✓ is off while the last words come")
    #expect(bench.enabled(ComposerID.dictateCancel), "✕ still gives the text back")
    #expect(overlaps(composer).isEmpty && cutLabels(composer).isEmpty, "\(overlaps(composer)) \(cutLabels(composer))")
    // Return does nothing more; Escape is ✕.
    #expect(bench.key(a2802Return, "\r"))
    #expect(bench.seen.actions.isEmpty)
    #expect(bench.key(a2802Escape, "\u{1b}") && bench.seen.actions == [.dictateCancel])
    let png = try picture(bench, "a2802-composer-transcribing.png")
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.005)
}

@MainActor @Test func a2802_anErrorAfterTheEndIsALineUnderTheText() throws {
    let bench = Bench()
    bench.set { $0.draft = "Make the tie-break use goal" }
    let plain = bench.composer.preferredHeight
    let line = "The connection to the host ended. The words until then are in the text."
    bench.set { $0.dictationError = line }
    let composer = bench.composer
    let label = try #require(find(composer, ComposerID.dictateError) as? NSTextField)
    #expect(label.stringValue == line && isShown(composer, ComposerID.dictateError))
    #expect(close(label.textColor, Theme.Color.del))
    #expect(composer.preferredHeight > plain, "the box makes room for it")
    // Under the text, above the row; the normal row is back.
    let textFrame = topFrame(try #require(find(composer, ComposerID.text)?.enclosingScrollView), in: composer)
    let lineFrame = topFrame(label, in: composer)
    let mic = topFrame(try #require(find(composer, ComposerID.dictate)), in: composer)
    #expect(textFrame.maxY <= lineFrame.minY + 0.5 && lineFrame.maxY <= mic.minY + 0.5, "\(textFrame) \(lineFrame) \(mic)")
    #expect(bench.enabled(ComposerID.dictate) && strays(composer).isEmpty)
    let png = try picture(bench, "a2802-composer-error.png")
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.005)

    // A new dictation hides it; with no line the box is as before.
    bench.set { $0.dictation = ComposerDictation(startedAt: tap) }
    #expect(find(composer, ComposerID.dictateError) == nil)
    bench.set {
        $0.dictation = nil
        $0.dictationError = nil
    }
    #expect(find(composer, ComposerID.dictateError) == nil && abs(composer.preferredHeight - plain) < 0.5)
}

@MainActor @Test func a2802_nothingOverlapsAtANarrowWidth() throws {
    for finishing in [false, true] {
        for width in [Look.composerMaxWidth + 2 * Look.composerSidePadding, 440, 250, 200, 150] {
            let bench = Bench(width: width)
            bench.set { $0.dictation = ComposerDictation(isFinishing: finishing, startedAt: tap, level: 0.5) }
            let composer = bench.composer
            #expect(overlaps(composer).isEmpty, "\(width): \(overlaps(composer))")
            #expect(isShown(composer, ComposerID.dictateCancel) && isShown(composer, ComposerID.dictateDone), "\(width): ✕ and ✓ always stay")
            let box = topFrame(try #require(find(composer, ComposerID.box)), in: composer)
            #expect(shownParts(composer).allSatisfy { box.contains($0.frame) }, "\(width): inside the box")
            #expect(cutLabels(composer).isEmpty, "\(width): \(cutLabels(composer))")
            if !finishing, width >= 250 {
                #expect(isShown(composer, ComposerID.dictateTime) && isShown(composer, ComposerID.dictateLevel), "\(width)")
            }
            if finishing, width >= 250 {
                #expect(isShown(composer, ComposerID.dictateStatus), "\(width)")
            }
            if finishing, width >= 300 {
                #expect(!isCut(composer, ComposerID.dictateStatus), "\(width)")
            }
        }
    }
}

@MainActor @Test func a2802_theLevelIsDotsInSilenceAndWholeBarsWhenLoud() throws {
    #expect(DictationMeter.height(of: 0) == 0 && DictationMeter.height(of: Look.dictationQuiet) == 0)
    #expect(DictationMeter.height(of: Look.dictationLoud) == 1 && DictationMeter.height(of: 1) == 1)
    let middle = DictationMeter.height(of: (Look.dictationQuiet + Look.dictationLoud) / 2)
    #expect(middle > 0.45 && middle < 0.55)
    let meter = DictationMeter()
    meter.record([0, 0.5, 1])
    #expect(meter.bars.count == 3 && meter.bars.last == 1)
    meter.record(Array(repeating: 0.4, count: 1000))
    #expect(meter.bars.count <= 400, "the bars that no composer shows are let go")
    #expect(meter.hitTest(.zero) == nil, "it takes no click")
}

// MARK: - The chat of the window, on a host in memory

/// A host in memory: it answers the handshake (protocol 2), the pings, the
/// `host` stream and each command with `done`, and keeps the subscribes of
/// `dictate:`, their audio and the unsubscribes.
private actor DictateHost {
    private var queue: [Data?] = []
    private var waiter: CheckedContinuation<Data?, Never>?
    private var open = true
    private(set) var dictations: [BNSubscribe] = []
    private(set) var unsubscribes: [UInt32] = []
    private(set) var audio: [BNTalkAudio] = []
    private(set) var commands: [BNCommand] = []

    func next() async -> Data? {
        if !queue.isEmpty { return queue.removeFirst() }
        guard open else { return nil }
        return await withCheckedContinuation { waiter = $0 }
    }

    private func push(_ frame: Data?) {
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: frame)
        } else {
            queue.append(frame)
        }
    }

    func cut() {
        guard open else { return }
        open = false
        push(nil)
    }

    func send(_ message: BNHostMessage) {
        guard open, let frame = try? FrameCodec.encode(message) else { return }
        push(frame)
    }

    func received(_ frame: Data) throws {
        guard open else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            if subscribe.stream.hasPrefix("dictate:") { dictations.append(subscribe) }
            // The chats' streams of the sample say nothing.
            guard subscribe.stream == "host" else { return }
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
        case .unsubscribe(let unsubscribe):
            unsubscribes.append(unsubscribe.handle)
            return
        case .talkAudio(let piece):
            audio.append(piece)
            return
        case .command(let command):
            commands.append(command)
            reply.commandResult.commandID = command.commandID
            reply.commandResult.done = BNDone()
        case .pairRequest, .keyProof, .pairCancel, .speedEcho, nil:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(frame) }
    }
}

private struct DictateDialer: TransportDialer {
    let host: DictateHost
    func dial() async throws -> any Transport { DictateTransport(host: host) }
}

private struct DictateTransport: Transport {
    let host: DictateHost
    func send(_ frame: Data) async throws { try await host.received(frame) }
    func receive() async throws -> Data? { await host.next() }
    func close() async { await host.cut() }
}

/// The mic of a test: it gives what the test says, when it says it.
@MainActor
private final class FakeMic: DictationMic {
    var chunk: (@Sendable (Data) -> Void)?
    var stops = 0

    func start(chunk: @escaping @Sendable (Data) -> Void, ended: @escaping @MainActor (String?) -> Void) throws {
        self.chunk = chunk
    }

    func stop() { stops += 1 }
}

private func until(_ what: String, _ done: @MainActor () async -> Bool) async throws {
    try await waitUntil(what, seconds: 30, done)
}

/// The fixture window (`FixtureDock`) joined to a `DictateHost`, with a
/// dictation of its own on a fake mic.
@MainActor
private final class ChatBench {
    let window: FixtureDock
    let host = DictateHost()
    let mic = FakeMic()
    let connection: Connection
    private var reader: Task<Void, Never>?
    private let nsWindow: NSWindow

    var root: NSView { window.root }
    var chat: ChatController { window.chat }

    init(allowed: Bool = true) async throws {
        window = try FixtureDock.chat()
        nsWindow = try #require(window.dock.window)
        connection = Connection(
            dialer: DictateDialer(host: host), credentials: Credentials(deviceID: "device", token: "token", build: "test"),
            timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0]))
        var ready = false
        let connection = connection
        reader = Task { @MainActor in
            for await event in connection.events {
                if case .state(.ready) = event { ready = true }
            }
        }
        let mic = mic
        window.chat.mic.dictation = Dictation(permission: { allowed }, denied: ChatMic.denied, makeMic: { mic })
        await connection.start()
        try await until("the connection is ready") { ready }
        window.connect(connection)
        root.layoutSubtreeIfNeeded()
    }

    func stop() async {
        await connection.stop()
        reader?.cancel()
    }

    func select(_ chatID: String) {
        chat.send(ChatTabsAction.select(chatID))
        root.layoutSubtreeIfNeeded()
    }

    var composer: ComposerView? { find(root, ComposerID.box)?.superview as? ComposerView }
    var composerText: String { (find(root, ComposerID.text) as? NSTextView)?.string ?? "" }

    func write(_ text: String) throws {
        let view = try #require(find(root, ComposerID.text) as? NSTextView)
        view.string = text
        view.didChangeText()
        root.layoutSubtreeIfNeeded()
    }

    func key(_ code: UInt16, _ characters: String) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: nsWindow.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }

    /// The handle of the `n`-th dictation that the host got.
    func handle(_ number: Int) async throws -> UInt32 {
        try await until("dictation \(number) is subscribed") { await self.host.dictations.count >= number }
        return try #require(await host.dictations.dropFirst(number - 1).first?.handle)
    }

    func listen(_ handle: UInt32) async {
        var reset = BNHostMessage()
        reset.resumeReset.handle = handle
        reset.resumeReset.talk.part = 1
        await host.send(reset)
    }

    func say(_ handle: UInt32, _ seq: UInt32, _ who: String, _ words: String) async {
        var line = BNTalkLine()
        line.seq = seq
        line.who = who
        line.text = words
        line.part = 1
        var message = BNHostMessage()
        message.talkEvent.handle = handle
        message.talkEvent.event = .line(line)
        await host.send(message)
    }

    func end(_ handle: UInt32, _ reason: BNTalkEndReason, _ why: String = "") async {
        var ended = BNTalkEnded()
        ended.reason = reason
        ended.message = why
        var message = BNHostMessage()
        message.talkEvent.handle = handle
        message.talkEvent.event = .ended(ended)
        await host.send(message)
    }

    /// A piece of 100 ms of the mic at about -12 dB.
    static let loudPiece: Data = {
        var data = Data()
        for index in 0..<1600 {
            let sample = Int16(Double(8000) * sin(Double(index) * 0.2))
            withUnsafeBytes(of: sample.littleEndian) { data.append(contentsOf: $0) }
        }
        return data
    }()
}

@MainActor
private func withChatBench(allowed: Bool = true, _ test: @MainActor (ChatBench) async throws -> Void) async throws {
    let bench = try await ChatBench(allowed: allowed)
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

@MainActor @Test func a2802_theMicOfAChatDictatesIntoItsDraftOnItsHost() async throws {
    try await withChatBench { bench in
        let first = try #require(bench.chat.shown)
        try bench.write("Then")
        try shoot(bench.root, size: Theme.Metric.referenceSize, as: "a2802-window-idle.png")

        // The tap: a `dictate:` stream on the host of the chat, and the bar.
        #expect(press(bench.root, ComposerID.dictate))
        let handle = try await bench.handle(1)
        try await until("the bar") { bench.root.layoutSubtreeIfNeeded(); return isShown(bench.root, ComposerID.dictateDone) }
        #expect(!isShown(bench.root, ComposerID.dictate) && !isShown(bench.root, ComposerID.model))
        #expect(bench.chat.mic.dictation.key == first.chatID)

        // The mic goes to the host, and its level to the bar.
        try await until("the mic") { bench.mic.chunk != nil }
        bench.mic.chunk?(ChatBench.loudPiece)
        try await until("a piece") { await bench.host.audio.count == 1 }
        try await until("the level") { (find(bench.root, ComposerID.dictateLevel) as? DictationMeter).map { $0.level > 0.5 } ?? false }

        // The words go at the end of the text: partial words as a tail, then the words that stay.
        await bench.listen(handle)
        await bench.say(handle, 1, "partial", "make the tie")
        try await until("the partial words") { bench.composerText == "Then make the tie" }
        await bench.say(handle, 1, "owner", "make the tie-break use goal difference.")
        try await until("the words that stay") { bench.composerText == "Then make the tie-break use goal difference." }
        #expect(bench.chat.draft(of: first.chatID) == "Then make the tie-break use goal difference.")

        // The picture of the window while it listens.
        let meter = try #require(find(bench.root, ComposerID.dictateLevel) as? DictationMeter)
        meter.record(speech(260))
        let composer = try #require(bench.composer)
        composer.now = { Date().addingTimeInterval(12) }
        composer.refreshDictationTime()
        bench.root.layoutSubtreeIfNeeded()
        try shoot(bench.root, size: Theme.Metric.referenceSize, as: "a2802-window-listening.png")

        // Another chat in front: done, and the last words still go to the first chat.
        let second = Fixture.chatIDs[1]
        bench.select(second)
        #expect(bench.chat.shown?.chatID == second)
        try await until("done") { await bench.host.audio.last?.pcm.isEmpty == true }
        #expect(bench.mic.stops >= 1)
        #expect(!isShown(bench.root, ComposerID.dictateDone), "the chat in front has its normal row")
        await bench.say(handle, 2, "owner", "Thanks.")
        await bench.end(handle, .stopped)
        try await until("the end") { !bench.chat.mic.dictation.isRunning }
        #expect(bench.chat.draft(of: first.chatID) == "Then make the tie-break use goal difference. Thanks.")
        #expect(!bench.chat.draft(of: second).contains("Thanks"))

        // Back in the first chat: its words are in its composer, with the normal row.
        bench.select(first.chatID)
        try await until("the first chat") { bench.composerText.hasSuffix("Thanks.") }
        #expect(isShown(bench.root, ComposerID.dictate) && !isShown(bench.root, ComposerID.dictateError))
    }
}

@MainActor @Test func a2802_escapeGivesTheTextBackAndSendWhileItListensIsDone() async throws {
    try await withChatBench { bench in
        try bench.write("Hello")
        bench.chat.send(ComposerAction.dictate)
        let handle = try await bench.handle(1)
        await bench.listen(handle)
        await bench.say(handle, 1, "owner", "Oops.")
        try await until("the words") { bench.composerText == "Hello Oops." }
        // Escape of the window, the keyboard in the composer: ✕, and no approval is answered.
        #expect(bench.chat.handleKey(try bench.key(53, "\u{1b}")))
        #expect(bench.composerText == "Hello" && !bench.chat.mic.dictation.isRunning)
        try await until("the unsubscribe") { await bench.host.unsubscribes.contains(handle) }

        // Send while the mic listens is ✓: done goes to the host, no prompt.
        bench.chat.send(ComposerAction.dictate)
        let again = try await bench.handle(2)
        await bench.listen(again)
        try await until("the mic") { bench.mic.chunk != nil && bench.chat.mic.dictation.phase == .listening }
        bench.chat.send(ComposerAction.send("Hello"))
        try await until("done") { await bench.host.audio.last?.pcm.isEmpty == true }
        try await until("transcribing") { bench.root.layoutSubtreeIfNeeded(); return isShown(bench.root, ComposerID.dictateStatus) }
        #expect(isShown(bench.root, ComposerID.dictateDone) && (find(bench.root, ComposerID.dictateDone) as? NSControl)?.isEnabled == false)
        let composer = try #require(bench.composer)
        composer.now = { Date().addingTimeInterval(12) }
        try shoot(bench.root, size: Theme.Metric.referenceSize, as: "a2802-window-transcribing.png")
        let prompts = await bench.host.commands.filter { if case .sendPrompt? = $0.body { true } else { false } }
        #expect(prompts.isEmpty)
        await bench.say(again, 1, "owner", "Ship it.")
        await bench.end(again, .stopped)
        try await until("the words after done") { bench.composerText == "Hello Ship it." }
        try await until("the normal row") { bench.root.layoutSubtreeIfNeeded(); return isShown(bench.root, ComposerID.send) }
    }
}

@MainActor @Test func a2802_whyADictationEndedIsUnderTheTextUntilTheNextEdit() async throws {
    try await withChatBench { bench in
        try bench.write("Make the")
        bench.chat.send(ComposerAction.dictate)
        let handle = try await bench.handle(1)
        await bench.say(handle, 1, "owner", "standings")
        await bench.end(handle, .failed, "Azure Speech refused the key.")
        try await until("the line") { bench.root.layoutSubtreeIfNeeded(); return isShown(bench.root, ComposerID.dictateError) }
        #expect(text(bench.root, ComposerID.dictateError) == "Azure Speech refused the key.")
        #expect(bench.composerText == "Make the standings", "the words stay")
        try shoot(bench.root, size: Theme.Metric.referenceSize, as: "a2802-window-error.png")
        // The next edit takes it away.
        try bench.write("Make the standings ")
        #expect(!isShown(bench.root, ComposerID.dictateError))
    }
    // A Mac whose owner refused the microphone says where to allow it.
    try await withChatBench(allowed: false) { bench in
        bench.chat.send(ComposerAction.dictate)
        try await until("the line") { bench.root.layoutSubtreeIfNeeded(); return isShown(bench.root, ComposerID.dictateError) }
        #expect(text(bench.root, ComposerID.dictateError) == "Bastion needs the microphone: System Settings, Privacy & Security, Microphone.")
        #expect(await bench.host.dictations.isEmpty)
        // A new tap takes it away while it tries again.
        bench.chat.send(ComposerAction.dictate)
        bench.root.layoutSubtreeIfNeeded()
        #expect(!isShown(bench.root, ComposerID.dictateError))
        try await until("the line again") { bench.root.layoutSubtreeIfNeeded(); return isShown(bench.root, ComposerID.dictateError) }
    }
}

// MARK: - Settings → Voice

/// A server Mac that answers each command of the Voice page with its agent.
@MainActor
private final class VoiceHostInMemory {
    var sent: [(String, BNCommand.OneOf_Body)] = []
    var agent = BNVoiceAgent()
}

@MainActor @Test func a2802_theVoicePageHasTheDictationRowAfterTheEars() throws {
    let ids = VoicePageRows.rows.map(\.id)
    #expect(ids.firstIndex(of: VoicePageRows.dictation) == (ids.firstIndex(of: VoicePageRows.ears) ?? -2) + 1)
    let row = try #require(VoicePageRows.rows.first { $0.id == VoicePageRows.dictation })
    #expect(row.label == "Dictation")
    for word in ["dictation", "dictate", "mic", "microphone", "speech to text", "transcription", "whisper", "scribe"] {
        #expect(row.keywords.contains(word), "\(word)")
    }

    // The host's choices, in its order, under their provider; the note of the choice.
    let host = VoiceHostInMemory()
    let feed = VoiceFeed(send: { hostID, command, done in
        host.sent.append((hostID, command))
        done(.success(.voiceAgent(host.agent)))
    })
    let agent = try #require(VoicePictures.state(.ready).agent)
    let tokens = StyleModel(defaults: try #require(UserDefaults(suiteName: "a2802-voice"))).tokens
    defer { UserDefaults.standard.removePersistentDomain(forName: "a2802-voice") }
    let dictation = VoiceDictationRow(feed: feed, hostID: "charlot", agent: agent, tokens: tokens)
    #expect(dictation.items.map(\.id) == agent.dictationChoices.map(\.id) && dictation.items.count == 7)
    #expect(dictation.items.first?.group == "Microsoft Azure" && dictation.items.dropFirst().allSatisfy { $0.group == "OpenRouter" })
    #expect(dictation.description == "Microsoft Azure: words as you speak, English and French, about $1 an hour.")

    // A pick sends the dictation alone; the host's answer is the page's.
    var answered = agent
    answered.dictation = "openrouter:microsoft/mai-transcribe-2"
    host.agent = answered
    dictation.pick("openrouter:microsoft/mai-transcribe-2")
    #expect(host.sent.count == 1 && host.sent.first?.0 == "charlot")
    guard case .setVoiceAgent(let ask)? = host.sent.first?.1 else {
        Issue.record("not set_voice_agent: \(String(describing: host.sent.first?.1))")
        return
    }
    #expect(ask.hasDictation && ask.dictation == "openrouter:microsoft/mai-transcribe-2")
    #expect(!ask.hasEars && !ask.hasBrain && !ask.hasPrompt)
    #expect(feed.state("charlot").agent?.dictation == "openrouter:microsoft/mai-transcribe-2")
    let picked = VoiceDictationRow(feed: feed, hostID: "charlot", agent: answered, tokens: tokens)
    #expect(picked.description == "OpenRouter: words when you stop, in about 0.7 s, $0.10 an hour.")

    // No provider for it yet: the row says what to add.
    let empty = VoiceDictationRow(feed: feed, hostID: "charlot", agent: try #require(VoicePictures.state(.empty).agent), tokens: tokens)
    #expect(empty.items.isEmpty && empty.description == "The mic of every chat. Add Microsoft Azure or OpenRouter in the Vault.")
}

@MainActor @Test func a2802_theVoicePageShowsTheDictationRow() throws {
    let suite = "a2802-voice-picture"
    let style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    for sample in ["ready", "empty"] {
        let png = try #require(try SettingsWindowController.voicePicture(style: style, sample: sample))
        try png.write(to: shotsDir.appendingPathComponent("a2802-settings-voice-\(sample).png"))
        #expect(inkShare(of: png, background: Theme.Color.bg) > 0.005)
    }
}
