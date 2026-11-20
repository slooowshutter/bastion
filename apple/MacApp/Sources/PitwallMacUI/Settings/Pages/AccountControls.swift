import AppKit
import PitwallKit
import SwiftUI

// Card A949. The controls of the Account page that the other pages lack, each AppKit inside with its row's
// identifier, so that a test finds it and presses it as a person does, with no window on the screen: the web's
// `Button` (and a quiet square with a glyph, for the moves of an account), a field whose text waits for its
// button, the round initial of the person, the square badge of an account, and a watcher of the window's close.

/// The lengths and colors of the Account page, each with the web's value (`AccountSection`, v11-palette.tsx 1326).
enum AccountMetrics {
    /// The person: `size-11 rounded-full`, its initial 17 medium in `#DCE6FA` on a gradient of 140 degrees from
    /// `#3B4A63` to `#2B3446`; `gap-3.5 pb-4`; the name 15 medium, the line under it 12.5.
    static let avatar: CGFloat = 44
    static let avatarFont: CGFloat = 17
    static let avatarText = RGB(red: 0xdc, green: 0xe6, blue: 0xfa)
    static let avatarFrom = RGB(red: 0x3b, green: 0x4a, blue: 0x63)
    static let avatarTo = RGB(red: 0x2b, green: 0x34, blue: 0x46)
    static let personSpacing: CGFloat = 14
    static let personBottom: CGFloat = 16
    static let personFont: CGFloat = 15
    static let personLineFont: CGFloat = 12.5
    /// An account's or GitHub's row: `flex items-center gap-3 py-2.5`, the badge `size-8 rounded-[9px]` at 13 medium
    /// (`gh` in the code font at 12), the name 13.5 on 20, the line under it 12.5 on 18, the share 12.5.
    static let badge: CGFloat = 32
    static let badgeRadius: CGFloat = 9
    static let badgeFont: CGFloat = 13
    static let badgeMonoFont: CGFloat = 12
    static let rowSpacing: CGFloat = 12
    static let rowPadding: CGFloat = 10
    static let lineLeading: CGFloat = 18
    static let asideFont: CGFloat = 12.5
    /// GitHub's state: a dot of 7, `gap-2`, the web's green when connected.
    static let dot: CGFloat = 7
    static let dotSpacing: CGFloat = 8
    static let green = RGB(red: 0x7b, green: 0xc5, blue: 0x8f)
    /// A quiet square with a glyph (the moves of an account): 28, its glyph 14, `rounded-[7px]`.
    static let square: CGFloat = 28
    static let squareRadius: CGFloat = 7
    static let squareGlyph: CGFloat = 14
    static let squareSpacing: CGFloat = 2
    /// A field whose text waits for its button.
    static let draftWidth: CGFloat = 176
    /// A group of the tools: its name at 12.5 medium, 12 over it; a tool's row `py-2`.
    static let toolGroupTop: CGFloat = 12
    static let toolPadding: CGFloat = 8
    static let lockGlyph: CGFloat = 13
}

// MARK: - The web's Button

/// What a button of the page looks like.
enum AccountButtonLook: Equatable {
    /// The web's `Button`: `h-[30px] rounded-[8px] px-3 text-[13px]`, white at 0.08 behind, 0.12 under the pointer.
    case normal
    /// The same, its title in the web's red: it loses something.
    case destructive
    /// A quiet square with a glyph, its wash only under the pointer.
    case glyph(AccountGlyph)
}

/// The glyphs of the quiet squares, Lucide's (`chevron-up`, `chevron-down`, `x`) on a grid of 24.
enum AccountGlyph: Equatable {
    case up, down, remove

    func path(in rect: NSRect) -> NSBezierPath {
        let scale = min(rect.width, rect.height) / 24
        func at(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: rect.minX + x * scale, y: rect.minY + y * scale) }
        let path = NSBezierPath()
        switch self {
        case .up:
            path.move(to: at(18, 15))
            path.line(to: at(12, 9))
            path.line(to: at(6, 15))
        case .down:
            path.move(to: at(6, 9))
            path.line(to: at(12, 15))
            path.line(to: at(18, 9))
        case .remove:
            path.move(to: at(18, 6))
            path.line(to: at(6, 18))
            path.move(to: at(6, 6))
            path.line(to: at(18, 18))
        }
        path.lineWidth = DockMetrics.iconStroke * scale
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        return path
    }
}

