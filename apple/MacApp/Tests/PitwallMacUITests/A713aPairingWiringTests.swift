import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Card A713a: "Add a phone" wired into the app (CONTRACTS-7.md 4.5, 5.1,
// 2.4). `PairingController` runs against a host in memory that the test
// scripts, as the wiring tests of part 6 do (`A35Support.swift`), with the
// version of the connection, the offer in the snapshot and the events of the
// `host` stream that pairing needs. The window is never shown.

private let a713aCode = "K7QDM2XR9FTP"
private let a713aLink = "pitwall://pair?v=1&host=100.64.0.1&port=7433&name=home-mac&code=\(a713aCode)"
private let a713aMacID = "device-mac"
private let a713aStart = Date(timeIntervalSince1970: 1_800_000_000)

private func a713aMs(_ date: Date) -> UInt64 { UInt64(date.timeIntervalSince1970 * 1000) }

/// An offer as the `host` stream gives it.
private func a713aOffer(
    _ id: String = "offer-1", createdBy: String = a713aMacID, asker: String? = nil, name: String = "Marc's iPhone", connected: Bool = true
) -> PWPairOfferInfo {
    var offer = PWPairOfferInfo()
    offer.offerID = id
    offer.expiresMs = a713aMs(a713aStart.addingTimeInterval(Limits.pairOfferTTL))
    offer.createdBy = createdBy
    if let asker {
        offer.asker.deviceID = asker
        offer.asker.name = name
        offer.asker.kind = .phone
        offer.asker.machine = "marcs-iphone"
        offer.asker.connected = connected
    }
    return offer
}

private func a713aEnded(_ outcome: PWPairOutcome, _ id: String = "offer-1") -> PWPairOfferEnded {
    var end = PWPairOfferEnded()
    end.offerID = id
    end.outcome = outcome
    return end
}

private func a713aError(_ code: PWErrorCode, _ message: String) -> PWCommandResult.OneOf_Result {
    var error = PWError()
    error.code = code
    error.message = message
    return .error(error)
}

/// A host in memory. It speaks the version that the test gives, holds an
/// offer in its snapshot when told, answers `begin_pairing` with a new offer
/// ("offer-1", "offer-2", ...) and every other command with `done`, unless
/// the test gives another answer. It keeps every command.
private actor A713aHost {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private var hostHandle: UInt32 = 0
    private var hostSeq: UInt64 = 0
    private let version: UInt32
    /// Its clock minus the clock of the Mac, in its welcome.
    private let ahead: TimeInterval
    private var snapshotOffer: PWPairOfferInfo?
    private var begins = 0
    private(set) var commands: [PWCommand] = []
    private var answer: @Sendable (PWCommand) -> PWCommandResult.OneOf_Result? = { _ in nil }
    private var held: [(link: Int, command: PWCommand)] = []
    private var holds: @Sendable (PWCommand) -> Bool = { _ in false }

    init(version: UInt32, snapshotOffer: PWPairOfferInfo?, ahead: TimeInterval = 0) {
        self.version = version
        self.snapshotOffer = snapshotOffer
        self.ahead = ahead
    }

    func set(answer: @escaping @Sendable (PWCommand) -> PWCommandResult.OneOf_Result?) { self.answer = answer }

    func set(snapshotOffer: PWPairOfferInfo?) { self.snapshotOffer = snapshotOffer }

    func hold(_ which: @escaping @Sendable (PWCommand) -> Bool) { holds = which }

    func release() {
        holds = { _ in false }
        for item in held { reply(to: item.command, on: item.link) }
        held = []
    }

    /// Answers the command held last, and keeps holding the others.
    func releaseLast() {
        guard let item = held.popLast() else { return }
        reply(to: item.command, on: item.link)
    }

    func accept() -> Int {
        newest += 1
        links[newest] = Link()
        return newest
    }

    func next(_ link: Int) async -> Data? {
        if links[link]?.queue.isEmpty == false { return links[link]?.queue.removeFirst() ?? nil }
        guard links[link]?.open == true else { return nil }
        return await withCheckedContinuation { links[link]?.waiter = $0 }
    }

    private func push(_ link: Int, _ frame: Data?) {
        if let waiter = links[link]?.waiter {
            links[link]?.waiter = nil
            waiter.resume(returning: frame)
        } else {
            links[link]?.queue.append(frame)
        }
    }

    /// Ends the newest connection: the client dials again.
    func cutNewest() {
        guard links[newest]?.open == true else { return }
        links[newest]?.open = false
        push(newest, nil)
    }

    func cut(_ link: Int) {
        guard links[link]?.open == true else { return }
        links[link]?.open = false
        push(link, nil)
    }

    /// An event of the `host` stream, with the next number.
    func sendHost(_ event: PWHostEvent.OneOf_Event) {
        hostSeq += 1
        var message = PWHostMessage()
        message.hostEvent.handle = hostHandle
        message.hostEvent.seq = hostSeq
        message.hostEvent.event = event
        if let frame = try? FrameCodec.encode(message) { push(newest, frame) }
    }

    private func reply(to command: PWCommand, on link: Int) {
        var reply = PWHostMessage()
        reply.commandResult.commandID = command.commandID
        if let scripted = answer(command) {
            reply.commandResult.result = scripted
        } else if case .beginPairing? = command.body {
            begins += 1
            var offer = PWPairingOffer()
            offer.offerID = "offer-\(begins)"
            offer.code = a713aCode
            offer.link = a713aLink
            offer.expiresMs = a713aMs(a713aStart.addingTimeInterval(Limits.pairOfferTTL))
            reply.commandResult.result = .pairingOffer(offer)
        } else {
            reply.commandResult.result = .done(PWDone())
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = PWHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = version
            reply.welcome.hostID = "host-id"
            reply.welcome.hostTimeMs = a713aMs(a713aStart.addingTimeInterval(ahead))
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            hostHandle = subscribe.handle
            hostSeq = 0
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
            if let snapshotOffer { reply.resumeReset.host.snapshot.pairOffer = snapshotOffer }
        case .command(let command):
            commands.append(command)
            if holds(command) {
                held.append((link, command))
                return
            }
            self.reply(to: command, on: link)
            return
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A713aDialer: TransportDialer {
    let host: A713aHost

    func dial() async throws -> any Transport {
        A713aTransport(host: host, link: await host.accept())
    }
}

private struct A713aTransport: Transport {
    let host: A713aHost
    let link: Int

    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

/// One scripted host of the window, its connection and the state that the
/// bench folds from it.
@MainActor
private final class A713aSide {
    let host: A713aHost
    let connection: Connection
    let record: HostRecord
    var state = HostState()
    var ready = false
    var snapshots = 0
    /// The host left the window: the wiring no longer gives it.
    var gone = false
    var reader: Task<Void, Never>?

    init(_ number: Int, name: String, version: UInt32, local: Bool, snapshotOffer: PWPairOfferInfo?, ahead: TimeInterval) {
        host = A713aHost(version: version, snapshotOffer: snapshotOffer, ahead: ahead)
        let endpoint: HostRecord.Endpoint =
            local
            ? .local(socketPath: "/tmp/a713a.sock")
            : .webSocket(url: URL(string: "ws://100.64.0.\(number):7433/pitwall") ?? URL(fileURLWithPath: "/"))
        record = HostRecord(id: "host-\(number)", name: name, shortName: name, colorHex: "#5b8def", endpoint: endpoint, deviceID: a713aMacID)
        connection = Connection(
            dialer: A713aDialer(host: host), credentials: Credentials(deviceID: a713aMacID, token: "token", build: "test"),
            timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0]))
    }

    func ends() async -> [String] {
        await host.commands.compactMap { if case .endPairing(let end)? = $0.body { end.offerID } else { nil } }
    }
}

/// The controller over a shell in a window that is never shown, joined to
/// scripted hosts as `AppModel` joins them: each event folds into the
/// `HostState` first, then goes to the controller.
@MainActor
private final class A713aBench {
    let sides: [A713aSide]
    let shell: FocusShellView
    let window: NSWindow
    var now = a713aStart
    var up: TimeInterval = 1000
    /// Another sheet of the window is open.
    var otherSheet = false
    /// What the controller wrote to the log of the app.
    var notices: [String] = []
    var controller: PairingController!

    init(
        version: UInt32 = 2, local: Bool = false, snapshotOffer: PWPairOfferInfo? = nil, ahead: TimeInterval = 0, secondHost: Bool = false,
        secondOffer: PWPairOfferInfo? = nil
    ) async throws {
        var sides = [A713aSide(1, name: "home-mac", version: version, local: local, snapshotOffer: snapshotOffer, ahead: ahead)]
        if secondHost { sides.append(A713aSide(2, name: "work-mac", version: 2, local: false, snapshotOffer: secondOffer, ahead: 0)) }
        self.sides = sides
        shell = FocusShellView(
            model: ShellModel(
                title: "Pitwall", subtitle: "", hosts: [], headerHostID: nil, rail: [], railButtonLabel: "P", tabs: [], selectedTabID: nil,
                drawer: nil))
        window = PitwallMacUITests.host(shell, size: Theme.Metric.referenceSize)
        controller = PairingController(
            shell: shell, clock: { [weak self] in self?.now ?? a713aStart }, uptime: { [weak self] in self?.up ?? 0 },
            notice: { [weak self] text in self?.notices.append(text) }
        ) {
            [weak self] hostID in
            guard let side = self?.sides.first(where: { $0.record.id == hostID && !$0.gone }) else { return nil }
            return PairingHost(record: side.record, connection: side.connection, state: side.state, isReady: side.ready)
        }
        controller.otherSheetIsOpen = { [weak self] in self?.otherSheet ?? false }
        for side in sides {
            let connection = side.connection
            let id = side.record.id
            side.reader = Task { @MainActor [weak self, weak side] in
                for await event in connection.events {
                    guard let self, let side else { return }
                    switch event {
                    case .state(let state): side.ready = state == .ready
                    case .host(let message):
                        _ = HostStore.reduce(&side.state, message)
                        if case .resumeReset? = message.body { side.snapshots += 1 }
                    default: break
                    }
                    self.controller.receive(event, fromHost: id)
                }
            }
            await connection.start()
        }
        try await a35Until("the snapshot of each host") { sides.allSatisfy { $0.snapshots > 0 } }
    }

    func stop() async {
        for side in sides {
            await side.connection.stop()
            side.reader?.cancel()
        }
    }

    var host: A713aHost { sides[0].host }
    var connection: Connection { sides[0].connection }
    var record: HostRecord { sides[0].record }
    var state: HostState { sides[0].state }
    var ready: Bool {
        get { sides[0].ready }
        set { sides[0].ready = newValue }
    }
    var snapshots: Int { sides[0].snapshots }

    var sheet: PairSheetView? { controller.sheetView }
    var row: PairSheetModel.Row? { controller.sheetView?.model.row }

    func button(_ id: PairSheetModel.ButtonID) -> PairSheetModel.Button? {
        controller.sheetView?.model.buttons.first { $0.id == id }
    }

    /// A click on a button of the sheet, as the owner makes it.
    func click(_ id: String) throws {
        let sheet = try #require(controller.sheetView)
        let button = try #require(find(sheet, id) as? NSButton, "no button \(id)")
        button.performClick(nil)
    }

    func commands<T>(_ pick: @escaping @Sendable (PWCommand.OneOf_Body) -> T?) async -> [T] {
        await host.commands.compactMap { $0.body.flatMap(pick) }
    }

    func begins() async -> Int { await commands { if case .beginPairing = $0 { true } else { nil } }.count }

    func ends() async -> [String] { await sides[0].ends() }

    func answers() async -> [PWAnswerPair] { await commands { if case .answerPair(let answer) = $0 { answer } else { nil } } }

    /// Opens the sheet and waits for the code of `offerID`.
    func openWithCode(_ offerID: String = "offer-1") async throws {
        controller.addPhone(onHost: record.id)
        try await a35Until("the code shows") { self.row == .code }
    }

    /// The item "Add a phone…" of the menu of the host.
    func menuItem() -> NSMenuItem? {
        controller.addItem(to: nil, hostID: record.id).items.first { $0.identifier?.rawValue == HostChipMenuID.addPhone }
    }

    /// A key as the window gives it.
    func key(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }

    /// The sheet shows an asker whose "Allow" is on.
    func armedAsker(_ offerID: String = "offer-1", _ deviceID: String = "phone-1") async throws {
        await host.sendHost(.pairOfferUpserted(a713aOffer(offerID, asker: deviceID)))
        try await a35Until("the asker shows") { self.row == .asker }
        up += Limits.deviceCardArm + 0.1
        controller.tick()
        #expect(button(.allow)?.isOn == true)
    }
}

@MainActor
private func withA713a(
    version: UInt32 = 2, local: Bool = false, snapshotOffer: PWPairOfferInfo? = nil, ahead: TimeInterval = 0, secondHost: Bool = false,
    secondOffer: PWPairOfferInfo? = nil, _ test: @MainActor (A713aBench) async throws -> Void
) async throws {
    let bench = try await A713aBench(
        version: version, local: local, snapshotOffer: snapshotOffer, ahead: ahead, secondHost: secondHost, secondOffer: secondOffer)
    do {
        try await test(bench)
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

/// Lets the commands in flight reach the host.
@MainActor
private func a713aSettle() async throws {
    try await Task.sleep(for: .milliseconds(100))
}

// MARK: - The acceptance tests of the card

@MainActor @Test func a713a_addPhoneBeginsPairing() async throws {
    try await withA713a { bench in
        await bench.host.hold { if case .beginPairing? = $0.body { true } else { false } }
        // The owner picks the item in the menu of the host.
        let menu = bench.controller.addItem(to: nil, hostID: bench.record.id)
        let index = try #require(menu.items.firstIndex { $0.identifier?.rawValue == HostChipMenuID.addPhone })
        #expect(menu.items[index].isEnabled)
        menu.performActionForItem(at: index)
        // The sheet is there at once, waiting, over the window.
        let sheet = try #require(bench.sheet)
        #expect(bench.row == .waiting)
        #expect(sheet.model.title == "Getting a code from home-mac…")
        #expect(bench.controller.overlayView?.superview === bench.shell)
        try await a35Until("begin_pairing is sent") { await bench.begins() == 1 }
        // A second "Add a phone…" brings this sheet to the front, and sends nothing.
        bench.controller.addPhone(onHost: bench.record.id)
        #expect(bench.sheet === sheet)
        #expect(bench.window.firstResponder === bench.controller.overlayView)
        await bench.host.release()
        try await a35Until("the code shows") { bench.row == .code }
        try await a713aSettle()
        #expect(await bench.begins() == 1)
        #expect(bench.window.isVisible == false)
    }
}

@MainActor @Test func a713a_theSheetShowsTheCodeOfTheAnswer() async throws {
    try await withA713a { bench in
        try await bench.openWithCode()
        let model = try #require(bench.sheet?.model)
        #expect(model.title == "Add a phone to home-mac")
        #expect(model.code == "K7QD-M2XR-9FTP")
        #expect(model.qrLink == a713aLink)
        #expect(model.minutesLeft == 10)
        // The stream shows the offer: the sheet stays on the code.
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer()))
        try await a35Until("the offer is in the state") { bench.state.pairOffer?.offerID == "offer-1" }
        #expect(bench.row == .code)
        // The minutes follow the clock that the controller was given.
        bench.now = a713aStart.addingTimeInterval(Limits.pairOfferTTL - 90)
        bench.controller.tick()
        #expect(bench.sheet?.model.minutesLeft == 2)
    }
}

@MainActor @Test func a713a_allowSendsAnswerPairForTheShownAsker() async throws {
    try await withA713a { bench in
        try await bench.openWithCode()
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer(asker: "phone-1")))
        try await a35Until("the asker shows") { bench.row == .asker }
        #expect(bench.button(.allow)?.isOn == false)
        // A click before the arm does nothing.
        try bench.click(PairSheetID.allow)
        bench.up += Limits.deviceCardArm + 0.1
        bench.controller.tick()
        #expect(bench.button(.allow)?.isOn == true)
        try bench.click(PairSheetID.allow)
        try await a35Until("answer_pair is sent") { await bench.answers().count == 1 }
        let answer = try #require(await bench.answers().first)
        #expect(answer.offerID == "offer-1")
        #expect(answer.deviceID == "phone-1")
        #expect(answer.decision == .allow)
    }
}

@MainActor @Test func a713a_denySendsAnswerPair() async throws {
    try await withA713a { bench in
        try await bench.openWithCode()
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer(asker: "phone-1")))
        try await a35Until("the asker shows") { bench.row == .asker }
        // "Deny" is on at once.
        try bench.click(PairSheetID.deny)
        try await a35Until("answer_pair is sent") { await bench.answers().count == 1 }
        let answer = try #require(await bench.answers().first)
        #expect(answer.offerID == "offer-1")
        #expect(answer.deviceID == "phone-1")
        #expect(answer.decision == .deny)
        // The host ends the offer as DENIED: the sheet closes, with no end_pairing.
        await bench.host.sendHost(.pairOfferEnded(a713aEnded(.denied)))
        try await a35Until("the sheet closes") { bench.sheet == nil }
        #expect(bench.controller.overlayView == nil)
        try await a713aSettle()
        #expect(await bench.ends().isEmpty)
    }
}

