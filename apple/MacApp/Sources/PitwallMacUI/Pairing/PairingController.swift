import AppKit
import PitwallKit

// Card A713a. "Add a phone" in the window (CONTRACTS-7.md 4.5, 5.1, 2.4):
// the menu item of a host, the one sheet of the app, and the commands
// `begin_pairing`, `end_pairing` and `answer_pair` of that host. The sheet
// is `PairSheetView` (card A706); this file only feeds it and answers it.
// The code and the link live in the open sheet only: nothing here logs,
// writes or keeps them after the sheet closes.

/// What the wiring knows of one host, for the sheet.
public struct PairingHost {
    public var record: HostRecord
    public var connection: Connection
    /// The state of its `host` stream: `pairOffer` and `lastPairEnd`.
    public var state: HostState
    /// The connection is ready.
    public var isReady: Bool

    public init(record: HostRecord, connection: Connection, state: HostState, isReady: Bool) {
        self.record = record
        self.connection = connection
        self.state = state
        self.isReady = isReady
    }
}

/// "Add a phone" for every host of the window, with one sheet at a time for
/// the whole app.
///
/// - `addItem(to:hostID:)` adds "Add a phone…" to the menu of a host.
/// - `addPhone(onHost:)` opens the sheet at once in its waiting state and
///   sends `begin_pairing`; its answer starts the sheet. The Local engine
///   and a host of version 1 get their text and "Close", with no command.
/// - `receive(_:fromHost:)` takes every event of a connection, after the
///   wiring folded it into the `HostState` that `host` gives: the state of
///   the connection, the welcome (the version and the clock of the host),
///   and the `host` stream. Only the events of the host of the open sheet,
///   for the offer of that sheet, change it.
/// - A new snapshot with a live offer that this Mac made opens the sheet by
///   itself, but never over another sheet of the window
///   (`otherSheetIsOpen`): it waits, and `render()` opens it once no sheet
///   is open. Two such offers show one after the other.
/// - A pairing command is sent only on a ready connection, and is never sent
///   again by this controller: after a drop the sheet says so, and the owner
///   clicks again.
/// - The sheet plans its own redraws (the minutes left, the late "Allow")
///   with the two clocks given here; `tick()` draws again now.
@MainActor
public final class PairingController {
    private let shell: FocusShellView
    private let host: @MainActor (String) -> PairingHost?
    private let clock: @MainActor () -> Date
    private let uptime: @MainActor () -> TimeInterval
    private let notice: @MainActor (String) -> Void
    /// True while another sheet of the window is open: the sheet that opens
    /// by itself waits for it to close.
    public var otherSheetIsOpen: @MainActor () -> Bool = { false }
    /// `welcome.protocol` of each host, from its last welcome.
    private var versions: [String: UInt32] = [:]
    /// The clock of each host minus the clock of this Mac.
    private var offsets: [String: TimeInterval] = [:]
    private var sheet: OpenSheet?
    private var sheetCount = 0
    /// Hosts whose last snapshot held a live offer of this Mac that no sheet
    /// showed yet, oldest first.
    private var waiting: [String] = []
    /// Offers that this app ended with `end_pairing`: a snapshot taken
    /// before the end reached the host does not open them again.
    private var endedHere: Set<String> = []

    /// `clock`: the wall clock, for the minutes left. `uptime`: a clock
    /// that does not jump, for the late "Allow". Tests give their own.
    /// `notice`: the log of the app, for a command that failed. It never
    /// gets the code or the link.
    public init(
        shell: FocusShellView, clock: @escaping @MainActor () -> Date = { Date() },
        uptime: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        notice: @escaping @MainActor (String) -> Void, host: @escaping @MainActor (String) -> PairingHost?
    ) {
        self.shell = shell
        self.notice = notice
        self.clock = clock
        self.uptime = uptime
        self.host = host
    }