/// A button of the page with its row's identifier. Its click calls `action`; off, it is drawn at the window's
/// lower opacity and takes no click.
struct AccountButton: NSViewRepresentable {
    let id: String
    var title = ""
    var look = AccountButtonLook.normal
    /// What VoiceOver and the tooltip say; the title when empty.
    var label = ""
    var enabled = true
    let tokens: StyleTokens
    let action: @MainActor () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action) }

    func makeNSView(context: Context) -> AccountButtonView {
        let button = AccountButtonView()
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.target = context.coordinator
        button.action = #selector(Coordinator.pressed(_:))
        updateNSView(button, context: context)
        return button
    }

    func updateNSView(_ button: AccountButtonView, context: Context) {
        context.coordinator.action = action
        button.title = title
        button.look = look
        button.tokens = tokens
        button.isEnabled = enabled
        let said = label.isEmpty ? title : label
        button.setAccessibilityLabel(said)
        button.toolTip = look == .normal || look == .destructive ? nil : said
        button.invalidateIntrinsicContentSize()
        button.needsDisplay = true
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AccountButtonView, context: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }

    @MainActor
    final class Coordinator: NSObject {
        var action: @MainActor () -> Void

        init(_ action: @escaping @MainActor () -> Void) {
            self.action = action
        }

        @objc func pressed(_ sender: NSButton) {
            action()
        }
    }
}

/// The drawing of `AccountButton`: the web's button, or a quiet square with its glyph.
final class AccountButtonView: NSButton {
    var look = AccountButtonLook.normal
    var tokens = StyleTokens.of("graphite")
    private var hovered = false
    private var tracking: NSTrackingArea?

    init() {
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        imagePosition = .noImage
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        switch look {
        case .normal, .destructive:
            let width = ceil((title as NSString).size(withAttributes: [.font: tokens.font(AgentsMetrics.buttonFont)]).width)
            return NSSize(width: width + 2 * SettingsMetrics.buttonPadding, height: SettingsMetrics.buttonHeight)
        case .glyph:
            return NSSize(width: AccountMetrics.square, height: AccountMetrics.square)
        }
    }

    override var isEnabled: Bool {
        didSet { needsDisplay = true }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let alpha = isEnabled ? 1 : SettingsMetrics.offAlpha
        let hot = hovered && isEnabled
        switch look {
        case .normal, .destructive:
            let box = bounds
            let fill = hot ? AgentsMetrics.buttonHoverAlpha : AgentsMetrics.buttonAlpha
            SettingsMetrics.white.color(fill * alpha).setFill()
            NSBezierPath(roundedRect: box, xRadius: SettingsMetrics.buttonRadius, yRadius: SettingsMetrics.buttonRadius).fill()
            let color = look == .destructive ? AgentsMetrics.red : tokens.text
            let attributes: [NSAttributedString.Key: Any] = [.font: tokens.font(AgentsMetrics.buttonFont), .foregroundColor: color.color(alpha)]
            let size = (title as NSString).size(withAttributes: attributes)
            let origin = NSPoint(x: (box.width - size.width) / 2, y: (box.height - size.height) / 2)
            NSGraphicsContext.current?.cgContext.setShouldSmoothFonts(false)
            (title as NSString).draw(at: origin, withAttributes: attributes)
        case .glyph(let glyph):
            if hot {
                tokens.text.color(tokens.tintAlpha).setFill()
                NSBezierPath(roundedRect: bounds, xRadius: AccountMetrics.squareRadius, yRadius: AccountMetrics.squareRadius).fill()
            }
            let side = AccountMetrics.squareGlyph
            let rect = NSRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
            // The path is drawn in a flipped square: Lucide's grid runs down.
            let path = glyph.path(in: rect)
            if !isFlipped {
                var flip = AffineTransform(translationByX: 0, byY: bounds.height)
                flip.scale(x: 1, y: -1)
                path.transform(using: flip)
            }
            (hot ? tokens.text : tokens.soft).color(alpha).setStroke()
            path.stroke()
        }
    }

