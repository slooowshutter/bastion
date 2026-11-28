import AppKit
import PitwallKit

// Card A926. The parts of a dialog over the dock window: part 8's sheets
// (the move, the old copy, "Add a machine") drawn in the language of the
// web's Settings window (`SettingsDialog` and its `Heading`, `SettingRow`,
// `Button`, `Switch`, `TextField`, `Select` and `Bar`,
// testing-ui/app/variants/v11-palette.tsx), as the Mac's Settings window of
// card A906 speaks it. Every number is in `Theme.Dialog`. The web draws
// none of these sheets: what is ours is said where it is made.

/// A sheet drawn as a dialog: its overlay asks how high it is now
/// (`SheetOverlay(dialog:size:)`), so it grows with what it shows, up to
/// the height of its size.
@MainActor
protocol DialogSizing: AnyObject {
    /// The height that the dialog needs now.
    var dialogHeight: CGFloat { get }
}

/// The line glyphs of the dialogs: Lucide's, as the web draws them, on its
/// grid of 24 in a flipped view.
enum DialogGlyph {
    /// `x`: the close button of the header, and a check or a step that failed.
    case close
    /// `check`: a check that passed, a step that ended.
    case check
    /// `triangle-alert`: a check that is optional and was not found.
    case alert
    /// `minus`: a check that was not looked at.
    case minus
    /// `server`, `laptop`: a machine, and this Mac.
    case server, laptop
    case arrowRight, chevronRight, chevronDown, chevronsUpDown

    /// Draws the glyph `size` points wide in the middle of `box`, with
    /// Lucide's line of `DockMetrics.iconStroke` on its grid.
    @MainActor
    func draw(in box: CGRect, size: CGFloat, color: NSColor) {
        color.setStroke()
        line(in: box, size: size).stroke()
    }

    /// The line of the glyph `size` points wide in the middle of `box`, with
    /// its width, its round caps and joins.
    @MainActor
    private func line(in box: CGRect, size: CGFloat) -> NSBezierPath {
        let scale = size / 24
        let pen = Pen(origin: CGPoint(x: box.midX - size / 2, y: box.midY - size / 2), scale: scale)
        switch self {
        case .close:
            pen.move(18, 6)
            pen.line(6, 18)
            pen.move(6, 6)
            pen.line(18, 18)
        case .check:
            pen.move(20, 6)
            pen.line(9, 17)
            pen.line(4, 12)
        case .alert:
            // `m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3`, `M12 9v4`, `M12 17h.01`.
            pen.move(21.73, 18)
            pen.line(13.73, 4)
            pen.curve(to: (10.25, 4), (12.96, 2.67), (11.02, 2.67))
            pen.line(2.25, 18)
            pen.curve(to: (4, 21), (1.48, 19.33), (2.46, 21))
            pen.line(20, 21)
            pen.curve(to: (21.73, 18), (21.54, 21), (22.5, 19.33))
            pen.move(12, 9)
            pen.line(12, 13)
            pen.move(12, 17)
            pen.line(12.01, 17)
        case .minus:
            pen.move(5, 12)
            pen.line(19, 12)
        case .server:
            // Two racks, `rx 2`, each with its light.
            for top: CGFloat in [2, 14] {
                pen.move(4, top)
                pen.line(20, top)
                pen.arc(20, top + 2, 2, 2, from: 270, to: 360)
                pen.line(22, top + 6)
                pen.arc(20, top + 6, 2, 2, from: 0, to: 90)
                pen.line(4, top + 8)
                pen.arc(4, top + 6, 2, 2, from: 90, to: 180)
                pen.line(2, top + 2)
                pen.arc(4, top + 2, 2, 2, from: 180, to: 270)
                pen.move(6, top + 4)
                pen.line(6.01, top + 4)
            }
        case .laptop:
            // The screen `M18 5a2 2 0 0 1 2 2v8.5H4V7a2 2 0 0 1 2-2z`, then its foot.
            pen.move(6, 5)
            pen.line(18, 5)
            pen.arc(18, 7, 2, 2, from: 270, to: 360)
            pen.line(20, 15.5)
            pen.line(4, 15.5)
            pen.line(4, 7)
            pen.arc(6, 7, 2, 2, from: 180, to: 270)
            pen.move(4, 15.5)
            pen.line(2.3, 18.9)
            pen.curve(to: (3.2, 20.4), (2, 19.6), (2.5, 20.4))
            pen.line(20.8, 20.4)
            pen.curve(to: (21.7, 18.9), (21.5, 20.4), (22, 19.6))
            pen.line(20, 15.5)
        case .arrowRight:
            pen.move(5, 12)
            pen.line(19, 12)
            pen.move(12, 5)
            pen.line(19, 12)
            pen.line(12, 19)
        case .chevronRight:
            pen.move(9, 18)
            pen.line(15, 12)
            pen.line(9, 6)
        case .chevronDown:
            pen.move(6, 9)
            pen.line(12, 15)
            pen.line(18, 9)
        case .chevronsUpDown:
            pen.move(7, 15)
            pen.line(12, 20)
            pen.line(17, 15)
            pen.move(7, 9)
            pen.line(12, 4)
            pen.line(17, 9)
        }
        pen.path.lineWidth = DockMetrics.iconStroke * scale
        pen.path.lineCapStyle = .round
        pen.path.lineJoinStyle = .round
        return pen.path
    }