    /// The one sheet that is open. Its secrets stay in it.
    private final class OpenSheet {
        let number: Int
        let hostID: String
        let view: PairSheetView
        let overlay: PairOverlay
        /// The answer of the last `begin_pairing` of this sheet.
        var begun: PWPairingOffer?
        /// The number of the last `begin_pairing`: an older answer changes nothing.
        var request = 0
        /// A `begin_pairing` of this sheet waits for its answer.
        var beginning = false
        /// The number of the "Allow" or "Deny" that waits for its answer, 0
        /// for none. A drop makes the answer of the one in flight count for
        /// nothing.
        var answering = 0
        var answers = 0
        /// The Local engine, a refusal or a drop: no offer to follow.
        var fixed = false
        /// The offer of `begun` as the stream showed it last: after its end
        /// it still names the asker.
        var kept: PWPairOfferInfo?
        var end: PWPairOfferEnded?
        /// A new snapshot did not hold the offer of `begun` (the engine restarted).
        var missing = false
        /// The offer of `begun` that the sheet shows now, with its asker.
        var shown: PWPairOfferInfo?
        var row: PairSheetModel.Row?

        init(number: Int, hostID: String, view: PairSheetView, overlay: PairOverlay) {
            self.number = number
            self.hostID = hostID
            self.view = view
            self.overlay = overlay
        }
    }

    // MARK: For the window and for tests

    /// True while the pairing sheet is over the window.
    public var hasSheet: Bool { sheet != nil }
    /// The view of the open sheet, `nil` when none is open.
    var sheetView: PairSheetView? { sheet?.view }
    /// The host of the open sheet.
    var sheetHostID: String? { sheet?.hostID }
    /// The error line of the sheet: the answer of a refused "Allow" or "Deny".
    var errorLine: String? { sheet?.overlay.error }
    /// The view that holds the sheet over the window.
    var overlayView: NSView? { sheet?.overlay }
    /// "Try again" under the sheet, after a drop.
    var retryButton: NSButton? { sheet.flatMap { $0.overlay.retry == nil ? nil : $0.overlay.retryButton } }
    /// `welcome.protocol` of the last welcome of a host.
    func protocolVersion(ofHost hostID: String) -> UInt32? { versions[hostID] }

    // MARK: The menu

    /// Adds "Add a phone…" for the host to `menu` (5.1). On for a host whose
    /// connection is ready with version 2, and for the Local engine. On a
    /// host of version 1 it is off, with the text of 2.4.
    public func addItem(to menu: NSMenu?, hostID: String) -> NSMenu {
        guard let info = host(hostID) else { return menu ?? NSMenu() }
        let version = versions[hostID] ?? 0
        let approver = info.isReady && version > 1
        let menu = HostChipMenu.addPhoneItem(to: menu, host: info.record, isApprover: approver) { [weak self] record in
            self?.addPhone(onHost: record.id)
        }
        if info.isReady, version == 1, !info.record.isLocal,
            let item = menu.items.last(where: { $0.identifier?.rawValue == HostChipMenuID.addPhone })
        {
            item.toolTip = Self.updateText(info.record.name)
        }
        return menu
    }

    /// The text of 2.4 for a host of version 1.
    static func updateText(_ hostName: String) -> String {
        "Update Bastion on \(PairSheetModel.shown(hostName)) to add a phone."
    }

    /// The text of a command that the drop of the connection cut off.
    static func droppedText(_ hostName: String) -> String {
        "The connection to \(PairSheetModel.shown(hostName)) dropped."
    }

    // MARK: Opening

    /// "Add a phone…" of a host. With a sheet open, that sheet comes to the
    /// front and nothing else happens.
    public func addPhone(onHost hostID: String) {
        if let sheet {
            shell.window?.makeFirstResponder(sheet.overlay)
            if shell.window?.isVisible == true { shell.window?.makeKeyAndOrderFront(nil) }
            return
        }
        guard let info = host(hostID) else { return }
        if info.record.isLocal {
            let sheet = present(hostID: hostID, hostName: info.record.name)
            sheet.fixed = true
            sheet.view.showLocalEngine()
            return
        }
        // The item is off for a host that is not connected (4.5).
        guard info.isReady else { return }
        // Version 1 has no pairing: nothing is sent there (2.4).
        guard let version = versions[hostID], version > 1 else {
            let sheet = present(hostID: hostID, hostName: info.record.name)
            sheet.fixed = true
            sheet.view.showRefusal(Self.updateText(info.record.name))
            return
        }
        begin(present(hostID: hostID, hostName: info.record.name))
    }