    /// VoiceOver's press is a click, unless the button is off.
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, let action else { return false }
        return sendAction(action, to: target)
    }
}

// MARK: - A field whose text waits for its button

/// A text that goes nowhere by itself (the web's `TextField` drawn): the name of a new login or a new account, which
/// its button sends. Return presses that button. `text` is the page's own state, which the window's close empties.
struct AccountDraftField: View {
    let id: String
    @Binding var text: String
    let placeholder: String
    let label: String
    var width = AccountMetrics.draftWidth
    var enabled = true
    let tokens: StyleTokens
    let onSubmit: @MainActor () -> Void

    @State private var editing = false

    var body: some View {
        let font = tokens.font(ProjectsMetrics.fieldFont)
        AccountDraftFieldView(
            id: id, text: $text, placeholder: placeholder, label: label, font: font, color: tokens.text.color(), placeholderColor: tokens.soft.color(),
            enabled: enabled, editing: $editing, onSubmit: onSubmit
        )
        .frame(height: ProjectsTextField.height(of: "", font: font))
        .padding(.horizontal, ProjectsMetrics.fieldPadding)
        .frame(width: width, height: ProjectsMetrics.fieldHeight)
        .background(RoundedRectangle(cornerRadius: ProjectsMetrics.fieldRadius).fill(tokens.tintShade))
        .innerRing(editing ? Color(SettingsMetrics.white, alpha: SettingsMetrics.focusAlpha) : tokens.lineShade, radius: ProjectsMetrics.fieldRadius)
        .opacity(enabled ? 1 : SettingsMetrics.offAlpha)
    }
}

private struct AccountDraftFieldView: NSViewRepresentable {
    let id: String
    @Binding var text: String
    let placeholder: String
    let label: String
    let font: NSFont
    let color: NSColor
    let placeholderColor: NSColor
    let enabled: Bool
    @Binding var editing: Bool
    let onSubmit: @MainActor () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = AccountNSTextField(string: text)
        field.identifier = NSUserInterfaceItemIdentifier(id)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.onFocus = { [weak coordinator = context.coordinator] in coordinator?.parent.editing = $0 }
        field.setAccessibilityLabel(label)
        updateNSView(field, context: context)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        // The page's text shows, never over what is being typed; an emptied state empties the field.
        if field.stringValue != text, field.currentEditor() == nil || text.isEmpty {
            if field.currentEditor() != nil { field.abortEditing() }
            field.stringValue = text
        }
        if field.font != font { field.font = font }
        if field.textColor != color { field.textColor = color }
        field.isEnabled = enabled
        let shown = NSAttributedString(string: placeholder, attributes: [.font: font, .foregroundColor: placeholderColor])
        if field.placeholderAttributedString != shown { field.placeholderAttributedString = shown }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AccountDraftFieldView

        init(_ parent: AccountDraftFieldView) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard let field = control as? NSTextField else { return false }
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                parent.text = field.stringValue
                parent.onSubmit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                // Escape empties it: nothing was sent.
                field.abortEditing()
                field.stringValue = ""
                parent.text = ""
                return true
            default:
                return false
            }
        }
    }
}

/// The field of `AccountDraftFieldView`: its text drawn as SwiftUI draws the page's, and it tells when it takes the
/// keyboard and when its edit ends.
private final class AccountNSTextField: NSTextField {
    var onFocus: ((Bool) -> Void)?

    override class var cellClass: AnyClass? {
        get { AccountFieldCell.self }
        set {}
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
}

private final class AccountFieldCell: NSTextFieldCell {
    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        NSGraphicsContext.current?.cgContext.setShouldSmoothFonts(false)
        super.drawInterior(withFrame: cellFrame, in: controlView)
    }
}

