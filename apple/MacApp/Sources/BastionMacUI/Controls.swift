import AppKit

// Card A2, kept by card A920. The small pieces that the views of the chat,
// the review, the work and the tools draw with: a flipped view, a label,
// the size of a text, a line, and the base button with no title and no
// border. Design 15's shell made them first (`ShellControls.swift`, gone
// with that shell); every one takes its numbers from `Theme`.

/// A view whose y grows from the top, as the sheet reads.
@MainActor
class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// A text field with the font and the color of the sheet.
@MainActor
func shellLabel(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = font
    field.textColor = color
    field.lineBreakMode = .byTruncatingTail
    field.maximumNumberOfLines = 1
    return field
}

/// The size of `string` in `font`, rounded up as the sheet rounds text.
@MainActor
func shellTextSize(_ string: String, font: NSFont) -> NSSize {
    let size = (string as NSString).size(withAttributes: [.font: font])
    return NSSize(width: ceil(size.width), height: ceil(size.height))
}

/// The size that `field` needs for its own text and font. The cell adds its
/// insets, so this is the width at which the field stops showing "…".
@MainActor
func fittedSize(_ field: NSTextField) -> NSSize {
    if let cell = field.cell {
        let size = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: 10_000, height: 100))
        return NSSize(width: ceil(size.width), height: ceil(size.height))
    }
    return shellTextSize(field.stringValue, font: field.font ?? Theme.Font.ui(Theme.Metric.headerMetaSize))
}

/// A 1-point line in the color of the sheet.
@MainActor
func shellLine() -> NSView {
    let view = NSView()
    view.wantsLayer = true
    view.layer?.backgroundColor = Theme.Color.line.cgColor
    return view
}

/// A view with no title and no border that reports a click. A click never
/// changes `state`: the owner sets it from the model.
@MainActor
class ShellButton: NSButton {
    var onClick: (@MainActor () -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
        wantsLayer = true
        focusRingType = .none
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ShellButton is made in code")
    }

    override var isFlipped: Bool { true }

    /// A subview never takes the click: the button does.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    /// Puts an SF Symbol of `size` on the button, tinted with `color`.
    func setSymbol(_ name: String, size: CGFloat, color: NSColor) {
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
        image?.isTemplate = true
        self.image = image
        imagePosition = .imageOnly
        imageScaling = .scaleProportionallyDown
        contentTintColor = color
    }

    @objc private func fire() {
        onClick?()
    }
}

/// A button that only shows an SF Symbol.
@MainActor
final class IconButton: ShellButton {
    func configure(symbol: String, size: CGFloat, color: NSColor) {
        setSymbol(symbol, size: size, color: color)
    }
}

/// A button at the foot of a sheet (a blocked chat, the archive, the
/// delete, the pull request, the account): no border, a pill of
/// `Theme.Sheet.buttonRadius`, its word in `Theme.Sheet.buttonSize`
/// medium. The main button has `text` behind and its word in `bg`; one
/// that destroys has `del` behind and its word in `bg`; off, both are
/// `raised` and `mute`. Else `raised` behind and `text` (`mute` when off).
/// It reports a press through `onPress` and never changes `isEnabled`
/// itself: the owner does, with `show`.
@MainActor
final class SheetFootButton: NSButton {
    enum Style { case main, destructive, normal }

    var onPress: (@MainActor () -> Void)?
    /// The click count of the mouse-down of the press that runs now; 1 for
    /// a press by a key or by accessibility, which has no mouse-down.
    private(set) var pressClickCount = 1

    init() {
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = Theme.Sheet.buttonRadius
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SheetFootButton is made in code")
    }

    override var isFlipped: Bool { true }

    func show(title: String, style: Style, enabled: Bool) {
        self.title = title
        isEnabled = enabled
        let background: NSColor
        let foreground: NSColor
        switch style {
        case .main:
            background = enabled ? Theme.Color.text : Theme.Color.raised
            foreground = enabled ? Theme.Color.bg : Theme.Color.mute
        case .destructive:
            background = enabled ? Theme.Color.del : Theme.Color.raised
            foreground = enabled ? Theme.Color.bg : Theme.Color.mute
        case .normal:
            background = Theme.Color.raised
            foreground = enabled ? Theme.Color.text : Theme.Color.mute
        }
        layer?.backgroundColor = background.cgColor
        attributedTitle = NSAttributedString(
            string: title, attributes: [.font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium), .foregroundColor: foreground])
    }

    override func mouseDown(with event: NSEvent) {
        // The button tracks the click and sends its action in here.
        pressClickCount = event.clickCount
        defer { pressClickCount = 1 }
        super.mouseDown(with: event)
    }

    @objc private func fire() {
        onPress?()
    }
}