    private func present(hostID: String, hostName: String) -> OpenSheet {
        sheetCount += 1
        let number = sheetCount
        let view = PairSheetView(hostName: hostName, hostOffset: offsets[hostID] ?? 0, clock: clock, uptime: uptime)
        let overlay = PairOverlay(sheet: view)
        let sheet = OpenSheet(number: number, hostID: hostID, view: view, overlay: overlay)
        view.onCancel = { [weak self] in self?.close(number) }
        view.onDone = { [weak self] in self?.close(number) }
        view.onClose = { [weak self] in self?.close(number) }
        view.onDeny = { [weak self] in self?.answer(.deny, number) }
        view.onAllow = { [weak self] in self?.answer(.allow, number) }
        view.onShowNewCode = { [weak self] in self?.beginAgain(number) }
        overlay.onEscape = { [weak self] in self?.escape(number) }
        // Another sheet of the window took the place of this one: it is closed.
        overlay.onRemoved = { [weak self] in self?.close(number) }
        self.sheet = sheet
        waiting.removeAll { $0 == hostID }
        shell.setSheet(overlay)
        shell.window?.makeFirstResponder(overlay)
        return sheet
    }

    /// Escape and cmd-period: "Cancel", "Close" or "Done" of the row. In the
    /// row of an asker no key does anything: the owner clicks "Deny" or "Allow".
    private func escape(_ number: Int) {
        guard let sheet, sheet.number == number, sheet.view.model.row != .asker else { return }
        close(number)
    }

    // MARK: The connection

    /// An event of the connection of a host, after the wiring folded it.
    public func receive(_ event: ConnectionEvent, fromHost hostID: String) {
        switch event {
        case .state(let state):
            if state != .ready, let sheet, sheet.hostID == hostID { dropped(sheet) }
        case .welcome(let welcome):
            versions[hostID] = welcome.protocol
            let offset = welcome.hostTimeMs == 0 ? 0 : Double(welcome.hostTimeMs) / 1000 - clock().timeIntervalSince1970
            offsets[hostID] = offset
            if let sheet, sheet.hostID == hostID { sheet.view.hostOffset = offset }
        case .host(let message):
            if case .resumeReset? = message.body { snapshot(ofHost: hostID) }
            if sheet?.hostID == hostID { feed() }
            openWaiting()
        default:
            return
        }
    }

    /// After each change of the window: a sheet whose host left closes, and
    /// a live offer of this Mac that waited for another sheet opens now.
    public func render() {
        if let sheet, host(sheet.hostID) == nil { close(sheet.number) }
        openWaiting()
    }

    /// Draws the sheet again with the clocks of now.
    public func tick() {
        feed()
    }

    /// A new snapshot of the `host` stream of a host.
    private func snapshot(ofHost hostID: String) {
        guard let info = host(hostID) else { return }
        if let sheet, sheet.hostID == hostID {
            // The sheet follows this host already. Its offer missing from the
            // snapshot: the engine restarted, and the code no longer works.
            if let begun = sheet.begun, sheet.end == nil, info.state.pairOffer?.offerID != begun.offerID { sheet.missing = true }
            return
        }
        if ownLiveOffer(onHost: hostID) != nil, !waiting.contains(hostID) { waiting.append(hostID) }
    }