    /// The glyph as an image of `size` points, for an image view. AppKit
    /// may draw an image on any thread (card A935): its line and its color
    /// are made here, on the main actor, and the drawing handler only
    /// strokes these values, which do not change.
    @MainActor
    func image(size: CGFloat, color: NSColor) -> NSImage {
        let line = line(in: CGRect(x: 0, y: 0, width: size, height: size), size: size)
        // A `CGPath` made once and never changed: any thread may read it.
        nonisolated(unsafe) let shape = line.cgPath
        let width = line.lineWidth
        let ink = color.cgColor
        return NSImage(size: NSSize(width: size, height: size), flipped: true) { @Sendable _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            context.addPath(shape)
            context.setStrokeColor(ink)
            context.setLineWidth(width)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.strokePath()
            context.restoreGState()
            return true
        }
    }
}

/// Text of the dialogs: the theme's face at the web's sizes, with lines a
/// fixed height apart, as CSS draws a `line-height`.
@MainActor
enum DialogText {
    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        Theme.style.font(size, weight)
    }

    /// `text` in `font` and `color`, its lines `line` apart, the extra room
    /// half above and half under each line.
    static func attributed(_ text: String, font: NSFont, color: NSColor, line: CGFloat, breaks: NSLineBreakMode = .byWordWrapping) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = line
        style.maximumLineHeight = line
        style.lineBreakMode = breaks
        let natural = font.ascender - font.descender
        return NSAttributedString(
            string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style, .baselineOffset: max(0, (line - natural) / 2)])
    }

    /// A label of one line.
    static func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor, mono: Bool = false) -> NSTextField {
        let field = shellLabel(text, font: mono ? Theme.Font.mono(size) : font(size, weight), color: color)
        field.lineBreakMode = .byTruncatingTail
        return field
    }

    /// A label whose lines wrap at word ends and are `line` apart. Its text
    /// is set with `set(_:_:)`.
    static func wrapping(size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor, line: CGFloat, mono: Bool = false) -> DialogParagraph {
        let field = DialogParagraph(labelWithString: "")
        field.font = mono ? Theme.Font.mono(size) : font(size, weight)
        field.textColor = color
        field.line = line
        field.maximumNumberOfLines = 0
        field.lineBreakMode = .byWordWrapping
        field.usesSingleLineMode = false
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        return field
    }

    /// The height of `text` at `width`, in whole lines of `line`.
    static func height(_ text: NSAttributedString, width: CGFloat, line: CGFloat) -> CGFloat {
        guard width > 0, text.length > 0 else { return line }
        let rect = text.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading])
        return max(line, (ceil(rect.height) / line).rounded() * line)
    }
}

