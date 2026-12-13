import AppKit

/// The preview belongs to the editor. It never takes a click, focus or a window of its own.
final class CodeDefinitionPreview: NSView {
    // Dimensions and dwell time of shared/parts.tsx's CodeArea.
    static let delay: Duration = .milliseconds(450)
    private static let width: CGFloat = 520
    private static let inset: CGFloat = 10
    private static let gap: CGFloat = 6
    private static let row: CGFloat = 18
    private static let between: CGFloat = 4

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init?(text: String, path: String, line: Int, anchor: NSRect, visible: NSRect) {
        let snippet = NSTextField(labelWithString: text)
        snippet.font = Theme.Font.mono(CodeLook.hintSize)
        snippet.textColor = Theme.Color.text
        snippet.lineBreakMode = .byTruncatingTail
        let location = NSTextField(labelWithString: "\(path):\(line), ⌘-click to open")
        location.font = Theme.Font.ui(11)
        location.textColor = Theme.Color.mute
        location.lineBreakMode = .byTruncatingMiddle
        let height = 2 * (Self.row + Self.gap) + Self.between
        let width = min(visible.width, Self.width, ceil(max(snippet.intrinsicContentSize.width, location.intrinsicContentSize.width)) + 2 * Self.inset)
        let below = anchor.minY - height - Self.gap
        let origin = NSPoint(x: max(visible.minX, min(anchor.minX, visible.maxX - width)),
                             y: below >= visible.minY ? below : anchor.maxY + Self.gap)
        let frame = NSRect(origin: origin, size: NSSize(width: width, height: height))
        guard visible.intersects(anchor), visible.contains(frame), width > 2 * Self.inset else { return nil }

        super.init(frame: frame)
        identifier = NSUserInterfaceItemIdentifier("code.definition")
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.raised.cgColor
        layer?.borderColor = Theme.Color.lineStrong.cgColor
        layer?.borderWidth = CodeLook.guideWidth
        location.frame = NSRect(x: Self.inset, y: Self.gap, width: width - 2 * Self.inset, height: Self.row)
        snippet.frame = location.frame.offsetBy(dx: 0, dy: Self.row + Self.between)
        addSubview(snippet)
        addSubview(location)
    }

    required init?(coder: NSCoder) { nil }
}
