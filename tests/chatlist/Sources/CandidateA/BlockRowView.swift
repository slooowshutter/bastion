import AppKit
import ChatBenchCore

/// One row of the chat list: a block. A paragraph and a tool line are text in
/// the system font, code is text in the fixed-width font on a darker box. The
/// row is one block, and a finished block never changes.
@MainActor
final class BlockRowView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("CandidateA.block")

    let textView = NSTextView(usingTextLayoutManager: false)
    private let box = NSView()

    private var kind: BlockKind = .paragraph
    private var isUser = false

    private let margin: CGFloat = 6
    private let padding: CGFloat = 8

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        wantsLayer = true
        box.wantsLayer = true
        box.layer?.cornerRadius = 6
        box.layer?.masksToBounds = true
        addSubview(box)

        // TextKit 1 is enough here: no markdown, no attachments, and it needs
        // no window to lay out.
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = false
        box.addSubview(textView)
    }

    /// Sets the block of this row. Called again when the last block grows.
    func configure(text: String, kind: BlockKind, isUser: Bool) {
        self.kind = kind
        self.isUser = isUser
        textView.font = kind == .code ? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular) : NSFont.systemFont(ofSize: 13)
        textView.textColor = .textColor
        textView.string = text
        updateBubble()
        needsLayout = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBubble()
    }

    /// The system look: the same colors in light and dark.
    private func updateBubble() {
        guard let layer = box.layer else { return }
        switch kind {
        case .paragraph:
            layer.borderWidth = 0
            layer.backgroundColor = (isUser ? NSColor.controlAccentColor.withAlphaComponent(0.16) : NSColor.textBackgroundColor).cgColor
        case .code:
            layer.borderWidth = 0
            layer.backgroundColor = NSColor.underPageBackgroundColor.cgColor
        case .tool:
            layer.borderWidth = 1
            layer.borderColor = NSColor.separatorColor.cgColor
            layer.backgroundColor = NSColor.textBackgroundColor.cgColor
        }
    }

    /// Manual frames, because row heights never come from Auto Layout.
    override func layout() {
        super.layout()
        box.frame = bounds.insetBy(dx: margin, dy: 2)
        textView.frame = box.bounds.insetBy(dx: padding, dy: margin)
        if let container = textView.textContainer {
            container.containerSize = NSSize(width: textView.frame.width, height: .greatestFiniteMagnitude)
        }
    }
}