    /// The live offer of a host that this Mac made, that no `end_pairing` of
    /// this app ended. Never for the Local engine or a host of version 1 (2.4).
    private func ownLiveOffer(onHost hostID: String) -> PWPairOfferInfo? {
        guard let version = versions[hostID], version > 1, let info = host(hostID), info.isReady, !info.record.isLocal,
            let offer = info.state.pairOffer, !offer.createdBy.isEmpty, offer.createdBy == info.record.deviceID,
            !endedHere.contains(offer.offerID)
        else { return nil }
        return offer
    }

    /// Opens the sheet for the oldest live offer of this Mac that waits, when
    /// no sheet is open. The code went with the old process, so the sheet
    /// shows only the offer.
    private func openWaiting() {
        guard sheet == nil, !waiting.isEmpty, !otherSheetIsOpen() else { return }
        while !waiting.isEmpty {
            let hostID = waiting.removeFirst()
            guard let info = host(hostID), let offer = ownLiveOffer(onHost: hostID) else { continue }
            let sheet = present(hostID: hostID, hostName: info.record.name)
            var begun = PWPairingOffer()
            begun.offerID = offer.offerID
            begun.expiresMs = offer.expiresMs
            sheet.begun = begun
            feed()
            return
        }
    }

    /// Gives the sheet the offer of its host as the stream holds it now. An
    /// offer of another ID, or of another device, changes nothing.
    private func feed() {
        guard let sheet, !sheet.fixed else { return }
        guard let info = host(sheet.hostID) else {
            close(sheet.number)
            return
        }
        let deviceID = info.record.deviceID
        var offer: PWPairOfferInfo?
        if let begun = sheet.begun {
            // Only the Mac that made an offer shows it.
            if let own = info.state.pairOffer, own.offerID == begun.offerID, !deviceID.isEmpty, own.createdBy == deviceID {
                sheet.kept = own
            }
            if let end = info.state.lastPairEnd, end.offerID == begun.offerID { sheet.end = end }
            offer = sheet.missing && sheet.end == nil ? nil : sheet.kept
        }
        let shown = PairSheetModel.own(offer, of: sheet.begun)
        // The error line is about the asker that the sheet showed then.
        if shown != sheet.shown { sheet.overlay.error = nil }
        sheet.shown = shown
        sheet.view.update(begun: sheet.begun, offer: offer, end: sheet.end)
        // The update may have closed the sheet (`DENIED`).
        guard self.sheet === sheet else { return }
        if sheet.row != sheet.view.model.row {
            sheet.row = sheet.view.model.row
            sheet.overlay.error = nil
        }
    }

    /// "Show a new code" and "Try again".
    private func beginAgain(_ number: Int) {
        guard let sheet, sheet.number == number, !sheet.beginning, sheet.begun != nil || sheet.overlay.retry != nil else { return }
        begin(sheet)
    }

    /// Sends `begin_pairing` for the sheet; the sheet waits for its answer.
    private func begin(_ sheet: OpenSheet) {
        sheet.request += 1
        sheet.begun = nil
        sheet.kept = nil
        sheet.end = nil
        sheet.missing = false
        sheet.fixed = false
        // The answer of the old offer shows nowhere.
        sheet.answering = 0
        sheet.overlay.retry = nil
        sheet.overlay.error = nil
        guard let info = host(sheet.hostID) else {
            close(sheet.number)
            return
        }
        // Nothing waits in the connection to be sent at the next connect.
        guard info.isReady else {
            showDropped(sheet, hostName: info.record.name)
            return
        }
        feed()
        sheet.beginning = true
        let connection = info.connection
        let name = info.record.name
        let hostID = sheet.hostID
        let number = sheet.number
        let request = sheet.request
        Task { [weak self] in
            let result: Result<PWPairingOffer, any Error>
            do {
                result = .success(try await connection.beginPairing())
            } catch {
                result = .failure(error)
            }
            self?.began(result, number: number, request: request, hostID: hostID, hostName: name)
        }
    }