@MainActor @Test func a713a_anErrorOfAllowShowsAndChangesNothing() async throws {
    try await withA713a { bench in
        let notConnected = "Marc's iPhone is not connected now. Open Pitwall on Marc's iPhone to allow it."
        let noPhone = "No phone asks on this code now."
        await bench.host.set { command in
            guard case .answerPair(let answer)? = command.body else { return nil }
            return answer.decision == .allow ? a713aError(.failedPrecondition, notConnected) : a713aError(.notFound, noPhone)
        }
        try await bench.openWithCode()
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer(asker: "phone-1")))
        try await a35Until("the asker shows") { bench.row == .asker }
        let sheet = bench.sheet
        bench.up += Limits.deviceCardArm + 0.1
        bench.controller.tick()
        try bench.click(PairSheetID.allow)
        try await a35Until("the error shows") { bench.controller.errorLine == notConnected }
        // The sheet, its row and its offer stay; nothing else is sent.
        #expect(bench.sheet === sheet)
        #expect(bench.row == .asker)
        #expect(bench.button(.allow)?.isOn == true)
        let line = try #require(bench.controller.overlayView.flatMap { find($0, PairingControllerID.error) as? NSTextField })
        #expect(line.stringValue == notConnected)
        #expect(line.isHidden == false)
        try bench.click(PairSheetID.deny)
        try await a35Until("the second error shows") { bench.controller.errorLine == noPhone }
        #expect(bench.row == .asker)
        // Each error goes to the log of the app with its cause.
        #expect(bench.notices.contains { $0.contains(notConnected) } && bench.notices.contains { $0.contains(noPhone) })
        #expect(await bench.begins() == 1)
        #expect(await bench.ends().isEmpty)
        #expect(await bench.answers().count == 2)
    }
}

