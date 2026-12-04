import AppKit
import BastionKit

// Card A919. A chat renamed from its tab, as design 15's header renames it
// (`ChatHeaderView.beginRename`): a field over the tab, Return keeps the new
// title, Escape the old one, a click somewhere else keeps the new one. The
// tab's menu ("Rename…", a right click) opens it.

/// The `identifier` of the items of a tab's menu, for tests.
enum DockTabMenuID {
    static let rename = NSUserInterfaceItemIdentifier("dock.tab.rename")
}

/// The field over a tab while its title is renamed: the tab's shape on
/// `raised` with design 15's ring of a field that has the keyboard, and the
/// title in the tab's font where the tab draws it.
@MainActor
final class DockRenameField: NSView, NSTextFieldDelegate {
    static let id = "dock.rename"

    let field: NSTextField
    /// The title when the field opened.
    let start: String
    /// The font of the title, and the space before the field's text:
    /// `nil` for a tab's (`DockMetrics`). A workspace's row gives its own
    /// (`WorkspaceRenamer`).
    private let font: NSFont?
    private let inset: CGFloat?
    /// The field ends: true keeps its text.
    var onEnd: ((Bool) -> Void)?
    var tokens: StyleTokens {
        didSet {
            guard tokens != oldValue else { return }
            applyTokens()
        }
    }

    init(text: String, tokens: StyleTokens, font: NSFont? = nil, inset: CGFloat? = nil, placeholder: String = "New chat") {
        start = text
        self.tokens = tokens
        self.font = font
        self.inset = inset
        field = NSTextField(string: text)
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
        field.identifier = NSUserInterfaceItemIdentifier(Self.id + ".text")
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.placeholderString = placeholder
        field.delegate = self
        field.target = self
        field.action = #selector(keep)
        addSubview(field)
        applyTokens()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// The text of the field, with no space at its ends.
    var text: String {
        field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Before the field leaves the window: AppKit ends its editing then,
    /// which must not end it a second time.
    func detach() {
        onEnd = nil
        field.delegate = nil
        field.target = nil
    }

    private func applyTokens() {
        field.font = font ?? tokens.font(DockMetrics.tabFont)
        field.textColor = tokens.text.color()
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let inset = self.inset ?? DockMetrics.tabPadding - DockMetrics.renameTextInset
        let height = fittedSize(field).height
        field.frame = CGRect(x: inset, y: ((bounds.height - height) / 2).rounded(), width: max(0, bounds.width - 2 * inset), height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = tokens.corner(tokens.spec.tabRadius, height: bounds.height)
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: DockMetrics.line / 2, dy: DockMetrics.line / 2), xRadius: radius, yRadius: radius)
        tokens.raised.color().setFill()
        shape.fill()
        Theme.Chat.composerFocusBorder.setStroke()
        shape.lineWidth = DockMetrics.line
        shape.stroke()
    }

    @objc private func keep() {
        onEnd?(true)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        onEnd?(false)
        return true
    }

    /// A click somewhere else keeps the new title, as in Finder.
    func controlTextDidEndEditing(_ notification: Notification) {
        onEnd?(true)
    }
}