    private func began(_ result: Result<PWPairingOffer, any Error>, number: Int, request: Int, hostID: String, hostName: String) {
        guard let sheet, sheet.number == number, sheet.request == request else {
            // The sheet closed while the code came, or a newer `begin_pairing`
            // or a drop took the place of this one: nobody will show this
            // offer, so it ends now, else the next snapshot would open it.
            if case .success(let offer) = result { endPairing(offer.offerID, onHost: hostID) }
            if case .failure(let error) = result { notice("\(hostName) did not make a pairing code: \(AppModel.text(of: error))") }
            return
        }
        sheet.beginning = false
        switch result {
        case .success(let offer):
            sheet.begun = offer
            feed()
        case .failure(let error):
            let text = AppModel.text(of: error)
            notice("\(hostName) did not make a pairing code: \(text)")
            sheet.fixed = true
            sheet.view.showRefusal(text)
        }
    }

    /// The connection of the host of the sheet dropped. A `begin_pairing` or
    /// an answer in flight counts for nothing: the owner clicks again.
    private func dropped(_ sheet: OpenSheet) {
        let name = host(sheet.hostID)?.record.name ?? ""
        if sheet.beginning {
            sheet.request += 1
            showDropped(sheet, hostName: name)
        }
        if sheet.answering != 0 {
            sheet.answering = 0
            sheet.overlay.error = Self.droppedText(name)
        }
    }

    /// "The connection to <host> dropped.", "Close", and "Try again" for a
    /// new `begin_pairing`.
    private func showDropped(_ sheet: OpenSheet, hostName: String) {
        sheet.beginning = false
        sheet.fixed = true
        sheet.view.showRefusal(Self.droppedText(hostName))
        let number = sheet.number
        sheet.overlay.retry = { [weak self] in self?.beginAgain(number) }
    }

    /// "Allow" or "Deny" for the asker that the sheet shows.
    private func answer(_ decision: PWPairDecision, _ number: Int) {
        guard let sheet, sheet.number == number, sheet.answering == 0, let begun = sheet.begun, let shown = sheet.shown, shown.hasAsker,
            let info = host(sheet.hostID)
        else { return }
        // "Allow" counts only while the sheet has it on (the late arm).
        if decision == .allow, !sheet.view.model.buttons.contains(where: { $0.id == .allow && $0.isOn }) { return }
        guard info.isReady else {
            sheet.overlay.error = Self.droppedText(info.record.name)
            return
        }
        sheet.overlay.error = nil
        sheet.answers += 1
        let round = sheet.answers
        sheet.answering = round
        let connection = info.connection
        let name = info.record.name
        let offerID = begun.offerID
        let deviceID = shown.asker.deviceID
        Task { [weak self] in
            var failure: String?
            do {
                try await connection.answerPair(offerID: offerID, deviceID: deviceID, decision: decision)
            } catch {
                failure = AppModel.text(of: error)
            }
            guard let self else { return }
            if let failure { self.notice("\(name) did not take the answer to the pairing request: \(failure)") }
            // The answer of an older sheet, offer or asker, or one that a drop cut off, shows nowhere.
            guard let sheet = self.sheet, sheet.number == number, sheet.answering == round else { return }
            sheet.answering = 0
            guard let failure, sheet.begun?.offerID == offerID, sheet.shown?.asker.deviceID == deviceID else { return }
            sheet.overlay.error = failure
        }
    }

    /// Closes the sheet `number`. An offer of it that lives ends (`end_pairing`).
    private func close(_ number: Int) {
        guard let sheet, sheet.number == number else { return }
        self.sheet = nil
        if !sheet.fixed, sheet.end == nil, let begun = sheet.begun { endPairing(begun.offerID, onHost: sheet.hostID) }
        if sheet.overlay.superview === shell { shell.setSheet(nil) }
        openWaiting()
    }

    /// `end_pairing` on a ready connection. On a connection that is down it
    /// is not sent: the offer then shows again at the next connect (4.5).
    private func endPairing(_ offerID: String, onHost hostID: String) {
        guard let info = host(hostID), info.isReady else { return }
        endedHere.insert(offerID)
        let connection = info.connection
        let hostName = info.record.name
        Task { [weak self] in
            do {
                try await connection.endPairing(offerID: offerID)
            } catch {
                self?.notice("\(hostName) did not end the pairing offer: \(AppModel.text(of: error))")
            }
        }
    }
}