@MainActor @Test func a713a_sheetCloseEndsPairing() async throws {
    try await withA713a { bench in
        try await bench.openWithCode()
        try bench.click(PairSheetID.cancel)
        #expect(bench.sheet == nil)
        #expect(bench.controller.overlayView == nil)
        #expect(bench.shell.subviews.contains { $0.identifier?.rawValue == PairingControllerID.sheet } == false)
        try await a35Until("end_pairing is sent") { await bench.ends() == ["offer-1"] }
        // Escape closes the sheet too, and ends its offer.
        try await bench.openWithCode()
        let overlay = try #require(bench.controller.overlayView)
        let escape = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: bench.window.windowNumber, context: nil,
                characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        overlay.keyDown(with: escape)
        #expect(bench.sheet == nil)
        try await a35Until("end_pairing of the second offer") { await bench.ends() == ["offer-1", "offer-2"] }
        // Another sheet of the window takes its place: it is closed, and its offer ends.
        try await bench.openWithCode()
        bench.shell.setSheet(NSView())
        #expect(bench.sheet == nil)
        try await a35Until("end_pairing of the third offer") { await bench.ends() == ["offer-1", "offer-2", "offer-3"] }
    }
}

@MainActor @Test func a713a_showANewCodeBeginsAgain() async throws {
    try await withA713a { bench in
        try await bench.openWithCode()
        let sheet = bench.sheet
        await bench.host.sendHost(.pairOfferEnded(a713aEnded(.expired)))
        try await a35Until("the code ran out") { bench.row == .ranOut }
        await bench.host.hold { if case .beginPairing? = $0.body { true } else { false } }
        try bench.click(PairSheetID.showNewCode)
        // The same sheet waits for the new code: never the old end.
        #expect(bench.row == .waiting)
        #expect(bench.sheet === sheet)
        try await a35Until("begin_pairing again") { await bench.begins() == 2 }
        await bench.host.release()
        try await a35Until("the new code shows") { bench.row == .code }
        #expect(bench.sheet === sheet)
        // The end of the old offer stays in the state, and changes nothing now.
        #expect(bench.state.lastPairEnd?.offerID == "offer-1")
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer("offer-2", asker: "phone-1")))
        try await a35Until("the asker of the new offer shows") { bench.row == .asker }
        #expect(await bench.ends().isEmpty)
    }
}