/// A paragraph of a dialog: its lines `line` apart, its height for a width.
@MainActor
final class DialogParagraph: NSTextField {
    var line: CGFloat = Theme.Dialog.textLine

    /// Shows `text` in the font and color of the label.
    func set(_ text: String, color: NSColor? = nil) {
        if let color { textColor = color }
        attributedStringValue = DialogText.attributed(
            text, font: font ?? DialogText.font(Theme.Dialog.textSize), color: textColor ?? Theme.Color.text, line: line)
    }

    /// The height of the text at `width`.
    func height(forWidth width: CGFloat) -> CGFloat {
        DialogText.height(attributedStringValue, width: width, line: line)
    }
}

/// The header of a dialog (1845): the title, the close button at the
/// right, and the line under them.
@MainActor
final class DialogHeader: FlippedView {
    let titleField = DialogText.label("", size: SettingsMetrics.titleFont, weight: .medium, color: Theme.Color.text)
    let closeButton = DialogCloseButton()
    private let line = shellLine()

    init(closeID: String) {
        super.init(frame: .zero)
        titleField.lineBreakMode = .byTruncatingMiddle
        closeButton.identifier = NSUserInterfaceItemIdentifier(closeID)
        addSubview(titleField)
        addSubview(closeButton)
        addSubview(line)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DialogHeader is made in code")
    }

    override func layout() {
        super.layout()
        let pad = Theme.Dialog.headerPadding
        let side = Theme.Dialog.close
        closeButton.frame = NSRect(x: bounds.width - pad + 6 - side, y: ((bounds.height - side) / 2).rounded(), width: side, height: side)
        let title = fittedSize(titleField)
        titleField.frame = NSRect(
            x: pad, y: ((bounds.height - title.height) / 2).rounded(), width: max(0, closeButton.frame.minX - 8 - pad), height: title.height)
        line.frame = NSRect(x: 0, y: bounds.height - SettingsMetrics.line, width: bounds.width, height: SettingsMetrics.line)
    }
}

/// The close button of the header: an X of 17 in `soft`, on `tint` and in
/// `text` under the pointer. Its words for VoiceOver are "Close".
@MainActor
final class DialogCloseButton: HoverControl {
    override init() {
        super.init()
        setAccessibilityLabel("Close")
        toolTip = "Close (Escape)"
    }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered {
            Theme.Color.hoverWash.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: Theme.Dialog.closeRadius, yRadius: Theme.Dialog.closeRadius).fill()
        }
        DialogGlyph.close.draw(in: bounds, size: Theme.Dialog.closeGlyph, color: isHovered ? Theme.Color.text : Theme.Color.soft)
    }
}

/// A button with no border that knows when the pointer is over it, and
/// reports a press through `onPress`. It never changes its own state.
@MainActor
class HoverControl: NSButton {
    var onPress: (@MainActor () -> Void)?
    private(set) var isHovered = false {
        didSet { if isHovered != oldValue { needsDisplay = true } }
    }

    init() {
        super.init(frame: .zero)
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
        focusRingType = .none
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("HoverControl is made in code")
    }

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = isEnabled }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    @objc private func fire() {
        onPress?()
    }
}

/// The web's `Button` (1003): `h-[30px] rounded-[8px] px-3`, 13 in `text`
/// on white at 8 percent, 12 under the pointer. Ours: the main button in
/// the blue of the switches, its words white and medium (card A906's
/// question); a button that destroys in `del`, its words in the window's
/// color. A button that is off is at 40 percent.
@MainActor
final class DialogButton: HoverControl {
    enum Style { case normal, main, destructive }

    private(set) var style = Style.normal

    /// The width of a button with this title.
    static func width(of title: String, style: Style = .normal) -> CGFloat {
        shellTextSize(title, font: font(style)).width + 2 * SettingsMetrics.buttonPadding
    }

    private static func font(_ style: Style) -> NSFont {
        DialogText.font(Theme.Dialog.buttonSize, style == .normal ? .regular : .medium)
    }