// The open sheet holds the code: no text or dump of the controller shows it.
extension PairingController: CustomStringConvertible, CustomReflectable {
    nonisolated public var description: String { "PairingController(<hidden>)" }

    nonisolated public var customMirror: Mirror {
        Mirror(self, children: ["secrets": "<hidden>"], displayStyle: .class)
    }
}

/// The sheet over the window, as `SheetOverlay` does for the other sheets:
/// the window dimmed behind, and a click beside the sheet does nothing.
/// Under the sheet, inside its box, the error line of a refused answer and
/// "Try again" after a drop. The box follows the height of the sheet.
///
/// No key reaches the window under it: every key and every key equivalent
/// stops here, but those of the app as a whole (Quit, Hide, Minimize), so
/// no menu item moves the focus or acts on a chat, and no Return answers an
/// approval. Escape and cmd-period call `onEscape`.
@MainActor
private final class PairOverlay: NSView {
    var onEscape: (@MainActor () -> Void)?
    var onRemoved: (@MainActor () -> Void)?
    /// "Try again" shows while this is set.
    var retry: (@MainActor () -> Void)? {
        didSet { layoutFooter() }
    }
    let retryButton = PairRetryButton(title: "Try again")
    private let box = NSView()
    private let footer = NSStackView()
    private let errorField = NSTextField(wrappingLabelWithString: "")
    private let withFooter: NSLayoutConstraint
    private let withoutFooter: NSLayoutConstraint

    var error: String? {
        didSet {
            errorField.stringValue = error ?? ""
            layoutFooter()
        }
    }

    init(sheet: PairSheetView) {
        sheet.translatesAutoresizingMaskIntoConstraints = false
        footer.translatesAutoresizingMaskIntoConstraints = false
        box.translatesAutoresizingMaskIntoConstraints = false
        withFooter = footer.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -Theme.Sheet.padding)
        withoutFooter = sheet.bottomAnchor.constraint(equalTo: box.bottomAnchor)
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(PairingControllerID.sheet)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        box.wantsLayer = true
        box.layer?.backgroundColor = Theme.Color.surface.cgColor
        box.layer?.cornerRadius = WorkMetric.sheetRadius
        box.layer?.masksToBounds = true
        box.layer?.borderWidth = 1
        box.layer?.borderColor = Theme.Color.lineStrong.cgColor
        addSubview(box)
        box.addSubview(sheet)
        let width = PairSheetView.width - 2 * Theme.Sheet.padding
        errorField.font = Theme.Font.ui(Theme.Sheet.textSize)
        errorField.textColor = Theme.Color.del
        errorField.isSelectable = false
        errorField.preferredMaxLayoutWidth = width
        errorField.identifier = NSUserInterfaceItemIdentifier(PairingControllerID.error)
        errorField.translatesAutoresizingMaskIntoConstraints = false
        retryButton.identifier = NSUserInterfaceItemIdentifier(PairingControllerID.retry)
        retryButton.onPress = { [weak self] in self?.retry?() }
        footer.orientation = .vertical
        footer.alignment = .trailing
        footer.spacing = Theme.Sheet.gap
        footer.addArrangedSubview(errorField)
        footer.addArrangedSubview(retryButton)
        box.addSubview(footer)
        NSLayoutConstraint.activate([
            box.centerXAnchor.constraint(equalTo: centerXAnchor),
            box.centerYAnchor.constraint(equalTo: centerYAnchor),
            sheet.topAnchor.constraint(equalTo: box.topAnchor),
            sheet.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            sheet.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            footer.topAnchor.constraint(equalTo: sheet.bottomAnchor),
            footer.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: Theme.Sheet.padding),
            footer.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -Theme.Sheet.padding),
            errorField.widthAnchor.constraint(equalToConstant: width),
        ])
        layoutFooter()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PairOverlay is made in code")
    }

    private func layoutFooter() {
        errorField.isHidden = error == nil
        retryButton.isHidden = retry == nil
        let shown = error != nil || retry != nil
        footer.isHidden = !shown
        withoutFooter.isActive = !shown
        withFooter.isActive = shown
    }

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {}

    override func scrollWheel(with event: NSEvent) {}

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    // Key code 53 is Escape. Every other key stops here: no key presses a
    // button of the sheet, and the window under it gets none.
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?() }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if PairOverlayKeys.isForTheApp(event, in: NSApp?.mainMenu) { return false }
        if PairOverlayKeys.isEscape(event) { onEscape?() }
        return true
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if superview == nil { onRemoved?() }
    }
}