@MainActor @Test func a713a_onlyCreatorShowsAsker() async throws {
    // An offer of another Mac in the snapshot opens nothing.
    try await withA713a(snapshotOffer: a713aOffer("offer-9", createdBy: "other-mac", asker: "phone-1")) { bench in
        try await a713aSettle()
        #expect(bench.sheet == nil)
        // Nor does one that the stream gives later.
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer("offer-8", createdBy: "other-mac", asker: "phone-2")))
        try await a35Until("the offer is in the state") { bench.state.pairOffer?.offerID == "offer-8" }
        #expect(bench.sheet == nil)
        // With a sheet of this Mac open, an asker of an offer of another Mac never shows in it.
        try await bench.openWithCode()
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer("offer-7", createdBy: "other-mac", asker: "phone-3")))
        try await a35Until("the other offer is in the state") { bench.state.pairOffer?.offerID == "offer-7" }
        #expect(bench.row == .code)
        #expect(bench.button(.allow) == nil)
    }
}

@MainActor @Test func a713a_reconnectOpensSheetOfOwnOffer() async throws {
    // A start of the app: the snapshot holds a live offer of this Mac.
    try await withA713a(snapshotOffer: a713aOffer("offer-5")) { bench in
        try await a35Until("the sheet opens by itself") { bench.sheet != nil }
        let model = try #require(bench.sheet?.model)
        #expect(model.row == .noLongerWorks)
        #expect(model.code == nil)
        #expect(model.qrLink == nil)
        #expect(model.buttons.map(\.id) == [.showNewCode])
        #expect(await bench.begins() == 0)
        // Its asker shows, and "Allow" answers for that offer.
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer("offer-5", asker: "phone-1")))
        try await a35Until("the asker shows") { bench.row == .asker }
        bench.up += Limits.deviceCardArm + 0.1
        bench.controller.tick()
        try bench.click(PairSheetID.allow)
        try await a35Until("answer_pair is sent") { await bench.answers().first?.offerID == "offer-5" }
    }
    // A reconnect: the new snapshot holds a live offer of this Mac.
    try await withA713a { bench in
        #expect(bench.sheet == nil)
        await bench.host.set(snapshotOffer: a713aOffer("offer-6"))
        await bench.host.cutNewest()
        try await a35Until("the sheet opens at the reconnect") { bench.sheet != nil }
        #expect(bench.row == .noLongerWorks)
        // "Show a new code" begins in the same sheet.
        let sheet = bench.sheet
        try bench.click(PairSheetID.showNewCode)
        try await a35Until("the new code shows") { bench.row == .code }
        #expect(bench.sheet === sheet)
    }
}

@MainActor @Test func a713a_theLocalEngineExplains() async throws {
    try await withA713a(local: true) { bench in
        #expect(bench.menuItem()?.isEnabled == true)
        bench.controller.addPhone(onHost: bench.record.id)
        let model = try #require(bench.sheet?.model)
        #expect(model.row == .localEngine)
        #expect(model.title == "A phone connects to a host that stays on, like your home Mac. Use Add a phone in the menu of that host.")
        #expect(model.buttons.map(\.title) == ["Close"])
        try bench.click(PairSheetID.close)
        #expect(bench.sheet == nil)
        try await a713aSettle()
        #expect(await bench.host.commands.isEmpty)
    }
}