// MARK: - The person, an account's badge

/// The person's round initial, on the web's gradient.
struct AccountAvatar: View {
    let initial: String
    let tokens: StyleTokens

    var body: some View {
        Text(initial)
            .font(tokens.ui(AccountMetrics.avatarFont, .medium))
            .foregroundStyle(Color(AccountMetrics.avatarText))
            .frame(width: AccountMetrics.avatar, height: AccountMetrics.avatar)
            .background(
                Circle().fill(
                    // CSS's 140 degrees: from the top left, a little past the vertical.
                    LinearGradient(
                        colors: [Color(AccountMetrics.avatarFrom), Color(AccountMetrics.avatarTo)], startPoint: UnitPoint(x: 0.18, y: 0.12),
                        endPoint: UnitPoint(x: 0.82, y: 0.88))))
            .accessibilityHidden(true)
    }
}

/// The square of an account (its letter) or of GitHub (`gh`, in the code font).
struct AccountBadge: View {
    let text: String
    var mono = false
    let tokens: StyleTokens

    var body: some View {
        Text(text)
            .font(mono ? tokens.mono(AccountMetrics.badgeMonoFont) : tokens.ui(AccountMetrics.badgeFont, .medium))
            .foregroundStyle(Color(tokens.text))
            .frame(width: AccountMetrics.badge, height: AccountMetrics.badge)
            .background(RoundedRectangle(cornerRadius: AccountMetrics.badgeRadius).fill(tokens.pressShade))
            .accessibilityHidden(true)
    }
}

/// A state's dot.
struct AccountDot: View {
    let color: Color

    var body: some View {
        Circle().fill(color).frame(width: AccountMetrics.dot, height: AccountMetrics.dot).accessibilityHidden(true)
    }
}

/// Lucide's `lock` on a grid of 24: a tool that no setting changes.
struct AccountLock: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 24
            var path = Path()
            path.addRoundedRect(in: CGRect(x: 3 * scale, y: 11 * scale, width: 18 * scale, height: 11 * scale), cornerSize: CGSize(width: 2 * scale, height: 2 * scale))
            path.move(to: CGPoint(x: 7 * scale, y: 11 * scale))
            path.addLine(to: CGPoint(x: 7 * scale, y: 7 * scale))
            path.addArc(center: CGPoint(x: 12 * scale, y: 7 * scale), radius: 5 * scale, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            path.addLine(to: CGPoint(x: 17 * scale, y: 11 * scale))
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: DockMetrics.iconStroke * scale, lineCap: .round, lineJoin: .round))
        }
        .frame(width: AccountMetrics.lockGlyph, height: AccountMetrics.lockGlyph)
        .accessibilityHidden(true)
    }
}

// MARK: - The window

/// Calls `closing` when the window that this view is in closes: what was typed on the page and not sent goes.
struct AccountWindowWatcher: NSViewRepresentable {
    let closing: @MainActor () -> Void

    func makeNSView(context: Context) -> WatcherView {
        let view = WatcherView()
        view.closing = closing
        return view
    }

    func updateNSView(_ view: WatcherView, context: Context) {
        view.closing = closing
    }

    final class WatcherView: NSView {
        var closing: (@MainActor () -> Void)?
        private weak var watched: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window !== watched else { return }
            if let watched { NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: watched) }
            watched = window
            NotificationCenter.default.addObserver(self, selector: #selector(willClose(_:)), name: NSWindow.willCloseNotification, object: window)
        }

        @objc private func willClose(_ note: Notification) {
            closing?()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// A place of the page that an AppKit view can find by its identifier (a row, a section): it draws nothing and
/// takes no click.
struct AccountMark: NSViewRepresentable {
    let id: String

    func makeNSView(context: Context) -> MarkView {
        let view = MarkView()
        view.identifier = NSUserInterfaceItemIdentifier(id)
        return view
    }

    func updateNSView(_ view: MarkView, context: Context) {
        view.identifier = NSUserInterfaceItemIdentifier(id)
    }

    final class MarkView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