    func show(title: String, style: Style, enabled: Bool) {
        self.title = title
        self.style = style
        isEnabled = enabled
        alphaValue = enabled ? 1 : SettingsMetrics.offAlpha
        let color: NSColor
        switch style {
        case .normal: color = Theme.Color.text
        case .main: color = SettingsMetrics.white.color()
        case .destructive: color = Theme.Dialog.ground
        }
        attributedTitle = NSAttributedString(string: title, attributes: [.font: Self.font(style), .foregroundColor: color])
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let fill: NSColor
        switch style {
        case .normal:
            fill = Theme.Dialog.white(isHovered ? Theme.Dialog.buttonHoverAlpha : Theme.Dialog.buttonAlpha)
        case .main:
            let blue = SettingsMetrics.blue.color()
            fill = isHovered ? Theme.mix(SettingsMetrics.white.color(), blue, Theme.Dialog.mainHoverShare) : blue
        case .destructive:
            fill = isHovered ? Theme.mix(SettingsMetrics.white.color(), Theme.Color.del, Theme.Dialog.mainHoverShare) : Theme.Color.del
        }
        fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: SettingsMetrics.buttonRadius, yRadius: SettingsMetrics.buttonRadius).fill()
        super.draw(dirtyRect)
    }
}

/// The web's `TextField` (980): a field of `fieldHeight` on `tint` with an
/// inner ring of `line`, white at 22 percent while it has the keyboard.
/// `field` is the text field itself, with no border of its own.
@MainActor
final class DialogField: FlippedView {
    let field = DialogTextField()
    private var focused = false {
        didSet { if focused != oldValue { needsDisplay = true } }
    }

    init(mono: Bool = false, placeholder: String = "") {
        super.init(frame: .zero)
        let font = mono ? Theme.Font.mono(Theme.Dialog.codeSize) : DialogText.font(Theme.Dialog.fieldSize)
        field.font = font
        field.textColor = Theme.Color.text
        field.drawsBackground = false
        field.isBordered = false
        field.isBezeled = false
        field.focusRingType = .none
        field.isEditable = true
        field.isSelectable = true
        field.usesSingleLineMode = true
        field.maximumNumberOfLines = 1
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [.font: font, .foregroundColor: Theme.Color.soft])
        field.onFocus = { [weak self] on in self?.focused = on }
        addSubview(field)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DialogField is made in code")
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = Theme.Dialog.fieldRadius
        Theme.Color.hoverWash.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        Depth.band(of: bounds, radius: radius, inset: 1, color: focused ? Theme.Dialog.white(SettingsMetrics.focusAlpha) : Theme.Color.line)
    }

    override func layout() {
        super.layout()
        let height = fittedSize(field).height
        let pad = Theme.Dialog.fieldPadding
        field.frame = NSRect(x: pad, y: ((bounds.height - height) / 2).rounded(), width: max(0, bounds.width - 2 * pad), height: height)
    }
}

/// The text field of a `DialogField`: it says when it takes the keyboard
/// and when it lets it go.
@MainActor
final class DialogTextField: NSTextField {
    var onFocus: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus?(true) }
        return took
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        onFocus?(false)
    }
}

