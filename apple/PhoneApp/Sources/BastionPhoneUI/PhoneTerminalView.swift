import BastionKit
import SwiftTerm
import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// The real SwiftTerm view behind one small view that the terminal screen
// uses: UIKit on the phone, AppKit on the Mac (card A701).

private typealias T = PhoneTheme.Terminal

/// The delegate of the terminal: in this card typed text goes nowhere and
/// the size is the business of the view.
@MainActor
private final class PhoneTerminalDelegate: NSObject, TerminalViewDelegate {
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func send(source: TerminalView, data: ArraySlice<UInt8>) {}
    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

/// What both platforms share: the colors, the font, and the bytes. The bytes
/// are a value that can grow: a longer value that starts with the old one
/// feeds only the new part; any other value resets the terminal and is fed
/// whole. Nothing is fed before the view has its size, so that nothing is
/// laid out again at another width afterwards.
@MainActor
private final class PhoneTerminalCore {
    let terminal: TerminalView
    private let delegate = PhoneTerminalDelegate()
    /// The bytes that the terminal is to show.
    private var wanted: Data
    /// How many bytes of `wanted` the terminal has been fed since its last reset.
    private var fedOfWanted = 0
    private var hasSize = false
    /// All the bytes that were ever fed, and the resets: for the tests.
    private(set) var bytesFed = 0
    private(set) var resets = 0

    init(bytes: Data) {
        #if canImport(UIKit)
        terminal = PhoneTouchTerminalView(frame: .zero, font: PhoneTheme.terminalFont())
        #else
        terminal = TerminalView(frame: .zero, font: PhoneTheme.terminalFont())
        #endif
        wanted = bytes
        terminal.terminalDelegate = delegate
        Self.style(terminal)
    }

    /// The colors, the cursor and the 16 colors of the theme: the sample and
    /// the live terminal look the same.
    static func style(_ terminal: TerminalView) {
        let background = PhoneTheme.Terminal.background
        let foreground = PhoneTheme.Terminal.foreground
        #if canImport(UIKit)
        terminal.nativeBackgroundColor = UIColor(background)
        terminal.nativeForegroundColor = UIColor(foreground)
        terminal.caretColor = UIColor(PhoneTheme.Terminal.foreground)
        terminal.backgroundColor = UIColor(background)
        terminal.showsVerticalScrollIndicator = false
        terminal.showsHorizontalScrollIndicator = false
        terminal.inputAccessoryView = nil
        #else
        terminal.nativeBackgroundColor = NSColor(background)
        terminal.nativeForegroundColor = NSColor(foreground)
        terminal.caretColor = NSColor(PhoneTheme.Terminal.foreground)
        // SwiftTerm leaves the default background to the layer, and a bitmap
        // capture does not compose a layer. An opaque background a hair under
        // 1 makes it paint the background itself.
        terminal.translucentCellBackgrounds = true
        terminal.backgroundOpacity = 0.999
        #endif
        // A block cursor that shows with no focus.
        terminal.caretViewTracksFocus = false
        terminal.installColors(T.ansi.map { value in
            SwiftTerm.Color(
                red8: UInt16((value >> 16) & 0xff), green8: UInt16((value >> 8) & 0xff), blue8: UInt16(value & 0xff))
        })
    }

    /// Shows `bytes`: only the new part if they continue what was shown, all
    /// of them after a reset if they do not.
    func set(bytes: Data) {
        if !bytes.starts(with: wanted) {
            if fedOfWanted > 0 {
                terminal.resetToInitialState()
                resets += 1
                fedOfWanted = 0
            }
        }
        wanted = bytes
        feedWhatIsNew()
    }

    /// Gives the terminal its frame, and feeds what waits.
    func fit(to bounds: CGRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        terminal.frame = bounds
        hasSize = true
        feedWhatIsNew()
    }

    private func feedWhatIsNew() {
        guard hasSize, fedOfWanted < wanted.count else { return }
        let new = Array(wanted.dropFirst(fedOfWanted))
        fedOfWanted = wanted.count
        bytesFed += new.count
        terminal.feed(byteArray: ArraySlice(new))
        // SwiftTerm draws from a snapshot that only a frame tick refreshes,
        // and a view with no window has no frame tick. Assigning the policy
        // runs the same refresh at once.
        terminal.bidiHostPolicy = terminal.bidiHostPolicy
        #if os(macOS)
        terminal.needsDisplay = true
        #else
        terminal.setNeedsDisplay()
        #endif
    }

