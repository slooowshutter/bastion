import AppKit
import PitwallKit

// Card A1301. The small parts of the `.env` view, in the web's look (v11-env.tsx): its Lucide glyphs, its icon
// buttons, the line number, the switches (`Segmented`), a field of the draft and the text button "Add". Every
// value is in `EnvLook`. Each view is flipped, as the web lays out.

/// Lucide's glyphs of the view, on its grid of 24, in a flipped view.
enum EnvGlyph {
    case plus, close, search, copy, check

    @MainActor
    func draw(in box: CGRect, size: CGFloat, stroke: CGFloat, color: NSColor) {
        let scale = size / 24
        let origin = CGPoint(x: box.midX - size / 2, y: box.midY - size / 2)
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * scale, y: origin.y + y * scale) }
        let path = NSBezierPath()
        switch self {
        case .plus:
            path.move(to: at(5, 12))
            path.line(to: at(19, 12))
            path.move(to: at(12, 5))
            path.line(to: at(12, 19))
        case .close:
            path.move(to: at(18, 6))
            path.line(to: at(6, 18))
            path.move(to: at(6, 6))
            path.line(to: at(18, 18))
        case .search:
            path.appendOval(in: CGRect(origin: at(3, 3), size: CGSize(width: 16 * scale, height: 16 * scale)))
            path.move(to: at(21, 21))
            path.line(to: at(16.66, 16.66))
        case .copy:
            // `rect x=8 y=8 width=14 height=14 rx=2`, and `M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2`.
            path.appendRoundedRect(CGRect(origin: at(8, 8), size: CGSize(width: 14 * scale, height: 14 * scale)), xRadius: 2 * scale, yRadius: 2 * scale)
            path.move(to: at(4, 16))
            path.curve(to: at(2, 14), controlPoint1: at(2.9, 16), controlPoint2: at(2, 15.1))
            path.line(to: at(2, 4))
            path.curve(to: at(4, 2), controlPoint1: at(2, 2.9), controlPoint2: at(2.9, 2))
            path.line(to: at(14, 2))
            path.curve(to: at(16, 4), controlPoint1: at(15.1, 2), controlPoint2: at(16, 2.9))
        case .check:
            path.move(to: at(20, 6))
            path.line(to: at(9, 17))
            path.line(to: at(4, 12))
        }
        path.lineWidth = stroke * scale
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }
}

/// A one-line text drawn in a flipped view, its letters in the middle of `rect`, cut to its width with the web's
/// fade (`fade`) or with "…". Returns the width it took.
@MainActor
@discardableResult
func envDraw(_ text: NSAttributedString, in rect: CGRect, fade: Bool = false, alignRight: Bool = false) -> CGFloat {
    guard text.length > 0, rect.width > 0 else { return 0 }
    let line = CTLineCreateWithAttributedString(text)
    let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    let font = (text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont) ?? EnvLook.code
    guard let context = NSGraphicsContext.current?.cgContext else { return 0 }
    var drawn = line
    if width > rect.width, !fade {
        let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: text.attributes(at: 0, effectiveRange: nil)))
        drawn = CTLineCreateTruncatedLine(line, Double(rect.width), .end, ellipsis) ?? line
    }
    let shown = min(width, rect.width)
    let x = alignRight ? rect.maxX - shown : rect.minX
    context.saveGState()
    // Cut at the sides only: a letter's descent may pass the line.
    context.clip(to: rect.insetBy(dx: 0, dy: -rect.height))
    if fade, width > rect.width {
        // `mask-image: linear-gradient(to right, #000 calc(100% - 28px), transparent)`.
        context.beginTransparencyLayer(auxiliaryInfo: nil)
    }
    context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    context.textPosition = CGPoint(x: x, y: (rect.midY - (font.ascender - font.descender) / 2).rounded() + font.ascender)
    CTLineDraw(drawn, context)
    if fade, width > rect.width {
        let start = max(rect.minX, rect.maxX - EnvLook.fade)
        if let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
            colors: [NSColor(white: 0, alpha: 0).cgColor, NSColor(white: 0, alpha: 1).cgColor] as CFArray, locations: [0, 1])
        {
            context.setBlendMode(.destinationOut)
            context.drawLinearGradient(gradient, start: CGPoint(x: start, y: 0), end: CGPoint(x: rect.maxX, y: 0), options: [.drawsAfterEndLocation])
        }
        context.endTransparencyLayer()
    }
    context.restoreGState()
    return shown
}

/// The width of a one-line text.
func envWidth(_ text: NSAttributedString) -> CGFloat {
    ceil(CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text), nil, nil, nil)))
}

