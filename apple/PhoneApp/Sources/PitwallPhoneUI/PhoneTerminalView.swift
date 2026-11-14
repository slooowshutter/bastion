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
        let background = PhoneTheme.Color.bg
        let foreground = PhoneTheme.Color.body
        #if canImport(UIKit)
        terminal.nativeBackgroundColor = UIColor(background)
        terminal.nativeForegroundColor = UIColor(foreground)
        terminal.caretColor = UIColor(PhoneTheme.Color.text)
        terminal.backgroundColor = UIColor(background)
        terminal.showsVerticalScrollIndicator = false
        terminal.showsHorizontalScrollIndicator = false
        terminal.inputAccessoryView = nil
        #else
        terminal.nativeBackgroundColor = NSColor(background)
        terminal.nativeForegroundColor = NSColor(foreground)
        terminal.caretColor = NSColor(PhoneTheme.Color.text)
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

#if canImport(UIKit)

/// The terminal on the phone. In this card typed text goes nowhere, so the
/// terminal never takes the keyboard.
private final class PhoneTouchTerminalView: TerminalView {
    override var canBecomeFirstResponder: Bool { false }
}

@MainActor
final class PhoneTerminalSurface: UIView {
    private let core: PhoneTerminalCore

    init(bytes: Data) {
        core = PhoneTerminalCore(bytes: bytes)
        super.init(frame: .zero)
        backgroundColor = UIColor(PhoneTheme.Color.bg)
        addSubview(core.terminal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func set(bytes: Data) { core.set(bytes: bytes) }
    var bytesFed: Int { core.bytesFed }
    var resets: Int { core.resets }
    var text: String { core.text }

    override func layoutSubviews() {
        super.layoutSubviews()
        core.fit(to: bounds)
    }
}

struct PhoneTerminalView: UIViewRepresentable {
    /// The bytes of the session so far. A longer value that starts with the
    /// old one adds the new part; any other value starts the terminal anew.
    var bytes: Data

    func makeUIView(context: Context) -> PhoneTerminalSurface { PhoneTerminalSurface(bytes: bytes) }
    func updateUIView(_ view: PhoneTerminalSurface, context: Context) { view.set(bytes: bytes) }
}

#elseif os(macOS)

@MainActor
final class PhoneTerminalSurface: NSView {
    private let core: PhoneTerminalCore

    init(bytes: Data) {
        core = PhoneTerminalCore(bytes: bytes)
        super.init(frame: .zero)
        addSubview(core.terminal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func set(bytes: Data) { core.set(bytes: bytes) }
    var bytesFed: Int { core.bytesFed }
    var resets: Int { core.resets }
    var text: String { core.text }

    override func layout() {
        super.layout()
        core.fit(to: bounds)
    }

    /// The block cursor of SwiftTerm. It is a layer of its own, which a
    /// bitmap capture of the view does not compose, so the picture draws it.
    var cursorView: NSView? {
        core.terminal.subviews.first { String(describing: type(of: $0)).contains("CaretView") }
    }

    // A bitmap capture composes no layer, so the surface paints the black
    // itself and the text of the terminal sits on it.
    override func draw(_ dirtyRect: NSRect) {
        NSColor(PhoneTheme.Color.bg).setFill()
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

#endif