    /// The text that the terminal holds, for the tests.
    var text: String { String(decoding: terminal.getBufferAsData(), as: UTF8.self) }
}

// MARK: The terminal of a host (card A717)

#if canImport(UIKit)
private typealias PlatformView = UIView
#else
/// A view whose top is its top, so that the grid starts at the top left.
private final class PhoneFlippedView: NSView {
    override var isFlipped: Bool { true }
}
private typealias PlatformView = PhoneFlippedView
#endif

/// The SwiftTerm view of a live terminal: what the program asks of the
/// terminal (a query) is answered by the host and never by the phone, so the
/// terminal's own answers are dropped here.
@MainActor
private final class PhoneLiveSwiftTermView: TerminalView {
    #if canImport(UIKit)
    override var canBecomeFirstResponder: Bool { false }
    #endif
    nonisolated override func send(source: Terminal, data: ArraySlice<UInt8>) {}
}

/// The delegate of a live terminal. A link goes to its terminal, which asks
/// the owner before it opens (`SafeLink.activate`); a clipboard write and a
/// title are ignored (CONTRACTS-7.md 9.4); nothing here sends a size, and
/// nothing is typed into the shell (the keys come from the screen).
@MainActor
private final class PhoneLiveDelegate: NSObject, TerminalViewDelegate {
    weak var owner: PhoneLiveTerminal?

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: TerminalView, title: String) { owner?.ignoredRequests += 1 }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func send(source: TerminalView, data: ArraySlice<UInt8>) {}
    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    func clipboardCopy(source: TerminalView, content: Data) { owner?.ignoredRequests += 1 }
    func clipboardRead(source: TerminalView) -> Data? { nil }
    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
        owner?.requestLink(request.link)
    }
}

/// The terminal object of a watched terminal on the phone: the SwiftTerm
/// view with its content, its grid (the size of the host, 11.3), its zoom and
/// its pan. It lives apart from the SwiftUI view: every view that shows this
/// terminal gets this one object.
///
/// The SwiftTerm view keeps one font for its whole life, and its frame is
/// exactly the grid of the host. A zoom, a rotation or the keyboard only
/// scale and move `content`, the view that holds it: SwiftTerm never gets
/// another font (a font change soft-resets the modes of the program) and
/// never another size from a view. Only a size of the host changes the grid,
/// through the frame, which does not reset the modes.
@MainActor
final class PhoneLiveTerminal: PhoneTerminalSink {
    /// The one SwiftTerm view.
    let terminal: TerminalView
    /// The view that a surface shows: it holds `terminal` at its own size and
    /// is scaled and placed in the room of the surface.
    fileprivate let content = PlatformView(frame: .zero)
    private let delegate = PhoneLiveDelegate()
    private(set) var cols = 80
    private(set) var rows = 24
    /// 1 is fit; at most `Limits.terminalZoomMax`.
    private(set) var zoom: CGFloat = 1
    /// The room that the view gives, in points: zero until it is laid out.
    private(set) var viewport = CGSize.zero
    /// Where the grid sits in the room when it is larger than the room;
    /// kept within it. The grid starts at the top left.
    private(set) var offset = CGPoint.zero
    private var leftover: CGFloat = 0
    /// Room kept on the left and the right of the viewport inside a surface
    /// that is wider than it (the Mac pictures, whose bars cover the whole
    /// width of the screen).
    var inset: CGFloat = 0
    /// Asked, with the link, before a link of the terminal opens.
    var onLink: (@MainActor (SafeLink) -> Void)?
    /// Opens a link that was confirmed.
    var opener: @MainActor (URL) -> Void = PhoneLiveTerminal.openURL
    /// How many clipboard writes and title changes of the program were ignored.
    var ignoredRequests = 0
    /// The terminal takes keys (the keyboard is up, or a hardware key goes
    /// to it): only then does its caret blink. A caret that blinks for
    /// nothing keeps the screen animating (card A718 round three).
    private(set) var takesKeys = false

    /// What VoiceOver reads of this terminal, and what a Simulator test
    /// reads: its size, then the end of its text (card A718 round three).
    var spoken: String {
        let text = String(decoding: terminal.getBufferAsData(), as: UTF8.self)
        return "\(cols) columns, \(rows) rows. " + String(text.suffix(2000))
    }

