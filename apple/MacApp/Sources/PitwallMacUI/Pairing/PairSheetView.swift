import AppKit
import CoreImage
import PitwallKit

// Card A706. The sheet "Add a phone" (CONTRACTS-7.md 4.5): draws what
// `PairSheetModel` gives and calls back. It never talks to a connection; the
// wiring (card A713) sends `end_pairing`, `answer_pair` and `begin_pairing`.
// Every color, size and font comes from `Theme`. The code and the link are in
// the memory of this view only: labels that cannot be selected, no pasteboard,
// no log, and no description that holds them.

public enum PairSheetID {
    public static let title = "pair.title"
    /// The lines under the title: "pair.line.0", "pair.line.1", ...
    public static func line(_ index: Int) -> String { "pair.line.\(index)" }
    /// The words "Host" and "Code" and their values: "pair.field.0.word",
    /// "pair.field.0.value", ...
    public static func fieldWord(_ index: Int) -> String { "pair.field.\(index).word" }
    public static func fieldValue(_ index: Int) -> String { "pair.field.\(index).value" }
    /// The QR code.
    public static let qr = "pair.qr"
    public static let cancel = "pair.cancel"
    public static let deny = "pair.deny"
    public static let allow = "pair.allow"
    public static let done = "pair.done"
    public static let showNewCode = "pair.showNewCode"
    public static let close = "pair.close"

    static func button(_ id: PairSheetModel.ButtonID) -> String {
        switch id {
        case .cancel: return cancel
        case .deny: return deny
        case .allow: return allow
        case .done: return done
        case .showNewCode: return showNewCode
        case .close: return close
        }
    }
}

/// The numbers of the rows "Host" and "Code" (4.5): `Theme.Sheet` has none
/// for them. The 12 between the word and its value is `Theme.Sheet.gap`.
private enum PairMetric {
    static let wordSize: CGFloat = 12
    static let valueSize: CGFloat = 15
    static let rowGap: CGFloat = 6
    /// The least size of the address of the host, when it is long.
    static let smallestHostSize: CGFloat = 11
}

/// The sheet. Its width is `Theme.Metric.drawerWidth`; its height is
/// `fittingSize.height`.
///
/// - `update(begun:offer:end:)` gives it the answer of `begin_pairing` and
///   the offer of the sheet (see `PairSheetModel.init`, which says what card
///   A713 passes), `showLocalEngine()` and `showRefusal(_:)` the other two
///   texts.
/// - It makes the model with its own clocks (the wall clock for the minutes
///   left, the uptime for the late "Allow", which a jump of the wall clock
///   must not move), and notes the moment that an asker first shows
///   (`PairArm`). It draws again by itself when the minute or the arm changes.
/// - Neither button is the default one. Return, Enter and Space do nothing,
///   with Full Keyboard Access too: a button never takes the keyboard focus
///   and a key never presses it. Only a click does.
/// - A press calls back once: "Cancel", "Deny", "Allow", "Done", "Show a new
///   code", "Close". A row that closes the sheet (`.closes`) calls
///   `onClose` too, once; so does "Close".
@MainActor
public final class PairSheetView: NSView {
    public static let width = Theme.Metric.drawerWidth

    public var onCancel: (@MainActor () -> Void)?
    public var onDeny: (@MainActor () -> Void)?
    public var onAllow: (@MainActor () -> Void)?
    public var onDone: (@MainActor () -> Void)?
    public var onShowNewCode: (@MainActor () -> Void)?
    public var onClose: (@MainActor () -> Void)?

    /// The clock of the host minus the clock of this Mac.
    public var hostOffset: TimeInterval {
        didSet { refresh() }
    }

    /// What the sheet shows now.
    public private(set) var model: PairSheetModel

    private enum Source {
        case offer(begun: PWPairingOffer?, offer: PWPairOfferInfo?, end: PWPairOfferEnded?)
        case fixed(PairSheetModel)
    }