@MainActor @Test func a713a_aHostOfVersion1HasNoPairing() async throws {
    try await withA713a(version: 1, snapshotOffer: a713aOffer("offer-5")) { bench in
        let item = try #require(bench.menuItem())
        #expect(item.isEnabled == false)
        #expect(item.toolTip == "Update Pitwall on home-mac to add a phone.")
        // A pick that comes anyway sends nothing new in 2 (2.4).
        bench.controller.addPhone(onHost: bench.record.id)
        let model = try #require(bench.sheet?.model)
        #expect(model.row == .refused)
        #expect(model.title == "Update Pitwall on home-mac to add a phone.")
        #expect(model.buttons.map(\.title) == ["Close"])
        try bench.click(PairSheetID.close)
        #expect(bench.sheet == nil)
        try await a713aSettle()
        #expect(await bench.host.commands.isEmpty)
    }
    // A host of version 2 that refuses: its message, with "Close".
    try await withA713a { bench in
        let message = "home-mac does not listen on the tailnet, so a phone cannot reach it."
        await bench.host.set { if case .beginPairing? = $0.body { a713aError(.failedPrecondition, message) } else { nil } }
        bench.controller.addPhone(onHost: bench.record.id)
        try await a35Until("the refusal shows") { bench.row == .refused }
        #expect(bench.sheet?.model.title == message)
        try bench.click(PairSheetID.close)
        try await a713aSettle()
        #expect(await bench.ends().isEmpty)
    }
}

@MainActor @Test func a713a_noCodeOutlivesTheSheet() async throws {
    try await withA713a { bench in
        try await bench.openWithCode()
        weak let view = bench.sheet
        weak let overlay = bench.controller.overlayView
        // While it is open, no text of the controller shows the code.
        var dumped = ""
        dump(bench.controller, to: &dumped)
        for text in [dumped, String(describing: bench.controller), String(reflecting: bench.controller)] {
            #expect(!text.contains(a713aCode) && !text.contains("K7QD-M2XR-9FTP") && !text.contains("pitwall://"))
        }
        try bench.click(PairSheetID.cancel)
        try await a35Until("nothing holds the sheet") { view == nil && overlay == nil }
        #expect(bench.controller.sheetView == nil)
        // A code that comes after the sheet closed shows nowhere, and its offer ends.
        await bench.host.hold { if case .beginPairing? = $0.body { true } else { false } }
        bench.controller.addPhone(onHost: bench.record.id)
        try await a35Until("begin_pairing is sent") { await bench.begins() == 2 }
        try bench.click(PairSheetID.cancel)
        #expect(bench.sheet == nil)
        await bench.host.release()
        try await a35Until("the late offer ends") { await bench.ends() == ["offer-1", "offer-2"] }
        #expect(bench.sheet == nil)
        #expect(bench.controller.overlayView == nil)
    }
}

/// The whole flow against the scripted host: begin, an asker comes, the
/// late arm, "Allow", `ALLOWED`, "Done".
@MainActor @Test func a713a_theWholeFlowAgainstTheScriptedHost() async throws {
    try await withA713a { bench in
        try #require(bench.menuItem()?.isEnabled == true)
        bench.controller.addPhone(onHost: bench.record.id)
        #expect(bench.row == .waiting)
        try await a35Until("the code shows") { bench.row == .code }
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer()))
        // The phone proves the code, and its connection waits.
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer(asker: "phone-1")))
        try await a35Until("the asker shows") { bench.row == .asker }
        #expect(bench.sheet?.model.title == "Marc's iPhone (iPhone) asks to connect to home-mac, from the Tailscale device marcs-iphone.")
        #expect(bench.button(.deny)?.isOn == true)
        #expect(bench.button(.allow)?.isOn == false)
        bench.up += Limits.deviceCardArm / 2
        bench.controller.tick()
        #expect(bench.button(.allow)?.isOn == false)
        bench.up += Limits.deviceCardArm
        bench.controller.tick()
        #expect(bench.button(.allow)?.isOn == true)
        try bench.click(PairSheetID.allow)
        try await a35Until("answer_pair ALLOW") { await bench.answers().map(\.decision) == [.allow] }
        await bench.host.sendHost(.pairOfferEnded(a713aEnded(.allowed)))
        try await a35Until("the sheet says it worked") { bench.row == .allowed }
        #expect(bench.sheet?.model.title == "Marc's iPhone can now use home-mac.")
        try bench.click(PairSheetID.done)
        #expect(bench.sheet == nil)
        try await a713aSettle()
        #expect(await bench.begins() == 1)
        #expect(await bench.ends().isEmpty)
        #expect(bench.window.isVisible == false)
    }
}

// MARK: - More

/// A host that is not connected has the item off, with the text of 4.5.
@MainActor @Test func a713a_theItemIsOffWhileNotConnected() async throws {
    try await withA713a { bench in
        bench.ready = false
        let item = try #require(bench.menuItem())
        #expect(item.isEnabled == false)
        #expect(item.toolTip == "Connect to home-mac to add a phone.")
        bench.controller.addPhone(onHost: bench.record.id)
        #expect(bench.sheet == nil)
    }
}

/// An asker that is not connected: "Allow" is off, and the wait starts
/// again when it connects.
@MainActor @Test func a713a_theArmStartsAgainWhenTheAskerConnects() async throws {
    try await withA713a { bench in
        try await bench.openWithCode()
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer(asker: "phone-1", connected: false)))
        try await a35Until("the asker shows") { bench.row == .asker }
        bench.up += Limits.deviceCardArm * 2
        bench.controller.tick()
        #expect(bench.button(.allow)?.isOn == false)
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer(asker: "phone-1", connected: true)))
        try await a35Until("the asker is connected") { bench.state.pairOffer?.asker.connected == true }
        #expect(bench.button(.allow)?.isOn == false)
        bench.up += Limits.deviceCardArm + 0.1
        bench.controller.tick()
        #expect(bench.button(.allow)?.isOn == true)
    }
}