    func setTakesKeys(_ on: Bool) {
        takesKeys = on
        applyCaret()
    }

    /// The caret that was asked for last.
    private(set) var caretStyle: CursorStyle = .steadyBlock

    /// Set at once, and again through the parser (DECSCUSR) so that it also
    /// comes after what was fed before: a reset (RIS) gives back the
    /// default caret, which blinks. A view that has no feed yet drops the
    /// second; the first holds.
    private func applyCaret() {
        caretStyle = takesKeys ? .blinkBlock : .steadyBlock
        terminal.setCursorStyle(caretStyle)
        terminal.feed(text: takesKeys ? "\u{1b}[1 q" : "\u{1b}[2 q")
        #if canImport(UIKit)
        // The caret view of SwiftTerm blinks whenever it does not track the
        // focus of its own view, which never has it (the surface takes the
        // keys): so it tracks it, and stays still, unless this terminal
        // takes keys. It exists only once the view is in a window.
        terminal.caretViewTracksFocus = !takesKeys
        #endif
    }

    init() {
        terminal = PhoneLiveSwiftTermView(frame: .zero, font: PhoneTheme.terminalFont())
        terminal.terminalDelegate = delegate
        delegate.owner = self
        PhoneTerminalCore.style(terminal)
        terminal.changeScrollback(Limits.clientScrollbackLines)
        #if canImport(UIKit)
        terminal.isScrollEnabled = false
        terminal.inputAccessoryView = nil
        content.layer.anchorPoint = .zero
        #endif
        content.addSubview(terminal)
        applyGrid()
        applyCaret()
    }

    // MARK: PhoneTerminalSink

    func reset(cols: Int, rows: Int) {
        self.cols = max(1, cols)
        self.rows = max(1, rows)
        // The grid first, so that the old grid does not spill into the new
        // scrollback when the buffers are rebuilt. The reset follows, so
        // the modes are back to their start in any case.
        terminal.changeScrollback(Limits.clientScrollbackLines)
        applyGrid()
        if terminal.terminalDimensions != TerminalDimensions(cols: self.cols, rows: self.rows) {
            terminal.resize(cols: self.cols, rows: self.rows)
        }
        terminal.resetToInitialState()
        // A reset gives back the default caret, which blinks.
        applyCaret()
        terminal.feed(text: "\u{1b}[H")
        terminal.changeScrollback(Limits.clientScrollbackLines)
        refresh()
    }

    /// A new size of the host: the frame of the SwiftTerm view changes and
    /// SwiftTerm resizes its grid from it. That keeps the modes of the
    /// program (`resize(cols:rows:)` of the view would soft-reset them).
    func resize(cols: Int, rows: Int) {
        self.cols = max(1, cols)
        self.rows = max(1, rows)
        applyGrid()
        refresh()
    }

    func feed(_ bytes: Data) {
        // A NUL draws nothing and moves nothing.
        let cleaned = bytes.contains(0) ? bytes.filter { $0 != 0 } : bytes
        terminal.feed(byteArray: ArraySlice(cleaned))
        refresh()
    }

    var scrollbackLines: Int {
        guard let snapshot = terminal.terminalContentSnapshot(region: .all, buffer: .active) else { return 0 }
        return max(0, snapshot.rows.count - snapshot.dimensions.rows)
    }

    // MARK: Modes of the program, as the terminal has them

    /// True while the program wants `ESC O A` for the arrows.
    var applicationCursorKeys: Bool { terminal.terminalInputStateSnapshot()?.applicationCursor ?? false }
    /// True while the program asked for bracketed paste.
    var bracketedPaste: Bool { terminal.terminalInputStateSnapshot()?.bracketedPasteMode ?? false }

    // MARK: Layout, zoom and pan

    /// The view has `viewport` points. Only the scale and the place change.
    /// When the room is shorter (the keyboard shows), the grid moves so that
    /// the row of the cursor is in view; nothing is resized.
    func layout(viewport: CGSize) {
        let shorter = viewport.height < self.viewport.height
        self.viewport = viewport
        applyGrid()
        if shorter { keepCursorInView() }
        place()
    }