/// `AddButton` and the other icon buttons of the view: a glyph in `mute`, `text` and `press` under the pointer.
@MainActor
final class EnvIconButton: HoverControl {
    var glyph: EnvGlyph {
        didSet { needsDisplay = true }
    }
    var iconSize: CGFloat
    var stroke: CGFloat
    /// The glyph's color when the pointer is away (`mute`, or `text` for "Copied").
    var color: (@MainActor () -> NSColor)?

    init(glyph: EnvGlyph, iconSize: CGFloat, stroke: CGFloat, label: String) {
        self.glyph = glyph
        self.iconSize = iconSize
        self.stroke = stroke
        super.init()
        setAccessibilityLabel(label)
        toolTip = label
    }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered {
            EnvLook.press.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: EnvLook.buttonRadius, yRadius: EnvLook.buttonRadius).fill()
        }
        glyph.draw(in: bounds, size: iconSize, stroke: stroke, color: isHovered ? EnvLook.text : color?() ?? EnvLook.mute)
    }
}

/// The line number of a row (`Row`, 425 to 433): the code font at 11.5 in `faint`, at the right of its column;
/// `text` on `press` under the pointer.
@MainActor
final class EnvLineButton: HoverControl {
    var number = "" {
        didSet { needsDisplay = true }
    }

    var wantedWidth: CGFloat {
        envWidth(NSAttributedString(string: number, attributes: [.font: EnvLook.number])) + 2 * EnvLook.numberPaddingX
    }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered {
            EnvLook.press.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: EnvLook.buttonRadius, yRadius: EnvLook.buttonRadius).fill()
        }
        let text = NSAttributedString(string: number, attributes: [.font: EnvLook.number, .foregroundColor: isHovered ? EnvLook.text : EnvLook.faint])
        envDraw(text, in: bounds.insetBy(dx: EnvLook.numberPaddingX, dy: 0), alignRight: true)
    }
}

/// The web's `Segmented` (45 to 66): two words on `tint` in a ring of `line`, the one that is on on `press` in
/// `text`, with a light shadow; the other in `mute`, `text` under the pointer. A click sends the id of its segment.
@MainActor
final class EnvSegmented: NSView {
    var onChange: (@MainActor (String) -> Void)?
    private(set) var value: String
    private var segments: [(id: String, button: Segment)] = []

    init(label: String, value: String, options: [(id: String, name: String, identifier: String)]) {
        self.value = value
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel(label)
        for option in options {
            let button = Segment(title: option.name)
            button.identifier = NSUserInterfaceItemIdentifier(option.identifier)
            button.onPress = { [weak self] in self?.onChange?(option.id) }
            addSubview(button)
            segments.append((option.id, button))
        }
        select(value)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// Shows `id` as on. Sends nothing.
    func select(_ id: String) {
        value = id
        for (segment, button) in segments {
            button.isOn = segment == id
            button.setAccessibilityValue(segment == id)
        }
    }

    var wantedSize: NSSize {
        let width = segments.reduce(2 * EnvLook.segmentPadding) { $0 + $1.button.wantedWidth }
        return NSSize(width: width, height: EnvLook.segmentHeight + 2 * EnvLook.segmentPadding)
    }

    override func layout() {
        super.layout()
        var x = EnvLook.segmentPadding
        for (_, button) in segments {
            button.frame = NSRect(x: x, y: EnvLook.segmentPadding, width: button.wantedWidth, height: EnvLook.segmentHeight)
            x += button.wantedWidth
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: EnvLook.segmentRadius, yRadius: EnvLook.segmentRadius)
        EnvLook.tint.setFill()
        shape.fill()
        EnvLook.line.setStroke()
        shape.lineWidth = 1
        shape.stroke()
    }

    func applyColors() {
        needsDisplay = true
        for (_, button) in segments { button.needsDisplay = true }
    }

    /// One word of the switch.
    final class Segment: HoverControl {
        let word: String
        var isOn = false {
            didSet { needsDisplay = true }
        }

        init(title: String) {
            word = title
            super.init()
            setAccessibilityRole(.radioButton)
            setAccessibilityLabel(title)
        }

        private var wordFont: NSFont { Theme.Font.ui(EnvLook.segmentSize) }

        var wantedWidth: CGFloat {
            envWidth(NSAttributedString(string: word, attributes: [.font: wordFont])) + 2 * EnvLook.segmentPaddingX
        }

        override func draw(_ dirtyRect: NSRect) {
            if isOn {
                let shadow = NSShadow()
                shadow.shadowColor = EnvLook.segmentShadow
                shadow.shadowOffset = NSSize(width: 0, height: -1)
                shadow.shadowBlurRadius = 2
                NSGraphicsContext.saveGraphicsState()
                shadow.set()
                EnvLook.press.setFill()
                NSBezierPath(roundedRect: bounds, xRadius: EnvLook.segmentInnerRadius, yRadius: EnvLook.segmentInnerRadius).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            let color = isOn || isHovered ? EnvLook.text : EnvLook.mute
            let text = NSAttributedString(string: word, attributes: [.font: wordFont, .foregroundColor: color])
            let width = envWidth(text)
            envDraw(text, in: CGRect(x: (bounds.width - width) / 2, y: 0, width: width + 1, height: bounds.height))
        }
    }
}

/// "Add" of the draft (386 to 394): 12 in `text` on `press`, at 40 percent while it cannot add.
@MainActor
final class EnvTextButton: HoverControl {
    let word: String

    init(_ word: String) {
        self.word = word
        super.init()
        setAccessibilityLabel(word)
    }

    override var isEnabled: Bool {
        didSet { needsDisplay = true }
    }

    var wantedWidth: CGFloat {
        envWidth(NSAttributedString(string: word, attributes: [.font: Theme.Font.ui(EnvLook.segmentSize)])) + 2 * EnvLook.addPaddingX
    }

    override func draw(_ dirtyRect: NSRect) {
        let alpha = isEnabled ? 1 : EnvLook.addOffOpacity
        EnvLook.press.withAlphaComponent(EnvLook.press.alphaComponent * alpha).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: EnvLook.buttonRadius, yRadius: EnvLook.buttonRadius).fill()
        let text = NSAttributedString(
            string: word, attributes: [.font: Theme.Font.ui(EnvLook.segmentSize), .foregroundColor: EnvLook.text.withAlphaComponent(alpha)])
        let width = envWidth(text)
        envDraw(text, in: CGRect(x: (bounds.width - width) / 2, y: 0, width: width + 1, height: bounds.height))
    }
}

/// A text field of the view: the filter's and the draft's. It tells when it takes and gives back the keyboard
/// (for its ring), and gives Return and Escape to its owner.
@MainActor
final class EnvTextField: NSTextField, NSTextFieldDelegate {
    var onFocus: (@MainActor (Bool) -> Void)?
    var onChange: (@MainActor (String) -> Void)?
    var onReturn: (@MainActor () -> Void)?
    var onEscape: (@MainActor () -> Void)?

