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