    /// A zoom that was chosen (`PhoneTerminalModel.zoom` keeps it within its
    /// bounds); `anchor` is the point of the view that stays where it is.
    func setZoom(_ scale: CGFloat, around anchor: CGPoint? = nil) {
        let next = PhoneTerminalModel.zoom(scale)
        guard next != zoom else { return }
        if let anchor {
            let ratio = next / zoom
            let origin = placed
            offset = CGPoint(x: anchor.x - (anchor.x - origin.x) * ratio, y: anchor.y - (anchor.y - origin.y) * ratio)
        }
        zoom = next
        place()
    }

    /// A double tap: zoom 1, the grid at its start.
    func resetZoom() {
        zoom = 1
        offset = .zero
        place()
    }

    /// A drag of `delta` points: moves the grid where it is larger than the
    /// room; where it is not, a vertical drag scrolls the lines above the screen.
    func pan(_ delta: CGSize) {
        let size = contentSize
        var next = placed
        if size.width > viewport.width + 0.5 { next.x += delta.width }
        if size.height > viewport.height + 0.5 {
            next.y += delta.height
        } else {
            leftover += delta.height
            let line = max(1, cell.height * scale)
            let lines = Int((leftover / line).rounded(.towardZero))
            if lines != 0 {
                leftover -= CGFloat(lines) * line
                if lines > 0 { terminal.scrollUp(lines: lines) } else { terminal.scrollDown(lines: -lines) }
            }
        }
        offset = next
        place()
    }

    /// The factor that draws the grid: its width fills the view (11.3), times
    /// the zoom. The font of the terminal is never touched.
    var scale: CGFloat {
        guard viewport.width > 1 else { return 1 }
        return viewport.width / (cell.width * CGFloat(cols)) * zoom
    }

    /// The size of the grid in points, as it is drawn.
    var contentSize: CGSize {
        CGSize(width: cell.width * CGFloat(cols) * scale, height: cell.height * CGFloat(rows) * scale)
    }

    /// Where the grid sits in the room.
    var placed: CGPoint {
        Self.origin(offset: offset, content: contentSize, viewport: viewport)
    }

    /// The origin of a grid of `content` points in a room of `viewport`
    /// points: kept inside it, and at the top and left when it is smaller.
    static func origin(offset: CGPoint, content: CGSize, viewport: CGSize) -> CGPoint {
        guard viewport.width > 1, viewport.height > 1 else { return .zero }
        func axis(_ value: CGFloat, _ content: CGFloat, _ room: CGFloat) -> CGFloat {
            content <= room ? 0 : min(0, max(room - content, value))
        }
        return CGPoint(x: axis(offset.x, content.width, viewport.width), y: axis(offset.y, content.height, viewport.height))
    }

    /// Moves the grid, when it is taller than the room, so that the row of
    /// the cursor shows whole.
    private func keepCursorInView() {
        guard contentSize.height > viewport.height else { return }
        let row = CGFloat(terminal.terminalStateSnapshot().cursor.row)
        let line = cell.height * scale
        var y = placed.y
        if row * line + y < 0 { y = -row * line }
        if (row + 1) * line + y > viewport.height { y = viewport.height - (row + 1) * line }
        offset.y = y
    }

    // MARK: Links

    /// The link of the terminal (OSC 8, or a plain address) as a `SafeLink`,
    /// or nil: any other link does nothing (9.4).
    static func link(_ text: String) -> SafeLink? {
        URL(string: text).flatMap { SafeLink($0) }
    }

    /// A tap on a link of the terminal. The terminal does not tell the text
    /// that the owner read, so the target is always shown first
    /// (`SafeLink.activate` with no shown text): `onLink` asks the owner, and
    /// only the answer opens it. With nobody to ask, it does not open.
    func requestLink(_ text: String) {
        guard let safe = Self.link(text) else { return }
        safe.activate(shown: "", open: { _ in }, confirm: { onLink?($0) })
    }

    static func openURL(_ url: URL) {
        #if canImport(UIKit)
        UIApplication.shared.open(url)
        #else
        NSWorkspace.shared.open(url)
        #endif
    }

    // MARK: The grid

    /// One cell in points, as SwiftTerm measured it for its font.
    private var cell: CGSize {
        let size = terminal.getOptimalFrameSize()
        let dims = terminal.terminalDimensions
        guard dims.cols > 0, dims.rows > 0 else { return CGSize(width: 1, height: 1) }
        return CGSize(width: size.width / CGFloat(dims.cols), height: size.height / CGFloat(dims.rows))
    }

