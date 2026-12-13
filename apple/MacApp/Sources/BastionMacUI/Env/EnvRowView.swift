import AppKit
import BastionKit

// Card A1301. One row of the `.env` view (the web's `Row`, v11-env.tsx 404 to 514, laid out as `.env-row`, 71 to
// 82): the line number, the key and its comment, the value as `EnvFile.shown` reads it (Show and Hide when it is
// masked), the tags, and copy (on hover) or set (a missing key). A value is in no label of accessibility until it
// is shown.

/// A tag of a row: its word, what it says under the pointer, and whether it is warm (apricot).
struct EnvTag: Equatable {
    var text: String
    var title: String
    var warm = false

    /// The tags of a row, in the web's order (415 to 421).
    static func of(_ row: EnvRow, template: Bool, templateName: String) -> [EnvTag] {
        var tags: [EnvTag] = []
        if row.missing { tags.append(EnvTag(text: "Missing", title: "\(templateName) has it, this file does not. The app gets nothing for it.", warm: true)) }
        if row.commented { tags.append(EnvTag(text: "Commented out", title: "The line starts with #: the app does not read it.")) }
        if let line = row.replacedAt { tags.append(EnvTag(text: "Replaced", title: "Line \(line) sets it again, and the last line wins.")) }
        if !template, EnvFile.isLiveKey(row.value) { tags.append(EnvTag(text: "Live", title: "A live payment key: real money moves with it.", warm: true)) }
        if EnvFile.isPublic(row.key) { tags.append(EnvTag(text: "Public", title: "Built into the browser bundle: anyone who opens the site can read it.")) }
        if let engine = row.engine { tags.append(EnvTag(text: engine, title: "The address points to \(engine).")) }
        return tags
    }
}

@MainActor
final class EnvRowView: NSView {
    let row: EnvRow
    /// How the value reads: a missing row's comes from the template, where values are placeholders.
    let shown: EnvShown
    let tags: [EnvTag]
    let templateName: String
    var onToggle: (@MainActor () -> Void)?
    var onLine: (@MainActor () -> Void)?
    var onSet: (@MainActor () -> Void)?
    var onCopy: (@MainActor () -> Void)?
    /// The value shows (the owner clicked Show).
    var open = false {
        didSet {
            valueButton?.open = open
            updateAccessibility()
        }
    }
    var keyWidth: CGFloat = 0 {
        didSet { if keyWidth != oldValue { needsLayout = true } }
    }
    var narrow = false {
        didSet { if narrow != oldValue { needsLayout = true } }
    }

    private let lineButton = EnvLineButton()
    private(set) var valueButton: EnvValueButton?
    private(set) var copyButton: EnvIconButton?
    private(set) var setButton: EnvIconButton?
    private var hovered = false {
        didSet {
            guard hovered != oldValue else { return }
            copyButton?.alphaValue = hovered ? 1 : 0
            needsDisplay = true
        }
    }

    /// Commented out or replaced: the app does not read this line.
    private var off: Bool { row.commented || row.replacedAt != nil }

    init(row: EnvRow, template: Bool, templateName: String, editable: Bool) {
        self.row = row
        shown = EnvFile.shown(row, template: template || row.missing)
        tags = EnvTag.of(row, template: template, templateName: templateName)
        self.templateName = templateName
        super.init(frame: .zero)
        let id = envRowID(row)
        identifier = NSUserInterfaceItemIdentifier(EnvID.row(id))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)

        lineButton.identifier = NSUserInterfaceItemIdentifier(EnvID.line(id))
        lineButton.number = row.missing ? "–" : "\(row.line)"
        let lineTitle = row.missing ? "Open line \(row.line) of \(templateName)" : "Show line \(row.line) in the file"
        lineButton.toolTip = lineTitle
        lineButton.setAccessibilityLabel(lineTitle)
        lineButton.onPress = { [weak self] in self?.onLine?() }
        addSubview(lineButton)