    init(placeholder: String, label: String, font: NSFont) {
        self.placeholder = placeholder
        super.init(frame: .zero)
        isBordered = false
        isBezeled = false
        drawsBackground = false
        isEditable = true
        isSelectable = true
        focusRingType = .none
        self.font = font
        cell?.usesSingleLineMode = true
        cell?.isScrollable = true
        lineBreakMode = .byClipping
        setAccessibilityLabel(label)
        delegate = self
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    var placeholder: String {
        didSet { applyColors() }
    }

    func applyColors() {
        textColor = EnvLook.text
        placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [.font: font ?? EnvLook.code, .foregroundColor: EnvLook.faint])
    }

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus?(true) }
        return took
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        onFocus?(false)
    }

    /// True while the keyboard types into this field.
    var hasKeyboard: Bool {
        guard let editor = window?.firstResponder as? NSTextView, editor.isFieldEditor else { return false }
        return editor.delegate === self
    }

    func controlTextDidChange(_ obj: Notification) {
        onChange?(stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)), let onReturn {
            onReturn()
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)), let onEscape {
            onEscape()
            return true
        }
        return false
    }

    /// Puts `text` in the field as the owner's program, not his typing: sends nothing.
    func setText(_ text: String) {
        guard text != stringValue else { return }
        if let editor = currentEditor() {
            let place = editor.selectedRange
            editor.string = text
            editor.selectedRange = NSRange(location: min(place.location, (text as NSString).length), length: 0)
        } else {
            stringValue = text
        }
    }
}

/// The ground of a field: `rounded-[6px]` on `surface` in a ring of `line`, the ring `focus` while it has the
/// keyboard (`.env-field`, 76 to 78), or the filter's `tint` and `rounded-[8px]`.
@MainActor
final class EnvFieldBox: NSView {
    var ground: @MainActor () -> NSColor = { EnvLook.surface }
    var radius = EnvLook.fieldRadius
    /// A key that cannot change (a missing key to set) shows as text: no ground, no ring.
    var bare = false {
        didSet { needsDisplay = true }
    }
    var focused = false {
        didSet { if focused != oldValue { needsDisplay = true } }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard !bare else { return }
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        ground().setFill()
        shape.fill()
        (focused ? EnvLook.focus : EnvLook.line).setStroke()
        shape.lineWidth = 1
        shape.stroke()
    }
}