    /// The frame of the SwiftTerm view is the grid of the host, with half a
    /// cell more so that no rounding takes a column or a row away.
    private func applyGrid() {
        let one = cell
        let grid = CGSize(width: one.width * (CGFloat(cols) + 0.5), height: one.height * (CGFloat(rows) + 0.5))
        if terminal.frame.size != grid || terminal.frame.origin != .zero {
            terminal.frame = CGRect(origin: .zero, size: grid)
            #if canImport(UIKit)
            terminal.layoutIfNeeded()
            #endif
        }
        place()
    }

    /// Scales and places `content`. On the phone the layer is scaled and its
    /// resolution follows the scale, so that the text stays sharp.
    func place() {
        let s = scale
        let origin = placed
        // The grid only: the half cell of slack under and beside it is cut off.
        let one = cell
        let native = CGSize(width: one.width * CGFloat(cols), height: one.height * CGFloat(rows))
        content.clipsToBounds = true
        #if canImport(UIKit)
        content.bounds = CGRect(origin: .zero, size: native)
        content.layer.position = origin
        content.transform = CGAffineTransform(scaleX: s, y: s)
        #else
        content.frame = CGRect(origin: CGPoint(x: origin.x + inset, y: origin.y), size: CGSize(width: native.width * s, height: native.height * s))
        content.bounds = CGRect(origin: .zero, size: native)
        #endif
    }

    /// The pinch ended: the resolution of the text follows the scale.
    func settleSharpness() {
        #if canImport(UIKit)
        let screen = max(1, terminal.traitCollection.displayScale)
        terminal.contentScaleFactor = min(6, screen * max(1, scale))
        #endif
    }

    /// SwiftTerm draws from a snapshot that only a frame tick refreshes, and
    /// a view with no window has no frame tick. Assigning the policy runs the
    /// same refresh at once.
    private func refresh() {
        terminal.bidiHostPolicy = terminal.bidiHostPolicy
        #if os(macOS)
        terminal.needsDisplay = true
        #else
        terminal.setNeedsDisplay()
        #endif
    }
}

/// What the live view tells its screen: its size, what was typed, the keyboard.
struct PhoneLiveHooks {
    var viewSize: @MainActor (CGSize) -> Void
    var typed: @MainActor (String) -> Void
    var deleted: @MainActor () -> Void
    var keyboard: @MainActor (Bool) -> Void
    /// Bytes that go to the terminal as they are: a paste, a hardware key.
    var bytes: @MainActor (Data) -> Void = { _ in }
    /// A link of the terminal that the owner must confirm.
    var link: @MainActor (SafeLink) -> Void = { _ in }
}

#if canImport(UIKit)

/// The terminal on the phone. In this card typed text goes nowhere, so the
/// terminal never takes the keyboard.
private final class PhoneTouchTerminalView: TerminalView {
    override var canBecomeFirstResponder: Bool { false }
}

@MainActor
final class PhoneTerminalSurface: UIView, UIKeyInput, UIGestureRecognizerDelegate, @preconcurrency UIEditMenuInteractionDelegate {
    private let core: PhoneTerminalCore?
    private(set) var live: PhoneLiveTerminal?
    var hooks: PhoneLiveHooks? { didSet { live?.onLink = { [weak self] in self?.hooks?.link($0) } } }
    private var startZoom: CGFloat = 1
    private var reported = CGSize.zero
    private lazy var menu = UIEditMenuInteraction(delegate: self)

    init(bytes: Data) {
        core = PhoneTerminalCore(bytes: bytes)
        live = nil
        super.init(frame: .zero)
        backgroundColor = UIColor(PhoneTheme.Terminal.background)
        if let core { addSubview(core.terminal) }
    }