/// The web's `Switch` (861): 34 by 20, the blue when on, white at 16
/// percent when off, a white knob of 16 with its shadow; off and still at
/// 50 percent. A click flips `state` as a box does; the owner sets it back
/// from the model.
@MainActor
final class DialogSwitch: NSButton {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setButtonType(.switch)
        isBordered = false
        title = ""
        focusRingType = .none
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DialogSwitch is made in code")
    }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: SettingsMetrics.switchWidth, height: SettingsMetrics.switchHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        let on = state == .on
        let track = NSRect(
            x: 0, y: ((bounds.height - SettingsMetrics.switchHeight) / 2).rounded(), width: SettingsMetrics.switchWidth,
            height: SettingsMetrics.switchHeight)
        NSGraphicsContext.saveGraphicsState()
        if !isEnabled { NSGraphicsContext.current?.cgContext.setAlpha(Theme.Dialog.switchDisabledAlpha) }
        (on ? SettingsMetrics.blue.color() : Theme.Dialog.white(SettingsMetrics.switchOffAlpha)).setFill()
        NSBezierPath(roundedRect: track, xRadius: track.height / 2, yRadius: track.height / 2).fill()
        let knob = SettingsMetrics.switchKnob
        let inset = SettingsMetrics.switchInset
        let x = on ? track.maxX - inset - knob : track.minX + inset
        let shadow = NSShadow()
        shadow.shadowColor = SettingsMetrics.black.color(SettingsMetrics.switchShadowAlpha)
        shadow.shadowBlurRadius = SettingsMetrics.knobShadowBlur
        shadow.shadowOffset = NSSize(width: 0, height: -SettingsMetrics.shadowY)
        shadow.set()
        SettingsMetrics.white.color().setFill()
        NSBezierPath(ovalIn: NSRect(x: x, y: track.minY + inset, width: knob, height: knob)).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// The web's `Select` (902): the choice in front and the arrows, on white