/// A phone that cancels: "<name> canceled." with "Show a new code"; the
/// error line of an earlier answer goes when the row changes.
@MainActor @Test func a713a_aCanceledAskerShowsItsName() async throws {
    try await withA713a { bench in
        await bench.host.set { if case .answerPair? = $0.body { a713aError(.notFound, "No phone asks on this code now.") } else { nil } }
        try await bench.openWithCode()
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer(asker: "phone-1")))
        try await a35Until("the asker shows") { bench.row == .asker }
        try bench.click(PairSheetID.deny)
        try await a35Until("the error shows") { bench.controller.errorLine != nil }
        await bench.host.sendHost(.pairOfferEnded(a713aEnded(.canceled)))
        try await a35Until("the phone canceled") { bench.row == .canceled }
        #expect(bench.sheet?.model.title == "Marc's iPhone canceled.")
        #expect(bench.controller.errorLine == nil)
    }
}

// MARK: - The second round: the notes of the check

/// The sheet follows only the host of its own offer: an event of another
/// host, or of this host for another offer, changes nothing and ends nothing.
@MainActor @Test func a713a_anEventOfAnotherHostOrOfferChangesNothing() async throws {
    try await withA713a(secondHost: true) { bench in
        try await bench.openWithCode()
        let sheet = bench.sheet
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer()))
        try await a35Until("the offer is in the state") { bench.state.pairOffer?.offerID == "offer-1" }
        // The other host: an offer with the same ID and an asker, its end, and a new snapshot.
        let other = bench.sides[1]
        await other.host.sendHost(.pairOfferUpserted(a713aOffer("offer-1", asker: "phone-9")))
        await other.host.sendHost(.pairOfferEnded(a713aEnded(.denied)))
        try await a35Until("the end is in the state of the other host") { other.state.lastPairEnd?.offerID == "offer-1" }
        await other.host.cutNewest()
        try await a35Until("the other host sent a new snapshot") { other.snapshots == 2 }
        #expect(bench.sheet === sheet)
        #expect(bench.row == .code)
        // This host: an offer of another device with the ID of the sheet's offer never shows its asker.
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer("offer-1", createdBy: "other-mac", asker: "phone-3")))
        try await a35Until("the offer of the other device is in the state") { bench.state.pairOffer?.createdBy == "other-mac" }
        #expect(bench.row == .code)
        // An offer of another ID, with an asker, and the end of another offer.
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer("offer-7", asker: "phone-4")))
        await bench.host.sendHost(.pairOfferEnded(a713aEnded(.canceled, "offer-7")))
        try await a35Until("the other end is in the state") { bench.state.lastPairEnd?.offerID == "offer-7" }
        #expect(bench.sheet === sheet)
        #expect(bench.row == .code)
        #expect(bench.button(.allow) == nil)
        try await a713aSettle()
        #expect(await bench.ends().isEmpty)
        #expect(await other.ends().isEmpty)
        #expect(await bench.answers().isEmpty)
    }
}

/// No key acts under the sheet: no key equivalent of the main menu but
/// those of the app as a whole, no Return. In the row of an asker no key
/// does anything; in the other rows Escape and cmd-period close.
@MainActor @Test func a713a_noKeyReachesTheWindowUnderTheSheet() async throws {
    try await withA713a { bench in
        bench.controller.addPhone(onHost: bench.record.id)
        let overlay = try #require(bench.controller.overlayView)
        // The keyboard goes to the sheet at once.
        #expect(bench.window.firstResponder === overlay)
        try await a35Until("the code shows") { bench.row == .code }
        let nextUnread = try bench.key(38, "j", .command)
        let usage = try bench.key(32, "U", [.command, .shift])
        let returnKey = try bench.key(36, "\r")
        for event in [nextUnread, usage, returnKey] {
            #expect(overlay.performKeyEquivalent(with: event))
            #expect(bench.window.performKeyEquivalent(with: event))
        }
        #expect(bench.row == .code)
        // The items of the app as a whole go on to the menu.
        let menu = NSMenu()
        let app = NSMenuItem()
        app.submenu = NSMenu()
        app.submenu?.addItem(NSMenuItem(title: "Quit Pitwall", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        app.submenu?.addItem(NSMenuItem(title: "Hide Pitwall", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        app.submenu?.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        app.submenu?.addItem(NSMenuItem(title: "Next Unread", action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "j"))
        menu.addItem(app)
        #expect(PairOverlayKeys.isForTheApp(try bench.key(12, "q", .command), in: menu))
        #expect(PairOverlayKeys.isForTheApp(try bench.key(4, "h", .command), in: menu))
        #expect(PairOverlayKeys.isForTheApp(try bench.key(46, "m", .command), in: menu))
        #expect(!PairOverlayKeys.isForTheApp(nextUnread, in: menu))
        #expect(!PairOverlayKeys.isForTheApp(try bench.key(12, "q", [.command, .option]), in: menu))

        // The row of an asker: Escape, cmd-period and Return do nothing.
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer(asker: "phone-1")))
        try await a35Until("the asker shows") { bench.row == .asker }
        bench.up += Limits.deviceCardArm + 0.1
        bench.controller.tick()
        let escape = try bench.key(53, "\u{1b}")
        let period = try bench.key(47, ".", .command)
        overlay.keyDown(with: escape)
        overlay.cancelOperation(nil)
        for event in [escape, period, returnKey, try bench.key(49, " ")] {
            #expect(overlay.performKeyEquivalent(with: event))
            overlay.keyDown(with: event)
        }
        #expect(bench.row == .asker)
        // Another row: cmd-period closes, as "Show a new code" or Escape would end it.
        await bench.host.sendHost(.pairOfferEnded(a713aEnded(.expired)))
        try await a35Until("the code ran out") { bench.row == .ranOut }
        #expect(overlay.performKeyEquivalent(with: period))
        #expect(bench.sheet == nil)
        try await a713aSettle()
        #expect(await bench.answers().isEmpty)
        #expect(await bench.ends().isEmpty)
    }
}

/// The sheet that opens by itself waits until no other sheet is open, and
/// never replaces the open pairing sheet.
@MainActor @Test func a713a_theOwnSheetWaitsForTheOtherSheet() async throws {
    try await withA713a { bench in
        bench.otherSheet = true
        await bench.host.set(snapshotOffer: a713aOffer("offer-6"))
        await bench.host.cutNewest()
        try await a35Until("the new snapshot") { bench.snapshots == 2 }
        try await a713aSettle()
        #expect(bench.sheet == nil)
        #expect(bench.shell.subviews.contains { $0.identifier?.rawValue == PairingControllerID.sheet } == false)
        // The other sheet closes, and the window renders.
        bench.otherSheet = false
        bench.controller.render()
        let sheet = try #require(bench.sheet)
        #expect(bench.row == .noLongerWorks)
        // Another snapshot with the offer: the same sheet stays.
        await bench.host.cutNewest()
        try await a35Until("one more snapshot") { bench.snapshots == 3 }
        #expect(bench.sheet === sheet)
        #expect(await bench.ends().isEmpty)
    }
}

/// Two hosts with a live offer of this Mac: the second shows when the first
/// sheet closes.
@MainActor @Test func a713a_twoOwnOffersShowOneAfterTheOther() async throws {
    try await withA713a(snapshotOffer: a713aOffer("offer-5"), secondHost: true, secondOffer: a713aOffer("offer-6")) { bench in
        try await a35Until("the first sheet opens") { bench.sheet != nil }
        let first = try #require(bench.controller.sheetHostID)
        let firstSide = try #require(bench.sides.first { $0.record.id == first })
        let overlay = try #require(bench.controller.overlayView)
        overlay.keyDown(with: try bench.key(53, "\u{1b}"))
        try await a35Until("the second sheet opens") { bench.controller.sheetHostID != nil && bench.controller.sheetHostID != first }
        #expect(bench.row == .noLongerWorks)
        try await a35Until("the first offer ends") { await firstSide.ends() == [first == "host-1" ? "offer-5" : "offer-6"] }
    }
}

/// An error of an answer for an older offer or asker never shows; the line
/// goes when the asker changes.
@MainActor @Test func a713a_aStaleErrorNeverShows() async throws {
    try await withA713a { bench in
        let noPhone = "No phone asks on this code now."
        let notConnected = "Marc's iPhone is not connected now. Open Pitwall on Marc's iPhone to allow it."
        await bench.host.set { command in
            guard case .answerPair(let answer)? = command.body else { return nil }
            return answer.decision == .allow ? a713aError(.failedPrecondition, notConnected) : a713aError(.notFound, noPhone)
        }
        await bench.host.hold { if case .answerPair? = $0.body { true } else { false } }
        try await bench.openWithCode()
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer(asker: "phone-1")))
        try await a35Until("the asker shows") { bench.row == .asker }
        try bench.click(PairSheetID.deny)
        try await a35Until("answer_pair is sent") { await bench.answers().count == 1 }
        await bench.host.sendHost(.pairOfferEnded(a713aEnded(.expired)))
        try await a35Until("the code ran out") { bench.row == .ranOut }
        try bench.click(PairSheetID.showNewCode)
        try await a35Until("the new code shows") { bench.row == .code }
        await bench.host.release()
        try await a713aSettle()
        #expect(bench.controller.errorLine == nil)
        #expect(bench.notices.contains { $0.contains(noPhone) })
        // A refused "Allow", then the asker changes: the line goes.
        try await bench.armedAsker("offer-2")
        try bench.click(PairSheetID.allow)
        try await a35Until("the error shows") { bench.controller.errorLine == notConnected }
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer("offer-2", asker: "phone-1", connected: false)))
        try await a35Until("the asker is not connected") { bench.state.pairOffer?.asker.connected == false }
        #expect(bench.controller.errorLine == nil)
    }
}