    /// The surface of a terminal of a host: the terminal object, in this view.
    init(live: PhoneLiveTerminal) {
        core = nil
        self.live = nil
        super.init(frame: .zero)
        backgroundColor = UIColor(PhoneTheme.Terminal.background)
        clipsToBounds = true
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: self, action: #selector(tapped))
        single.require(toFail: double)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.maximumNumberOfTouches = 1
        let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
        for gesture in [pinch, double, single, pan, press] {
            gesture.delegate = self
            addGestureRecognizer(gesture)
        }
        addInteraction(menu)
        show(live)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// Shows `terminal`: the one that the model watches now. When it is
    /// another one (a tab was chosen, or the record was paired again), the
    /// old one leaves this view and the new one takes its place.
    func show(_ terminal: PhoneLiveTerminal) {
        guard live !== terminal else { return }
        live?.content.removeFromSuperview()
        live?.onLink = nil
        live?.setTakesKeys(false)
        live = terminal
        terminal.onLink = { [weak self] in self?.hooks?.link($0) }
        addSubview(terminal.content)
        // In the window first: SwiftTerm makes its caret there, from the style.
        terminal.setTakesKeys(isFirstResponder)
        // SwiftTerm's own long press, double tap, triple tap, drag and pinch
        // are off: each gesture has one owner, this view. Its single tap
        // stays: it finds the link under the finger.
        for gesture in terminal.terminal.gestureRecognizers ?? [] {
            let taps = (gesture as? UITapGestureRecognizer)?.numberOfTapsRequired ?? 1
            if gesture is UILongPressGestureRecognizer || gesture is UIPinchGestureRecognizer || taps > 1
                || (gesture is UIPanGestureRecognizer && gesture !== terminal.terminal.panGestureRecognizer)
            {
                gesture.isEnabled = false
            }
        }
        terminal.layout(viewport: bounds.size)
        setNeedsLayout()
    }

    func set(bytes: Data) { core?.set(bytes: bytes) }
    var bytesFed: Int { core?.bytesFed ?? 0 }
    var resets: Int { core?.resets ?? 0 }
    var text: String { core?.text ?? "" }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // SwiftTerm makes its caret when it gets a window, from the style.
        if window != nil { live?.setTakesKeys(isFirstResponder) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let live {
            live.layout(viewport: bounds.size)
            live.settleSharpness()
            // The caret of SwiftTerm is made at its first layout in a window.
            if !live.takesKeys { live.terminal.caretViewTracksFocus = true }
            // Not from inside the layout: the screen writes state in answer.
            if reported != bounds.size {
                reported = bounds.size
                let size = bounds.size
                Task { @MainActor [weak self] in self?.hooks?.viewSize(size) }
            }
        } else {
            core?.fit(to: bounds)
        }
    }

    // MARK: Gestures

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer is UITapGestureRecognizer && other is UITapGestureRecognizer
    }