    private let hostName: String
    private let clock: @MainActor () -> Date
    private let uptime: @MainActor () -> TimeInterval
    private var source: Source
    private var arm = PairArm()
    private var hadWindow = false
    /// The ID of the offer of `begun` once the `host` stream showed it.
    private var seenOfferID: String?
    private var drawn: PairSheetModel?
    private var closeSent = false
    private var timer: Timer?
    /// A redraw is planned (the minute, the arm or the end time).
    var isRefreshScheduled: Bool { timer != nil }
    private let stack = NSStackView()

    public init(
        hostName: String, hostOffset: TimeInterval = 0, clock: @escaping @MainActor () -> Date = { Date() },
        uptime: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.hostName = hostName
        self.hostOffset = hostOffset
        self.clock = clock
        self.uptime = uptime
        source = .offer(begun: nil, offer: nil, end: nil)
        model = PairSheetModel(
            hostName: hostName, begun: nil, offer: nil, end: nil, now: clock(), hostOffset: hostOffset, uptime: uptime(), askerShownAt: nil)
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 100))
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Theme.Sheet.gap
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let pad = Theme.Sheet.padding
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.width),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: pad),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -pad),
        ])
        refresh()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("PairSheetView is made in code")
    }

    /// What `begin_pairing` answered, the offer of this sheet and its end.
    public func update(begun: PWPairingOffer?, offer: PWPairOfferInfo?, end: PWPairOfferEnded?) {
        if let offer, offer.offerID == begun?.offerID { seenOfferID = offer.offerID }
        source = .offer(begun: begun, offer: offer, end: end)
        refresh()
    }

    /// The text of a Mac that has only its Local engine.
    public func showLocalEngine() {
        source = .fixed(.localEngine())
        refresh()
    }

    /// The `message` of a refused `begin_pairing`, with "Close".
    public func showRefusal(_ message: String) {
        source = .fixed(.refused(message: message))
        refresh()
    }

    override public func draw(_ dirtyRect: NSRect) {
        Theme.Color.surface.setFill()
        dirtyRect.fill()
    }

    // MARK: Keys

    /// Return, Enter and Space do nothing: no button is the default one.
    override public func performKeyEquivalent(with event: NSEvent) -> Bool {
        if PairKeys.doNothing(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override public func keyDown(with event: NSEvent) {
        if PairKeys.doNothing(event) { return }
        super.keyDown(with: event)
    }

    // A timer of a sheet that left its window has nothing to draw for.
    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            hadWindow = true
            refresh()
        } else if hadWindow {
            timer?.invalidate()
            timer = nil
        }
    }

    // MARK: Drawing

    private func makeModel(now: Date, uptime: TimeInterval) -> PairSheetModel {
        switch source {
        case .fixed(let fixed):
            return fixed
        case .offer(let begun, let offer, let end):
            // Only an asker of the offer of this sheet counts for the wait of "Allow".
            if let own = PairSheetModel.own(offer, of: begun), own.hasAsker {
                arm.note(offerID: own.offerID, deviceID: own.asker.deviceID, connected: own.asker.connected, uptime: uptime)
            } else {
                arm.clear()
            }
            let seen = begun != nil && seenOfferID == begun?.offerID
            return PairSheetModel(
                hostName: hostName, begun: begun, offer: offer, offerSeen: seen, end: end, now: now, hostOffset: hostOffset, uptime: uptime,
                askerShownAt: arm.since)
        }
    }

    private func refresh() {
        let model = makeModel(now: clock(), uptime: uptime())
        self.model = model
        if model != drawn {
            drawn = model
            rebuild(model)
        }
        timer?.invalidate()
        timer = nil
        if let after = model.refreshAfter {
            let next = Timer(timeInterval: after, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            RunLoop.main.add(next, forMode: .common)
            timer = next
        }
        if model.row == .closes {
            if !closeSent {
                closeSent = true
                onClose?()
            }
        } else {
            closeSent = false
        }
    }

    private var contentWidth: CGFloat { Self.width - 2 * Theme.Sheet.padding }

    private func rebuild(_ model: PairSheetModel) {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        if !model.title.isEmpty {
            add(label(model.title, id: PairSheetID.title, size: Theme.Sheet.titleSize, weight: .semibold, color: Theme.Color.text))
        }
        if let link = model.qrLink, let qr = PairQRView(link: link) {
            qr.identifier = NSUserInterfaceItemIdentifier(PairSheetID.qr)
            let holder = NSView()
            holder.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(qr)
            NSLayoutConstraint.activate([
                holder.widthAnchor.constraint(equalToConstant: contentWidth),
                holder.heightAnchor.constraint(equalTo: qr.heightAnchor),
                // On whole points: a half point would make the modules uneven.
                qr.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: floor((contentWidth - qr.frame.width) / 2)),
                qr.topAnchor.constraint(equalTo: holder.topAnchor),
            ])
            add(holder)
        }
        for (index, line) in model.lines.enumerated() {
            if index == model.fieldsAfter, !model.fields.isEmpty { add(fieldsGrid(model.fields)) }
            add(label(line, id: PairSheetID.line(index)))
        }
        if model.fieldsAfter >= model.lines.count, !model.fields.isEmpty { add(fieldsGrid(model.fields)) }
        if !model.buttons.isEmpty {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = Theme.Sheet.buttonGap
            row.alignment = .centerY
            let spacer = NSView()
            spacer.setContentHuggingPriority(.init(1), for: .horizontal)
            row.addArrangedSubview(spacer)
            for spec in model.buttons {
                let button = PairButton()
                button.identifier = NSUserInterfaceItemIdentifier(PairSheetID.button(spec.id))
                button.show(title: spec.title, enabled: spec.isOn)
                button.onPress = { [weak self] in self?.pressed(spec.id) }
                row.addArrangedSubview(button)
            }
            row.translatesAutoresizingMaskIntoConstraints = false
            row.widthAnchor.constraint(equalToConstant: contentWidth).isActive = true
            add(row)
        }
        layoutSubtreeIfNeeded()
        setFrameSize(NSSize(width: Self.width, height: fittingSize.height))
    }

    private func add(_ view: NSView) {
        stack.addArrangedSubview(view)
    }

    private func pressed(_ id: PairSheetModel.ButtonID) {
        switch id {
        case .cancel: onCancel?()
        case .deny: onDeny?()
        case .allow: onAllow?()
        case .done: onDone?()
        case .showNewCode: onShowNewCode?()
        case .close: onClose?()
        }
    }

    private func label(
        _ text: String, id: String, size: CGFloat = Theme.Sheet.textSize, weight: NSFont.Weight = .regular, color: NSColor = Theme.Color.body
    ) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = Theme.Font.ui(size, weight)
        field.textColor = color
        return prepare(field, id: id)
    }

    private func label(_ line: PairSheetModel.Line, id: String) -> NSTextField {
        let size: CGFloat = line.style == .body ? Theme.Sheet.textSize : Theme.Sheet.metaSize
        let color: NSColor
        switch line.style {
        case .body: color = Theme.Color.body
        case .small: color = Theme.Color.mute
        // A notice, not an error: `amber`, not `del`.
        case .warning: color = Theme.Color.amber
        }
        let field = NSTextField(
            labelWithAttributedString: NSAttributedString(
                string: line.text, attributes: [.font: Theme.Font.ui(size), .foregroundColor: color, .paragraphStyle: Self.leftToRight]))
        return prepare(field, id: id)
    }

    /// "Host" and "Code", each with its value: the word in a column of its
    /// own (12 `mute`, left aligned), the value 15 semibold monospaced in
    /// `text`, on one line that never breaks and never shrinks. 6 between
    /// the rows, 12 between the word and its value.
    private func fieldsGrid(_ fields: [PairSheetModel.Field]) -> NSView {
        // What is left of a row for a value, after the widest word and the gap.
        let wordFont = Theme.Font.ui(PairMetric.wordSize)
        let widest = fields.map { ceil(NSAttributedString(string: $0.word, attributes: [.font: wordFont]).size().width) }.max() ?? 0
        let room = contentWidth - widest - Theme.Sheet.gap
        let rows: [[NSView]] = fields.enumerated().map { index, field in
            let word = NSTextField(
                labelWithAttributedString: NSAttributedString(
                    string: field.word,
                    attributes: [.font: wordFont, .foregroundColor: Theme.Color.mute, .paragraphStyle: Self.leftToRight]))
            let value = NSTextField(
                labelWithAttributedString: NSAttributedString(
                    string: field.value,
                    attributes: [
                        .font: Theme.Font.mono(Self.valueSize(field, room: room), .semibold), .foregroundColor: Theme.Color.text,
                        .paragraphStyle: Self.leftToRight,
                    ]))
            for (view, id) in [(word, PairSheetID.fieldWord(index)), (value, PairSheetID.fieldValue(index))] {
                view.identifier = NSUserInterfaceItemIdentifier(id)
                view.isSelectable = false
                view.baseWritingDirection = .leftToRight
                view.lineBreakMode = .byClipping
                view.maximumNumberOfLines = 1
                view.setContentCompressionResistancePriority(.required, for: .horizontal)
                view.setContentHuggingPriority(.required, for: .horizontal)
            }
            return [word, value]
        }
        let grid = NSGridView(views: rows)
        grid.columnSpacing = Theme.Sheet.gap
        grid.rowSpacing = PairMetric.rowGap
        grid.column(at: 0).xPlacement = .leading
        grid.column(at: 1).xPlacement = .leading
        grid.rowAlignment = .firstBaseline
        // The grid is as wide as its two columns: no extra space goes to the word column.
        grid.setContentHuggingPriority(.required, for: .horizontal)
        grid.translatesAutoresizingMaskIntoConstraints = false
        return grid
    }

    /// The base direction of every text of the sheet: a name that starts with
    /// Hebrew or Arabic letters must not turn the sentence around it.
    static let leftToRight: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = .leftToRight
        return style
    }()

    /// The size of a value: 15, and the address of the host (not the code)
    /// smaller, to 11 at the least, when it would else be cut (an IPv6 address).
    private static func valueSize(_ field: PairSheetModel.Field, room: CGFloat) -> CGFloat {
        var size = PairMetric.valueSize
        guard field.word == "Host" else { return size }
        while size > PairMetric.smallestHostSize {
            let width = NSAttributedString(string: field.value, attributes: [.font: Theme.Font.mono(size, .semibold)]).size().width
            if ceil(width) <= room { break }
            size -= 1
        }
        return size
    }

    /// A label that wraps at the width of the sheet and cannot be selected
    /// or copied (the code never goes to the pasteboard).
    private func prepare(_ field: NSTextField, id: String) -> NSTextField {
        field.baseWritingDirection = .leftToRight
        field.identifier = NSUserInterfaceItemIdentifier(id)
        field.isSelectable = false
        field.lineBreakMode = .byWordWrapping
        field.maximumNumberOfLines = 0
        field.preferredMaxLayoutWidth = contentWidth
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: contentWidth).isActive = true
        return field
    }
}