        if !row.missing, !row.value.isEmpty, shown.hidden {
            let button = EnvValueButton(key: row.key, shown: shown, value: row.value, off: off)
            button.identifier = NSUserInterfaceItemIdentifier(EnvID.value(id))
            button.onPress = { [weak self] in self?.onToggle?() }
            addSubview(button)
            valueButton = button
        }
        if row.missing {
            if editable {
                let button = EnvIconButton(glyph: .plus, iconSize: EnvLook.plusIcon, stroke: EnvLook.plusStroke, label: "Set \(row.key)")
                button.identifier = NSUserInterfaceItemIdentifier(EnvID.set(row.key))
                button.onPress = { [weak self] in self?.onSet?() }
                addSubview(button)
                setButton = button
            }
        } else if !row.value.isEmpty {
            let button = EnvIconButton(glyph: .copy, iconSize: EnvLook.rowIcon, stroke: EnvLook.copyStroke, label: "Copy the value of \(row.key)")
            button.toolTip = "Copy the value"
            button.identifier = NSUserInterfaceItemIdentifier(EnvID.copy(id))
            button.alphaValue = 0
            button.onPress = { [weak self] in self?.copy() }
            addSubview(button)
            copyButton = button
        }
        updateAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// The key, its comment and its tags; the value only once it shows, or when it is not masked.
    private func updateAccessibility() {
        let parts = [row.key, row.note] + tags.map(\.text)
        setAccessibilityLabel(parts.filter { !$0.isEmpty }.joined(separator: ", "))
        if row.missing {
            setAccessibilityValue("Not set, in \(templateName)")
        } else if row.value.isEmpty {
            setAccessibilityValue("empty")
        } else {
            setAccessibilityValue(shown.hidden && !open ? shown.text : row.value)
        }
    }