    @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
        guard let live else { return }
        switch gesture.state {
        case .began:
            startZoom = live.zoom
        case .changed:
            live.setZoom(startZoom * gesture.scale, around: gesture.location(in: self))
        case .ended, .cancelled, .failed:
            live.setZoom(startZoom * gesture.scale, around: gesture.location(in: self))
            live.settleSharpness()
        default:
            break
        }
    }

    @objc private func doubleTapped() {
        live?.resetZoom()
        live?.settleSharpness()
    }

    @objc private func tapped() { hooks?.keyboard(true) }

    @objc private func panned(_ gesture: UIPanGestureRecognizer) {
        guard let live else { return }
        let move = gesture.translation(in: self)
        gesture.setTranslation(.zero, in: self)
        live.pan(CGSize(width: move.x, height: move.y))
    }

    @objc private func pressed(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, UIPasteboard.general.hasStrings else { return }
        menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: gesture.location(in: self)))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        UIMenu(children: [UIAction(title: "Paste") { [weak self] _ in self?.pasteFromBoard() }])
    }

    /// The text of the pasteboard, as a paste: bracketed when the program asked.
    private func pasteFromBoard() {
        guard let live, let text = UIPasteboard.general.string, !text.isEmpty else { return }
        hooks?.bytes(PhoneTerminalModel.pasted(text, bracketed: live.bracketedPaste))
    }

    // MARK: Typing

    override var accessibilityValue: String? {
        get { live?.spoken }
        set {}
    }

    override var canBecomeFirstResponder: Bool { live != nil }
    var hasText: Bool { true }
    func insertText(_ text: String) { hooks?.typed(text) }
    func deleteBackward() { hooks?.deleted() }
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var keyboardType: UIKeyboardType = .asciiCapable

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { live?.setTakesKeys(true) }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            live?.setTakesKeys(false)
            hooks?.keyboard(false)
        }
        return resigned
    }

    // MARK: A hardware keyboard

    private static let chords = Array("abcdefghijklmnopqrstuvwxyz[\\]^_").map(String.init)

    override var keyCommands: [UIKeyCommand]? {
        guard live != nil else { return nil }
        let keys: [String] = [
            UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow,
            UIKeyCommand.inputEscape, "\t",
        ]
        var commands = keys.map { UIKeyCommand(input: $0, modifierFlags: [], action: #selector(hardwareKey(_:))) }
        commands += Self.chords.map { UIKeyCommand(input: $0, modifierFlags: .control, action: #selector(hardwareChord(_:))) }
        commands.append(UIKeyCommand(input: "v", modifierFlags: .command, action: #selector(hardwarePaste)))
        for command in commands { command.wantsPriorityOverSystemBehavior = true }
        return commands
    }

    @objc private func hardwareKey(_ command: UIKeyCommand) {
        guard let live, let input = command.input else { return }
        let key: PhoneKey? = switch input {
        case UIKeyCommand.inputUpArrow: .up
        case UIKeyCommand.inputDownArrow: .down
        case UIKeyCommand.inputLeftArrow: .left
        case UIKeyCommand.inputRightArrow: .right
        case UIKeyCommand.inputEscape: .esc
        case "\t": .tab
        default: nil
        }
        if let key { hooks?.bytes(PhoneTerminalModel.bytes(for: key, cursorKeys: live.applicationCursorKeys)) }
    }

    @objc private func hardwareChord(_ command: UIKeyCommand) {
        guard let input = command.input else { return }
        hooks?.bytes(PhoneTerminalModel.typed(input, ctrl: true))
    }

    @objc private func hardwarePaste() { pasteFromBoard() }
}

struct PhoneTerminalView: UIViewRepresentable {
    /// The bytes of the session so far. A longer value that starts with the
    /// old one adds the new part; any other value starts the terminal anew.
    var bytes: Data

    func makeUIView(context: Context) -> PhoneTerminalSurface { PhoneTerminalSurface(bytes: bytes) }
    func updateUIView(_ view: PhoneTerminalSurface, context: Context) { view.set(bytes: bytes) }
}

/// The terminal object of a host in a view of its own (card A717).
struct PhoneLiveTerminalView: UIViewRepresentable {
    var terminal: PhoneLiveTerminal
    var keyboardUp: Bool
    var hooks: PhoneLiveHooks

    func makeUIView(context: Context) -> PhoneTerminalSurface {
        let view = PhoneTerminalSurface(live: terminal)
        view.hooks = hooks
        return view
    }

    /// The view takes the room it is given: the size of the grid inside is
    /// never the size that the layout asks for.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PhoneTerminalSurface, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 1, height: proposal.height ?? 1)
    }

    func updateUIView(_ view: PhoneTerminalSurface, context: Context) {
        view.hooks = hooks
        view.show(terminal)
        if keyboardUp, !view.isFirstResponder {
            _ = view.becomeFirstResponder()
        } else if !keyboardUp, view.isFirstResponder {
            _ = view.resignFirstResponder()
        }
    }
}

#elseif os(macOS)

/// The bars that lie over the top of the terminal, as a picture. The picture
/// tool of the phone draws a terminal view over everything under it, so on
/// the Mac the bars are drawn by this view, above the terminal inside the
/// same surface.
private final class PhoneBarsImageView: NSView {
    var image: NSImage?
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        image?.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

@MainActor
final class PhoneTerminalSurface: NSView {
    private let core: PhoneTerminalCore?
    private(set) var live: PhoneLiveTerminal?
    var hooks: PhoneLiveHooks? { didSet { live?.onLink = { [weak self] in self?.hooks?.link($0) } } }
    /// The bars over the top, and the text size they are drawn at.
    var bars: AnyView? { didSet { needsLayout = true } }
    var setting: DynamicTypeSize = .large
    /// The room kept on each side of the grid.
    var inset: CGFloat = 0
    private let barsView = PhoneBarsImageView()
    private var reported = CGSize.zero

    init(bytes: Data) {
        core = PhoneTerminalCore(bytes: bytes)
        live = nil
        super.init(frame: .zero)
        if let core { addSubview(core.terminal) }
    }

    /// The surface of a terminal of a host: the terminal object, in this view.
    init(live: PhoneLiveTerminal) {
        core = nil
        self.live = nil
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(barsView)
        show(live)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// Shows `terminal`: the one that the model watches now (see the phone).
    func show(_ terminal: PhoneLiveTerminal) {
        guard live !== terminal else { return }
        live?.content.removeFromSuperview()
        live?.onLink = nil
        live?.setTakesKeys(false)
        live = terminal
        terminal.setTakesKeys(false)
        terminal.onLink = { [weak self] in self?.hooks?.link($0) }
        addSubview(terminal.content, positioned: .below, relativeTo: barsView)
        terminal.layout(viewport: bounds.size)
        needsLayout = true
    }

    func set(bytes: Data) { core?.set(bytes: bytes) }
    var bytesFed: Int { core?.bytesFed ?? 0 }
    var resets: Int { core?.resets ?? 0 }
    var text: String { core?.text ?? "" }

    /// The top of the grid is the top of the view, as on the phone.
    override var isFlipped: Bool { live != nil }

    override func layout() {
        super.layout()
        guard let live else {
            core?.fit(to: bounds)
            return
        }
        live.inset = inset
        let room = CGSize(width: max(0, bounds.width - 2 * inset), height: bounds.height)
        live.layout(viewport: room)
        // The picture draws no scroller and no progress bar.
        for view in live.terminal.subviews {
            let name = String(describing: type(of: view))
            if name.contains("Scroller") || name.contains("Progress") { view.isHidden = true }
        }
        drawBars()
        if reported != room {
            reported = room
            Task { @MainActor [weak self] in self?.hooks?.viewSize(room) }
        }
    }

    private func drawBars() {
        guard let bars, bounds.width > 1 else {
            barsView.image = nil
            barsView.frame = .zero
            return
        }
        let renderer = ImageRenderer(
            content: bars.frame(width: bounds.width).fixedSize(horizontal: false, vertical: true)
                .environment(\.dynamicTypeSize, setting).environment(\.colorScheme, .dark))
        renderer.scale = PhoneSnapshot.scale
        let image = renderer.nsImage
        barsView.image = image
        barsView.frame = CGRect(origin: .zero, size: image?.size ?? .zero)
        barsView.needsDisplay = true
    }

    /// The block cursor of SwiftTerm. It is a layer of its own, which a
    /// bitmap capture of the view does not compose, so the picture draws it.
    var cursorView: NSView? {
        (core?.terminal ?? live?.terminal)?.subviews.first { String(describing: type(of: $0)).contains("CaretView") }
    }

    // A bitmap capture composes no layer, so the surface paints the black
    // itself and the text of the terminal sits on it.
    override func draw(_ dirtyRect: NSRect) {
        NSColor(PhoneTheme.Terminal.background).setFill()
        bounds.fill()
        super.draw(dirtyRect)
    }
}

struct PhoneTerminalView: NSViewRepresentable {
    /// The bytes of the session so far. A longer value that starts with the
    /// old one adds the new part; any other value starts the terminal anew.
    var bytes: Data

    func makeNSView(context: Context) -> PhoneTerminalSurface { PhoneTerminalSurface(bytes: bytes) }
    func updateNSView(_ view: PhoneTerminalSurface, context: Context) { view.set(bytes: bytes) }
}

/// The terminal object of a host in a view of its own (card A717).
struct PhoneLiveTerminalView: NSViewRepresentable {
    var terminal: PhoneLiveTerminal
    var keyboardUp: Bool
    var hooks: PhoneLiveHooks
    /// The bars over the top (the picture draws them in the surface).
    var bars: AnyView? = nil
    var setting: DynamicTypeSize = .large
    var inset: CGFloat = 0

    func makeNSView(context: Context) -> PhoneTerminalSurface {
        let view = PhoneTerminalSurface(live: terminal)
        view.hooks = hooks
        return view
    }

    /// The view takes the room it is given: the size of the grid inside is
    /// never the size that the layout asks for.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PhoneTerminalSurface, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 1, height: proposal.height ?? 1)
    }

    func updateNSView(_ view: PhoneTerminalSurface, context: Context) {
        view.hooks = hooks
        view.setting = setting
        view.inset = inset
        view.bars = bars
        view.show(terminal)
    }
}

#endif