/// A host that leaves the window takes its sheet, and its code, with it.
@MainActor @Test func a713a_aHostThatLeavesClosesTheSheet() async throws {
    try await withA713a { bench in
        try await bench.openWithCode()
        weak let view = bench.sheet
        bench.sides[0].gone = true
        bench.controller.render()
        #expect(bench.sheet == nil)
        #expect(bench.shell.subviews.contains { $0.identifier?.rawValue == PairingControllerID.sheet } == false)
        try await a35Until("nothing holds the sheet") { view == nil }
    }
}

/// A drop: nothing of the sheet is sent again by itself. `begin_pairing`
/// shows the drop and "Try again"; an answer of an older `begin_pairing`
/// changes nothing and its offer ends; "Allow" on a connection that is down
/// sends nothing, and one that the drop cut off says so.
@MainActor @Test func a713a_aDropNeverRepeatsACommandOfTheSheet() async throws {
    try await withA713a { bench in
        let dropped = "The connection to home-mac dropped."
        await bench.host.hold { if case .beginPairing? = $0.body { true } else { false } }
        bench.controller.addPhone(onHost: bench.record.id)
        try await a35Until("begin_pairing is sent") { await bench.begins() == 1 }
        await bench.host.cutNewest()
        try await a35Until("the sheet says the connection dropped") { bench.sheet?.model.title == dropped }
        #expect(bench.sheet?.model.buttons.map(\.title) == ["Close"])
        try await a35Until("the connection is back") { bench.snapshots == 2 && bench.ready }
        // "Try again" sends one new `begin_pairing`.
        let begins = await bench.begins()
        let retry = try #require(bench.controller.retryButton)
        #expect(retry.isHidden == false)
        retry.performClick(nil)
        #expect(bench.row == .waiting)
        try await a35Until("begin_pairing again") { await bench.begins() == begins + 1 }
        // Its answer comes first, then the answer of the older one.
        await bench.host.releaseLast()
        try await a35Until("the new code shows") { bench.row == .code }
        // The first one went into the cut connection ("offer-2"); the
        // connection sent it once more after the drop ("offer-3").
        await bench.host.release()
        try await a35Until("the offer of the older answer ends") { await bench.ends() == ["offer-3"] }
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer("offer-1", asker: "phone-1")))
        try await a35Until("the asker of the shown offer") { bench.row == .asker }

        // "Allow" on a connection that is down sends nothing.
        bench.up += Limits.deviceCardArm + 0.1
        bench.controller.tick()
        bench.ready = false
        try bench.click(PairSheetID.allow)
        #expect(bench.controller.errorLine == dropped)
        try await a713aSettle()
        #expect(await bench.answers().isEmpty)
        bench.ready = true

        // "Allow" that a drop cuts off: the sheet says so.
        await bench.host.hold { if case .answerPair? = $0.body { true } else { false } }
        try bench.click(PairSheetID.allow)
        try await a35Until("answer_pair is sent") { await bench.answers().count == 1 }
        #expect(bench.controller.errorLine == nil)
        // The host still holds the offer and its asker after the drop.
        await bench.host.set(snapshotOffer: a713aOffer("offer-1", asker: "phone-1"))
        await bench.host.cutNewest()
        try await a35Until("the sheet says the answer was cut off") { bench.controller.errorLine == dropped }
        try await a35Until("the connection is back again") { bench.snapshots == 3 }
        #expect(bench.controller.errorLine == dropped)
        #expect(bench.row == .asker)
        await bench.host.release()
    }
}