    private func copy() {
        onCopy?()
        copyButton?.glyph = .check
        copyButton?.stroke = EnvLook.checkStroke
        copyButton?.color = { EnvLook.text }
        copyButton?.toolTip = "Copied"
        DispatchQueue.main.asyncAfter(deadline: .now() + EnvLook.copiedTime) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let button = self.copyButton else { return }
                button.glyph = .copy
                button.stroke = EnvLook.copyStroke
                button.color = nil
                button.toolTip = "Copy the value"
            }
        }
    }

    // MARK: - Geometry

    private var keyBlock: CGFloat { EnvLook.keyLineHeight + (row.note.isEmpty ? 0 : EnvLook.noteLineHeight) }

    private static var tagFont: NSFont { Theme.Font.ui(EnvLook.smallSize) }

    private func tagWidth(_ tag: EnvTag) -> CGFloat {
        envWidth(NSAttributedString(string: tag.text, attributes: [.font: Self.tagFont])) + 2 * EnvLook.tagPaddingX
    }

    private var tagsWidth: CGFloat {
        guard !tags.isEmpty else { return 0 }
        return tags.reduce(0) { $0 + tagWidth($1) } + CGFloat(tags.count - 1) * EnvLook.tagGap
    }

    /// The first line of a narrow row: the key block, the number and the buttons, the tags.
    private var firstLine: CGFloat { max(keyBlock, EnvLook.numberHeight, tags.isEmpty ? 0 : EnvLook.tagHeight) }

    func height(forWidth width: CGFloat) -> CGFloat {
        if narrow {
            // `row-gap: 1px; padding-block: 6px`, the value on a line of its own.
            return max(EnvLook.rowMinHeight, 2 * 6 + firstLine + 1 + EnvLook.keyLineHeight)
        }
        return max(EnvLook.rowMinHeight, max(keyBlock, EnvLook.numberHeight, EnvLook.tagHeight) + 2 * EnvLook.rowPaddingY)
    }

    /// Each column of the grid, from the row's left: the number, the key, the value, the tags, the button.
    private struct Columns {
        var key: NSRect
        var value: NSRect
        var tags: NSRect
        var number: NSRect
        var button: NSRect
    }

    private var columns: Columns {
        let grid = bounds.width - EnvLook.rowPaddingRight
        let gap = EnvLook.columnGap
        let tagsW = tagsWidth
        let buttonX = grid - EnvLook.buttonColumn
        if narrow {
            let top: CGFloat = 6
            let line = firstLine
            let keyX = EnvLook.numberColumn + gap
            let keyW = max(0, buttonX - gap - tagsW - gap - keyX)
            let tagsX = buttonX - gap - tagsW
            return Columns(
                key: NSRect(x: keyX, y: top + (line - keyBlock) / 2, width: keyW, height: keyBlock),
                value: NSRect(x: keyX, y: top + line + 1, width: max(0, grid - keyX), height: EnvLook.keyLineHeight),
                tags: NSRect(x: tagsX, y: top + (line - EnvLook.tagHeight) / 2, width: tagsW, height: EnvLook.tagHeight),
                number: NSRect(x: 0, y: top + (line - EnvLook.numberHeight) / 2, width: EnvLook.numberColumn, height: EnvLook.numberHeight),
                button: NSRect(x: buttonX, y: top + (line - EnvLook.rowButton) / 2, width: EnvLook.rowButton, height: EnvLook.rowButton))
        }
        let middle = bounds.height / 2
        let keyX = EnvLook.numberColumn + gap
        let valueX = keyX + keyWidth + gap
        let tagsX = buttonX - gap - tagsW
        return Columns(
            key: NSRect(x: keyX, y: middle - keyBlock / 2, width: keyWidth, height: keyBlock),
            value: NSRect(x: valueX, y: middle - EnvLook.keyLineHeight / 2, width: max(0, tagsX - gap - valueX), height: EnvLook.keyLineHeight),
            tags: NSRect(x: tagsX, y: middle - EnvLook.tagHeight / 2, width: tagsW, height: EnvLook.tagHeight),
            number: NSRect(x: 0, y: middle - EnvLook.numberHeight / 2, width: EnvLook.numberColumn, height: EnvLook.numberHeight),
            button: NSRect(x: buttonX, y: middle - EnvLook.rowButton / 2, width: EnvLook.rowButton, height: EnvLook.rowButton))
    }

    override func layout() {
        super.layout()
        let columns = self.columns
        let numberWidth = min(lineButton.wantedWidth, columns.number.width)
        lineButton.frame = NSRect(x: columns.number.maxX - numberWidth, y: columns.number.minY, width: numberWidth, height: columns.number.height)
        valueButton?.frame = columns.value
        copyButton?.frame = columns.button
        setButton?.frame = columns.button
        removeAllToolTips()
        var x = columns.tags.minX
        for tag in tags {
            let width = tagWidth(tag)
            addToolTip(NSRect(x: x, y: columns.tags.minY, width: width, height: columns.tags.height), owner: tag.title as NSString, userData: nil)
            x += width + EnvLook.tagGap
        }
        if !row.note.isEmpty {
            addToolTip(NSRect(x: columns.key.minX, y: columns.key.minY + EnvLook.keyLineHeight, width: columns.key.width, height: EnvLook.noteLineHeight), owner: row.note as NSString, userData: nil)
        }
        if valueButton == nil, !row.missing, !row.value.isEmpty {
            addToolTip(columns.value, owner: row.value as NSString, userData: nil)
        }
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        if hovered {
            EnvLook.tint.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: EnvLook.rowRadius, yRadius: EnvLook.rowRadius).fill()
        }
        if flashAlpha > 0 {
            EnvLook.flash.withAlphaComponent(EnvLook.flash.alphaComponent * flashAlpha).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: EnvLook.rowRadius, yRadius: EnvLook.rowRadius).fill()
        }
        let columns = self.columns
        drawKey(in: columns.key)
        drawValue(in: columns.value)
        var x = columns.tags.minX
        for tag in tags {
            let width = tagWidth(tag)
            let rect = NSRect(x: x, y: columns.tags.minY, width: width, height: columns.tags.height)
            (tag.warm ? EnvLook.warmWash : EnvLook.tint).setFill()
            NSBezierPath(roundedRect: rect, xRadius: EnvLook.tagRadius, yRadius: EnvLook.tagRadius).fill()
            let text = NSAttributedString(string: tag.text, attributes: [.font: Self.tagFont, .foregroundColor: tag.warm ? EnvLook.apricot : EnvLook.mute])
            envDraw(text, in: rect.insetBy(dx: EnvLook.tagPaddingX, dy: 0))
            x += width + EnvLook.tagGap
        }
    }

    private func drawKey(in rect: NSRect) {
        var attributes: [NSAttributedString.Key: Any] = [.font: EnvLook.code, .foregroundColor: row.missing || off ? EnvLook.mute : EnvLook.text]
        if row.commented {
            attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            attributes[.strikethroughColor] = EnvLook.faint
        }
        let keyRect = NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: EnvLook.keyLineHeight)
        if row.commented {
            // Core Text draws no strike: the line is drawn by hand, as wide as the key shows.
            let text = NSAttributedString(string: row.key, attributes: attributes)
            let width = envDraw(text, in: keyRect)
            EnvLook.faint.setFill()
            NSRect(x: keyRect.minX, y: (keyRect.midY).rounded(), width: width, height: 1).fill()
        } else {
            envDraw(NSAttributedString(string: row.key, attributes: attributes), in: keyRect)
        }
        guard !row.note.isEmpty else { return }
        let note = NSAttributedString(string: row.note, attributes: [.font: Theme.Font.ui(EnvLook.smallSize), .foregroundColor: EnvLook.faint])
        envDraw(note, in: NSRect(x: rect.minX, y: rect.minY + EnvLook.keyLineHeight, width: rect.width, height: EnvLook.noteLineHeight))
    }

    private func drawValue(in rect: NSRect) {
        guard valueButton == nil, rect.width > 0 else { return }
        let small = Theme.Font.ui(EnvLook.smallSize)
        if row.missing {
            let text = NSMutableAttributedString(string: "Not set ", attributes: [.font: EnvLook.code, .foregroundColor: EnvLook.mute])
            text.append(NSAttributedString(string: "· in \(templateName)", attributes: [.font: small, .foregroundColor: EnvLook.faint]))
            envDraw(text, in: rect)
            return
        }
        NSGraphicsContext.saveGraphicsState()
        if off { NSGraphicsContext.current?.cgContext.setAlpha(EnvLook.offOpacity) }
        if row.value.isEmpty {
            let italic = NSFontManager.shared.convert(EnvLook.code, toHaveTrait: .italicFontMask)
            envDraw(NSAttributedString(string: "empty", attributes: [.font: italic, .foregroundColor: EnvLook.faint]), in: rect)
        } else {
            let text = NSMutableAttributedString(string: shown.text, attributes: [.font: EnvLook.code, .foregroundColor: EnvLook.soft])
            if shown.lines > 1 {
                text.append(NSAttributedString(string: " +\(shown.lines - 1) lines", attributes: [.font: EnvLook.code, .foregroundColor: EnvLook.faint]))
            }
            envDraw(text, in: rect, fade: true)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: - The pointer and the flash

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    /// The row lights up and fades out over `flashTime` (the web's `ide-flash`): a key just added, a line opened.
    func flash(start: Date = Date()) {
        flashStart = start
        flashStep(start)
    }

    private(set) var flashStart: Date?

    func stopFlash() {
        flashStart = nil
        needsDisplay = true
    }

    /// Draws the flash again until it faded; a newer flash ends the steps of the one before.
    private func flashStep(_ start: Date?) {
        guard let start, start == flashStart else { return }
        needsDisplay = true
        guard flashAlpha > 0 else {
            flashStart = nil
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1 / 30) { [weak self] in
            MainActor.assumeIsolated { self?.flashStep(start) }
        }
    }

    /// How much of the flash's light is left: 1 at its start, 0 once it faded.
    private var flashAlpha: CGFloat {
        guard let flashStart else { return 0 }
        return max(0, 1 - CGFloat(Date().timeIntervalSince(flashStart) / EnvLook.flashTime))
    }

    /// For a test: the row is lit.
    var isFlashing: Bool { flashAlpha > 0 }
}

/// The masked value of a row as a button (453 to 476): closed, the masked text in `soft` and "N chars" or
/// "N lines"; open, the value's first line faded at its end, and "+N lines". `text` under the pointer.
@MainActor
final class EnvValueButton: HoverControl {
    let key: String
    let shown: EnvShown
    private let value: String
    private let off: Bool
    var open = false {
        didSet {
            needsDisplay = true
            updateLabels()
        }
    }

    init(key: String, shown: EnvShown, value: String, off: Bool) {
        self.key = key
        self.shown = shown
        self.value = value
        self.off = off
        super.init()
        updateLabels()
    }

    /// "Show the value of KEY", and the value only once it shows.
    private func updateLabels() {
        setAccessibilityLabel(open ? "Hide the value of \(key)" : "Show the value of \(key)")
        setAccessibilityValue(open ? value : nil)
        toolTip = open ? "Hide the value" : "Show the value"
    }

    /// What the button draws: the masked text and its count, or the first line of the value.
    var drawnText: String {
        if open {
            let first = value.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
            return shown.lines > 1 ? "\(first) +\(shown.lines - 1) lines" : first
        }
        return "\(shown.text) \(shown.lines > 1 ? "\(shown.lines) lines" : "\(value.utf16.count) chars")"
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        if off { NSGraphicsContext.current?.cgContext.setAlpha(EnvLook.offOpacity) }
        let color = isHovered ? EnvLook.text : EnvLook.soft
        if open {
            let first = value.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
            let text = NSMutableAttributedString(string: first, attributes: [.font: EnvLook.code, .foregroundColor: color])
            if shown.lines > 1 {
                text.append(NSAttributedString(string: " +\(shown.lines - 1) lines", attributes: [.font: EnvLook.code, .foregroundColor: EnvLook.faint]))
            }
            envDraw(text, in: bounds, fade: true)
        } else {
            let masked = NSAttributedString(string: shown.text, attributes: [.font: EnvLook.code, .foregroundColor: color])
            let width = envDraw(masked, in: bounds)
            let count = NSAttributedString(
                string: shown.lines > 1 ? "\(shown.lines) lines" : "\(value.utf16.count) chars",
                attributes: [.font: Theme.Font.ui(EnvLook.smallSize), .foregroundColor: EnvLook.faint])
            let x = width + EnvLook.countGap
            envDraw(count, in: NSRect(x: x, y: 0, width: max(0, bounds.width - x), height: bounds.height))
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}