/// The keys of the pairing sheet.
@MainActor
enum PairOverlayKeys {
    /// The actions of the main menu that are for the app as a whole: they
    /// work under the sheet.
    static let appActions: Set<Selector> = [
        #selector(NSApplication.terminate(_:)), #selector(NSApplication.hide(_:)), #selector(NSApplication.hideOtherApplications(_:)),
        #selector(NSApplication.unhideAllApplications(_:)), #selector(NSWindow.performMiniaturize(_:)), #selector(NSWindow.miniaturize(_:)),
    ]

    private static let modifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    /// Escape, or cmd-period.
    static func isEscape(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(modifiers)
        return (event.keyCode == 53 && flags.isEmpty) || (flags == .command && event.charactersIgnoringModifiers == ".")
    }

    /// True when `event` is the key equivalent of an item of `menu` (or of a
    /// menu under it) whose action is for the app as a whole.
    static func isForTheApp(_ event: NSEvent, in menu: NSMenu?) -> Bool {
        guard let menu, event.type == .keyDown, let key = event.charactersIgnoringModifiers?.lowercased(), !key.isEmpty else { return false }
        let flags = event.modifierFlags.intersection(modifiers)
        for item in menu.items {
            if let submenu = item.submenu, isForTheApp(event, in: submenu) { return true }
            guard let action = item.action, appActions.contains(action), !item.keyEquivalent.isEmpty else { continue }
            var itemFlags = item.keyEquivalentModifierMask.intersection(modifiers)
            // An upper-case key equivalent holds the shift key.
            if item.keyEquivalent != item.keyEquivalent.lowercased() { itemFlags.insert(.shift) }
            if item.keyEquivalent.lowercased() == key, itemFlags == flags { return true }
        }
        return false
    }
}

/// "Try again" under the sheet. As the buttons of the sheet: never the
/// default button, never the keyboard focus, and no key presses it. Only a
/// click does.
@MainActor
final class PairRetryButton: NSButton {
    var onPress: (@MainActor () -> Void)?

    init(title: String) {
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        keyEquivalent = ""
        wantsLayer = true
        layer?.cornerRadius = Theme.Sheet.buttonRadius
        layer?.backgroundColor = Theme.Color.raised.cgColor
        self.title = title
        attributedTitle = NSAttributedString(
            string: title, attributes: [.font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium), .foregroundColor: Theme.Color.text])
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PairRetryButton is made in code")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: ceil(attributedTitle.size().width) + 2 * Theme.Sheet.buttonPaddingX, height: Theme.Sheet.buttonHeight)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var acceptsFirstResponder: Bool { false }

    override func becomeFirstResponder() -> Bool { false }

    override var canBecomeKeyView: Bool { false }

    override func keyDown(with event: NSEvent) {}

    override func keyUp(with event: NSEvent) {}

    override func performKeyEquivalent(with event: NSEvent) -> Bool { false }

    @objc private func fire() {
        onPress?()
    }
}

public enum PairingControllerID {
    /// The view that holds the sheet over the window: the backdrop of every
    /// sheet of the window has this identifier.
    public static let sheet = WorkShellID.sheet
    /// The error line of the sheet.
    public static let error = "pair.error"
    /// "Try again" after a drop.
    public static let retry = "pair.retry"
}