/// "Allow" counts only while the sheet has it on: a press that comes right
/// after a new asker, or after the asker connects again, sends nothing.
@MainActor @Test func a713a_allowBeforeTheArmSendsNothing() async throws {
    try await withA713a { bench in
        try await bench.openWithCode()
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer(asker: "phone-1")))
        try await a35Until("the asker shows") { bench.row == .asker }
        bench.sheet?.onAllow?()
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer(asker: "phone-1", connected: false)))
        try await a35Until("the asker is not connected") { bench.state.pairOffer?.asker.connected == false }
        bench.up += Limits.deviceCardArm * 2
        bench.controller.tick()
        bench.sheet?.onAllow?()
        await bench.host.sendHost(.pairOfferUpserted(a713aOffer(asker: "phone-1", connected: true)))
        try await a35Until("the asker is connected again") { bench.state.pairOffer?.asker.connected == true }
        bench.sheet?.onAllow?()
        try await a713aSettle()
        #expect(await bench.answers().isEmpty)
    }
}

/// The minutes left are on the clock of the host: a host 5 minutes ahead of
/// this Mac leaves 5 of the 10.
@MainActor @Test func a713a_theMinutesFollowTheClockOfTheHost() async throws {
    try await withA713a(ahead: 300) { bench in
        try await bench.openWithCode()
        #expect(bench.sheet?.model.minutesLeft == 5)
    }
}

// MARK: - Through `AppModel`

/// A token store in memory, so that a test never touches the Keychain.
private final class A713aTokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func token(forHost hostID: String) throws -> String? {
        lock.withLock { tokens[hostID] }
    }

    func setToken(_ token: String?, forHost hostID: String) throws {
        lock.withLock { tokens[hostID] = token }
    }
}

/// The lines of `AppModel`: the controller gets the hosts of the window, its
/// connection events and whether it is ready; "Add a phone…" opens the sheet
/// of that host; the other parts count the sheet as a sheet, a render of the
/// window keeps it, and the pairing sheet waits for their sheets.
@MainActor @Test func a713a_throughAppModel() async throws {
    let bin = repoRoot.appendingPathComponent("engine/target/debug")
    let engine = bin.appendingPathComponent("pitwalld")
    let tool = bin.appendingPathComponent("pitwall")
    try #require(FileManager.default.isExecutableFile(atPath: engine.path), "\(engine.path) is missing. Run `cargo build` in engine/ first")
    try #require(FileManager.default.isExecutableFile(atPath: tool.path), "\(tool.path) is missing. Run `cargo build` in engine/ first")
    // A short real path: the path of a Unix socket is at most 103 bytes.
    let scratch = URL(fileURLWithPath: "/private/tmp/pw-a713a-\(UUID().uuidString.prefix(8).lowercased())")
    let root = scratch.appendingPathComponent("e")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    setenv("SHELL", "/bin/sh", 1)
    let config = AppConfig(enginePath: engine, toolPath: tool, hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root)
    // A second host, on an address where nothing listens: it is never ready.
    let remote = HostRecord(
        id: "remote-1", name: "Work Mac", shortName: "Work", colorHex: "#f59e0b",
        endpoint: .webSocket(url: try #require(URL(string: "ws://127.0.0.1:9/v1/socket"))), deviceID: "device-9")
    try HostRecordFile(url: config.hostsFile).save([remote])
    let tokens = A713aTokens()
    try tokens.setToken("token-9", forHost: remote.id)
    let suite = "pitwall.test.a713a.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let app = AppModel(config: config, tokens: tokens, defaults: defaults)
    let window = host(app.shell, size: Theme.Metric.referenceSize)
    do {
        try await app.start()
        let localID = try #require(try HostRecordFile(url: config.hostsFile).load().first { $0.isLocal }?.id)
        // The welcome of the Local engine reached the controller.
        try await a35Until("the welcome of the Local engine") { app.pairing.protocolVersion(ofHost: localID) != nil }
        // The host that is not connected has the item off.
        let off = try #require(app.pairing.addItem(to: nil, hostID: remote.id).items.first { $0.identifier?.rawValue == HostChipMenuID.addPhone })
        #expect(off.isEnabled == false)
        #expect(off.toolTip == "Connect to Work Mac to add a phone.")
        app.pairing.addPhone(onHost: remote.id)
        #expect(app.pairing.hasSheet == false)
        // "Add a phone…" of the Local engine opens its sheet over the window.
        let menu = app.pairing.addItem(to: nil, hostID: localID)
        let index = try #require(menu.items.firstIndex { $0.identifier?.rawValue == HostChipMenuID.addPhone })
        menu.performActionForItem(at: index)
        #expect(app.pairing.hasSheet)
        #expect(app.pairing.sheetHostID == localID)
        #expect(app.pairing.sheetView?.model.row == .localEngine)
        let overlay = try #require(app.pairing.overlayView)
        #expect(overlay.superview === app.shell)
        // The other parts count it as a sheet: no key of theirs acts under it.
        #expect(app.chat.otherSheetIsOpen())
        #expect(app.review.otherSheetIsOpen())
        #expect(app.archive.otherSheetIsOpen())
        #expect(app.work.chatSheetIsOpen())
        // A render of the window keeps it.
        app.toggleWorkspaceList()
        app.toggleWorkspaceList()
        #expect(app.pairing.hasSheet)
        #expect(overlay.superview === app.shell)
        try #require(app.pairing.sheetView.flatMap { find($0, PairSheetID.close) as? NSButton }).performClick(nil)
        #expect(app.pairing.hasSheet == false)
        #expect(app.chat.otherSheetIsOpen() == false)
        // Another sheet of the window: the pairing sheet that opens by itself waits for it.
        app.openServersSheet(onHost: localID)
        #expect(app.pairing.otherSheetIsOpen())
        #expect(window.isVisible == false)
    } catch {
        await app.stop()
        throw error
    }
    await app.stop()
}