// The code and the link are secrets (5.1): no description, debug text or
// `dump` of the view shows the model or its parts.
extension PairSheetView {
    override public var description: String { "PairSheetView(<hidden>)" }

    override public var debugDescription: String { description }
}

extension PairSheetView: CustomReflectable {
    nonisolated public var customMirror: Mirror {
        Mirror(self, children: ["secrets": "<hidden>"], displayStyle: .class)
    }
}

// MARK: Parts

/// The keys that do nothing in this sheet: Return, Enter and Space (14.4 rule 8).
enum PairKeys {
    static func doNothing(_ event: NSEvent) -> Bool {
        event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 49
    }
}

/// A button of the sheet in the look of `Theme.Sheet`. Never the default
/// button: it has no key equivalent. It never takes the keyboard focus (the
/// focus ring is hidden, so Space on a focused button would press it
/// unseen), and a key sent to it does nothing: only a click presses it.
@MainActor
private final class PairButton: NSButton {
    var onPress: (@MainActor () -> Void)?

    init() {
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        keyEquivalent = ""
        wantsLayer = true
        layer?.cornerRadius = Theme.Sheet.buttonRadius
        layer?.backgroundColor = Theme.Color.raised.cgColor
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PairButton is made in code")
    }

    func show(title: String, enabled: Bool) {
        self.title = title
        isEnabled = enabled
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium), .foregroundColor: enabled ? Theme.Color.text : Theme.Color.mute])
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: ceil(attributedTitle.size().width) + 2 * Theme.Sheet.buttonPaddingX, height: Theme.Sheet.buttonHeight)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var acceptsFirstResponder: Bool { false }

    // `makeFirstResponder` can pass `acceptsFirstResponder`; this refuses it.
    override func becomeFirstResponder() -> Bool { false }

    override var canBecomeKeyView: Bool { false }

    override func keyDown(with event: NSEvent) {}

    override func keyUp(with event: NSEvent) {}

    override func performKeyEquivalent(with event: NSEvent) -> Bool { PairKeys.doNothing(event) }

    @objc private func fire() {
        onPress?()
    }
}