/// at 6 percent; a click opens the menu of its items. The item with no ID
/// that names what to do shows in `soft`.
@MainActor
class DialogMenu: NSPopUpButton {
    init() {
        super.init(frame: .zero, pullsDown: false)
        isBordered = false
        focusRingType = .none
        font = DialogText.font(Theme.Dialog.fieldSize)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DialogMenu is made in code")
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let radius = SettingsMetrics.menuRadius
        NSGraphicsContext.saveGraphicsState()
        if !isEnabled { NSGraphicsContext.current?.cgContext.setAlpha(SettingsMetrics.offAlpha) }
        Theme.Dialog.white(SettingsMetrics.menuAlpha).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        let glyph = SettingsMetrics.menuGlyph
        let glyphBox = NSRect(x: bounds.maxX - SettingsMetrics.menuTrailing - glyph, y: (bounds.height - glyph) / 2, width: glyph, height: glyph)
        DialogGlyph.chevronsUpDown.draw(in: glyphBox, size: glyph, color: Theme.Color.soft)
        let item = selectedItem
        let chosen = item?.representedObject != nil
        let title = NSAttributedString(
            string: item?.title ?? "",
            attributes: [.font: DialogText.font(Theme.Dialog.fieldSize), .foregroundColor: chosen ? Theme.Color.text : Theme.Color.soft])
        let size = title.size()
        let room = glyphBox.minX - SettingsMetrics.menuLeading - 8
        title.draw(
            with: NSRect(x: SettingsMetrics.menuLeading, y: ((bounds.height - size.height) / 2).rounded(), width: max(0, room), height: size.height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// The web's `Bar` (1011): a track of `barHeight` on white at 8 percent and
/// the blue, at least 1.5 percent wide once it moved. VoiceOver reads its
/// value as "<n> percent".
@MainActor
final class DialogBar: NSView {
    var fraction: Double = 0 {
        didSet {
            needsDisplay = true
            setAccessibilityValue("\(Int((fraction * 100).rounded())) percent")
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityValue("0 percent")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DialogBar is made in code")
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let track = NSRect(x: 0, y: ((bounds.height - Theme.Dialog.barHeight) / 2).rounded(), width: bounds.width, height: Theme.Dialog.barHeight)
        let radius = track.height / 2
        Theme.Dialog.white(Theme.Dialog.barTrackAlpha).setFill()
        NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).fill()
        guard fraction > 0 else { return }
        let share = max(CGFloat(min(1, fraction)), Theme.Dialog.barLeast)
        NSBezierPath(roundedRect: NSRect(x: track.minX, y: track.minY, width: max(track.height, track.width * share), height: track.height), xRadius: radius, yRadius: radius)
            .addClip()
        SettingsMetrics.blue.color().setFill()
        track.fill()
    }
}

/// The mark of a check or a step: a line glyph in its color, or, while it
/// runs, the turning arc of the web's list (`Working`). VoiceOver reads its
/// words.
@MainActor
final class DialogMark: NSImageView {
    enum State: Equatable {
        case ok, fail, warn, run, skipped

        var words: String {
            switch self {
            case .ok: "Passed"
            case .fail: "Failed"
            case .warn: "Optional, not found"
            case .run: "Running"
            case .skipped: "Not checked"
            }
        }

        var color: NSColor {
            switch self {
            case .ok: Theme.Color.add
            case .fail: Theme.Color.del
            case .warn: Theme.Color.amber
            case .run: Theme.Color.soft
            case .skipped: Theme.Color.mute
            }
        }

        var glyph: DialogGlyph? {
            switch self {
            case .ok: .check
            case .fail: .close
            case .warn: .alert
            case .skipped: .minus
            case .run: nil
            }
        }
    }

    init(_ state: State, name: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: Theme.Dialog.markSlot, height: Theme.Dialog.markSlot))
        imageScaling = .scaleNone
        wantsLayer = true
        setAccessibilityLabel("\(name): \(state.words)")
        if let glyph = state.glyph {
            image = glyph.image(size: Theme.Dialog.mark, color: state.color)
        } else {
            addArc()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DialogMark is made in code")
    }

    override var isFlipped: Bool { true }

    /// The web's `Working` (277): a ring at 28 percent with a quarter in
    /// `soft` that turns, still when the person asked for less motion.
    private func addArc() {
        let side = Theme.List.arc + 2
        let box = NSRect(x: (Theme.Dialog.markSlot - side) / 2, y: (Theme.Dialog.markSlot - side) / 2, width: side, height: side)
        let line = Theme.List.arcLine
        let path = CGPath(ellipseIn: CGRect(origin: .zero, size: box.size).insetBy(dx: line / 2, dy: line / 2), transform: nil)
        let track = CAShapeLayer()
        let head = CAShapeLayer()
        for (layer, color) in [(track, Theme.Color.soft.withAlphaComponent(Theme.List.arcTrackAlpha)), (head, Theme.Color.soft)] {
            layer.frame = box
            layer.path = path
            layer.fillColor = nil
            layer.lineWidth = line
            layer.strokeColor = color.cgColor
            self.layer?.addSublayer(layer)
        }
        head.strokeEnd = 0.25
        head.lineCap = .round
        guard Motion.moves else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = -2 * CGFloat.pi
        turn.duration = Theme.List.arcTurn
        turn.repeatCount = .infinity
        head.add(turn, forKey: "turn")
    }
}

/// The tile of a machine (`MachinesSection`, 1550): `size-9 rounded-[10px]`
/// on `press`, its glyph of 17 in `soft`.
@MainActor
final class DialogTile: NSView {
    var glyph: DialogGlyph {
        didSet { needsDisplay = true }
    }

    init(_ glyph: DialogGlyph) {
        self.glyph = glyph
        super.init(frame: NSRect(x: 0, y: 0, width: Theme.Dialog.tile, height: Theme.Dialog.tile))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DialogTile is made in code")
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        Theme.Color.hover.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: Theme.Dialog.tileRadius, yRadius: Theme.Dialog.tileRadius).fill()
        glyph.draw(in: bounds, size: Theme.Dialog.tileGlyph, color: Theme.Color.soft)
    }
}

/// A command to copy, in the approval card's box (cards A912, A918): on the
/// window at 50 percent, `rounded-[8px] px-3 py-2`, "$ " in apricot at 75
/// percent before it, the command in the code face (12.5, lines of 20),
/// wrapped, and "Copy" at its right. Every text of it is the host's, shown
/// as text.
@MainActor
final class DialogCommandBox: FlippedView {
    let commandField: DialogParagraph
    let copyButton: DialogCopyButton?
    private let prompt: NSTextField
    private let command: String

    /// `copy`: "Copy" is there and calls it with the command; `nil`, no "Copy".
    init(command: String, copy: (@MainActor (String) -> Void)?) {
        self.command = command
        prompt = DialogText.label("$", size: Theme.Chat.approvalBoxSize, color: Theme.Chat.approvalWarm.withAlphaComponent(0.75), mono: true)
        commandField = DialogText.wrapping(size: Theme.Chat.approvalBoxSize, color: Theme.Color.text, line: Theme.Chat.approvalBoxLineHeight, mono: true)
        commandField.set(command)
        if let copy {
            let button = DialogCopyButton()
            button.onPress = { copy(command) }
            copyButton = button
        } else {
            copyButton = nil
        }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.Chat.approvalBoxFill.cgColor
        layer?.cornerRadius = Theme.Chat.approvalBoxRadius
        addSubview(prompt)
        addSubview(commandField)
        if let copyButton { addSubview(copyButton) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DialogCommandBox is made in code")
    }

    private var promptWidth: CGFloat {
        shellTextSize("$ ", font: Theme.Font.mono(Theme.Chat.approvalBoxSize)).width
    }

    private func commandWidth(_ width: CGFloat) -> CGFloat {
        let copy = copyButton.map { $0.width + SettingsMetrics.buttonSpacing } ?? 0
        return max(0, width - 2 * Theme.Chat.approvalBoxPaddingX - promptWidth - copy)
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        let text = commandField.height(forWidth: commandWidth(width))
        return max(text, copyButton == nil ? 0 : Theme.Dialog.copyHeight) + 2 * Theme.Chat.approvalBoxPaddingY
    }

    override func layout() {
        super.layout()
        let padX = Theme.Chat.approvalBoxPaddingX
        let padY = Theme.Chat.approvalBoxPaddingY
        let line = Theme.Chat.approvalBoxLineHeight
        let width = commandWidth(bounds.width)
        let height = commandField.height(forWidth: width)
        let top = ((bounds.height - height) / 2).rounded()
        let promptSize = fittedSize(prompt)
        prompt.frame = NSRect(x: padX, y: top + ((line - promptSize.height) / 2).rounded(), width: promptSize.width, height: promptSize.height)
        commandField.frame = NSRect(x: padX + promptWidth, y: top, width: width, height: height)
        if let copyButton {
            let size = Theme.Dialog.copyHeight
            copyButton.frame = NSRect(x: bounds.width - padX + 4 - copyButton.width, y: max(padY - 1, top + (line - size) / 2), width: copyButton.width, height: size)
        }
    }
}

/// "Copy" of a command: 12 in `soft` on white at 6 percent, in `text` on
/// white at 12 percent under the pointer.
@MainActor
final class DialogCopyButton: HoverControl {
    override init() {
        super.init()
        title = "Copy"
        refresh()
    }

    var width: CGFloat {
        shellTextSize("Copy", font: DialogText.font(Theme.Dialog.copySize, .medium)).width + 2 * Theme.Dialog.copyPadding
    }

    private func refresh() {
        attributedTitle = NSAttributedString(
            string: "Copy", attributes: [.font: DialogText.font(Theme.Dialog.copySize, .medium), .foregroundColor: isHovered ? Theme.Color.text : Theme.Color.soft])
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        refresh()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        refresh()
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.Dialog.white(isHovered ? Theme.Dialog.buttonHoverAlpha : SettingsMetrics.menuAlpha).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: Theme.Dialog.copyRadius, yRadius: Theme.Dialog.copyRadius).fill()
        super.draw(dirtyRect)
    }
}

/// The ground of a dialog and its lines: `--theme-sheet`, the line under
/// the header, and over the buttons while the page scrolls under them.
@MainActor
enum DialogGround {
    static func draw(_ bounds: NSRect, footLine: CGFloat?) {
        Theme.Dialog.ground.setFill()
        bounds.fill()
        guard let footLine else { return }
        Theme.Color.line.setFill()
        NSRect(x: 0, y: footLine, width: bounds.width, height: SettingsMetrics.line).fill()
    }

    /// The height of the buttons' row at the foot, with its spaces.
    static var foot: CGFloat { Theme.Dialog.footTop + SettingsMetrics.buttonHeight + SettingsMetrics.pageInset }
}