// MARK: The QR code

/// The QR code of a link: CoreImage `CIQRCodeGenerator`, correction level
/// `M`, a quiet margin of four modules, and every module a block of whole
/// points, drawn with no smoothing (a smoothed code does not scan).
enum PairQR {
    /// The quiet margin, in modules (the QR standard).
    static let quietModules = 4

    /// The modules of the code of `text`: its side, and row by row from the
    /// top, true for a dark module. `nil` when CoreImage makes none.
    static func modules(of text: String) -> (side: Int, dark: [Bool])? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let extent = output.extent.integral
        let side = Int(extent.width)
        guard side > 0, Int(extent.height) == side else { return nil }
        // CoreImage gives one pixel for each module. Read it into bytes.
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        CIContext(options: [.useSoftwareRenderer: true]).render(
            output, toBitmap: &bytes, rowBytes: side * 4, bounds: extent, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        // `render` writes the top row first.
        let dark = (0..<side * side).map { bytes[$0 * 4] < 128 }
        return (side, dark)
    }

    /// One pixel for each module, the quiet margin included, black on white.
    static func image(side: Int, dark: [Bool]) -> CGImage? {
        let total = side + 2 * quietModules
        var pixels = [UInt8](repeating: 255, count: total * total)
        for row in 0..<side {
            for column in 0..<side where dark[row * side + column] {
                pixels[(row + quietModules) * total + column + quietModules] = 0
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: total, height: total, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: total, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent)
    }
}

/// The view of the QR code: a square of whole points for each module.
@MainActor
final class PairQRView: NSView {
    /// Modules on a side, the quiet margin included.
    let totalModules: Int
    /// Points for each module.
    let pointsPerModule: Int
    private let image: CGImage

    init?(link: String) {
        guard let modules = PairQR.modules(of: link), let image = PairQR.image(side: modules.side, dark: modules.dark) else { return nil }
        self.image = image
        totalModules = image.width
        // Half of the width of the content, in whole points for each module.
        let room = Int((PairSheetView.width - 2 * Theme.Sheet.padding) / 2)
        pointsPerModule = max(1, room / totalModules)
        let side = CGFloat(totalModules * pointsPerModule)
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: side),
            heightAnchor.constraint(equalToConstant: side),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PairQRView is made in code")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        // Nearest neighbor: each module stays a hard square.
        context.interpolationQuality = .none
        context.draw(image, in: bounds)
    }
}
