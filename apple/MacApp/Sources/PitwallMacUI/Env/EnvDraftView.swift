import AppKit
import PitwallKit

// Card A1301. The form of a new variable (the web's `DraftRow`, v11-env.tsx 329 to 402), laid out as a row: its
// key (upper case as `EnvFile.keyFrom` writes it), its value, then where it will land. Return adds it, Escape
// closes it. With `heading`, a heading comes first: the key and the value start a new group under it.

@MainActor
final class EnvDraftView: NSView {
    let draft: EnvView.Draft
    /// The group the form was opened in: where a key lands is said only when it is another one.
    let home: String?
    let heading: Bool
    let fixedKey: String?
    /// The line a key is on already (`taken`), and where a key would land (services view only).
    var taken: @MainActor (String) -> Int? = { _ in nil }
    var preview: (@MainActor (String) -> (group: EnvGroup, isNew: Bool)?)?
    var onAdd: (@MainActor (EnvView.Entry) -> Void)?
    var onCancel: (@MainActor () -> Void)?
    /// No save is on its way: "Add" can write.
    var canWrite = true {
        didSet { update() }
    }
    var keyWidth: CGFloat = 0 {
        didSet { if keyWidth != oldValue { needsLayout = true } }
    }
    var narrow = false {
        didSet { if narrow != oldValue { needsLayout = true } }
    }

    private(set) var key: String
    private let headingBox = EnvFieldBox()
    let headingField = EnvTextField(placeholder: "New heading, as Email or Feature flags", label: "Heading", font: EnvLook.codeFieldFont(ui: true))
    private let keyBox = EnvFieldBox()
    let keyField = EnvTextField(placeholder: "KEY", label: "Key", font: EnvLook.codeFieldFont(ui: false))
    private let valueBox = EnvFieldBox()
    let valueField = EnvTextField(placeholder: "value", label: "Value", font: EnvLook.codeFieldFont(ui: false))
    private let plus = EnvGlyphView(.plus, size: EnvLook.rowIcon, stroke: EnvLook.plusStroke) { EnvLook.faint }
    private let hashMark = NSTextField(labelWithString: "#")
    let note = EnvDraftNote()
    let addButton = EnvTextButton("Add")
    private let cancelButton = EnvIconButton(glyph: .close, iconSize: EnvLook.rowIcon, stroke: EnvLook.plusStroke, label: "Cancel")

    init(draft: EnvView.Draft, start: String, fixedKey: String?, heading: Bool, home: String?) {
        self.draft = draft
        self.home = home
        self.heading = heading
        self.fixedKey = fixedKey
        key = fixedKey ?? start
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(EnvID.draft)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("A new variable")

        if heading {
            hashMark.font = EnvLook.code
            addSubview(hashMark)
            headingField.identifier = NSUserInterfaceItemIdentifier(EnvID.draftHeading)
            wire(headingField, box: headingBox)
            headingField.onChange = { [weak self] _ in self?.update() }
        }
        addSubview(plus)
        keyField.identifier = NSUserInterfaceItemIdentifier(EnvID.draftKey)
        keyField.stringValue = key
        wire(keyField, box: keyBox)
        if fixedKey != nil {
            // A missing key is set as the template names it: shown as text, not a field.
            keyField.isEditable = false
            keyBox.bare = true
        }
        keyField.onChange = { [weak self] text in self?.typed(key: text) }
        valueField.identifier = NSUserInterfaceItemIdentifier(EnvID.draftValue)
        wire(valueField, box: valueBox)
        valueField.onChange = { [weak self] _ in self?.update() }
        headingField.nextKeyView = keyField
        keyField.nextKeyView = valueField

        note.identifier = NSUserInterfaceItemIdentifier(EnvID.draftNote)
        addSubview(note)
        addButton.identifier = NSUserInterfaceItemIdentifier(EnvID.draftAdd)
        addButton.onPress = { [weak self] in self?.submit() }
        addSubview(addButton)
        cancelButton.identifier = NSUserInterfaceItemIdentifier(EnvID.draftCancel)
        cancelButton.toolTip = "Cancel (Esc)"
        cancelButton.onPress = { [weak self] in self?.onCancel?() }
        addSubview(cancelButton)
        applyColors()
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    private func wire(_ field: EnvTextField, box: EnvFieldBox) {
        addSubview(box)
        box.addSubview(field)
        field.onFocus = { [weak box] focused in box?.focused = focused }
        field.onReturn = { [weak self] in self?.submit() }
        field.onEscape = { [weak self] in self?.onCancel?() }
    }

    func applyColors() {
        for field in [headingField, keyField, valueField] { field.applyColors() }
        hashMark.textColor = EnvLook.faint
        envRedraw(self)
    }

    /// The keyboard goes to the first field: the value of a missing key, else the heading, else the key.
    func focusFirst() {
        let first: NSTextField = fixedKey != nil ? valueField : heading ? headingField : keyField
        guard let window, window.makeFirstResponder(first) else { return }
        // A key started with a group's prefix: the cursor after it.
        if let editor = first.currentEditor() { editor.selectedRange = NSRange(location: (first.stringValue as NSString).length, length: 0) }
    }

    /// The key as typed becomes the key as written ("stripe secret-key" makes STRIPE_SECRET_KEY).
    private func typed(key text: String) {
        let written = EnvFile.keyFrom(text)
        if written != text { keyField.setText(written) }
        key = written
        update()
    }

    private var title: String { headingField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// "Already on line N" for a key the file has; empty while the key is not whole yet; `nil`: none.
    var problem: String? {
        if key.isEmpty || key.hasSuffix("_") { return "" }
        if let line = taken(key) { return "Already on line \(line)" }
        if heading, title.isEmpty { return "" }
        return nil
    }

    var isReady: Bool { problem == nil }

    private func update() {
        let problem = self.problem
        if let problem, !problem.isEmpty {
            note.show(.problem(problem))
        } else if problem == nil, let lands = preview?(key), lands.group.id != home {
            note.show(.lands(lands.isNew ? "New group" : "Goes to", lands.group.name, EnvLook.color(lands.group.family.color)))
        } else {
            note.show(nil)
        }
        addButton.isEnabled = isReady && canWrite
        needsLayout = true
    }

    private func submit() {
        guard isReady, canWrite else { return }
        onAdd?(EnvView.Entry(key: key, value: valueField.stringValue, heading: title))
    }

    // MARK: - Layout

    func height(forWidth width: CGFloat) -> CGFloat {
        let line = EnvLook.rowMinHeight
        let main = narrow ? 2 * 6 + EnvLook.fieldHeight + 1 + EnvLook.fieldHeight : line
        return 2 * EnvLook.draftPaddingY + (heading ? line : 0) + main
    }

    override func layout() {
        super.layout()
        let grid = bounds.width - EnvLook.rowPaddingRight
        let gap = EnvLook.columnGap
        let field = EnvLook.fieldHeight
        let buttonX = grid - EnvLook.buttonColumn
        var top = EnvLook.draftPaddingY
        let keyX = EnvLook.numberColumn + gap
        if heading {
            let middle = top + EnvLook.rowMinHeight / 2
            let size = fittedSize(hashMark)
            hashMark.frame = NSRect(x: EnvLook.numberColumn - 6 - size.width, y: (middle - size.height / 2).rounded(), width: size.width, height: size.height)
            // The heading takes the key's and the value's columns: up to the empty fourth column.
            place(headingField, in: headingBox, frame: NSRect(x: keyX, y: middle - field / 2, width: max(0, buttonX - 2 * gap - keyX), height: field))
            top += EnvLook.rowMinHeight
        }
        let noteWidth = note.wantedWidth
        let addWidth = addButton.wantedWidth
        let tail = (noteWidth > 0 ? noteWidth + 8 : 0) + addWidth
        let line = narrow ? 6 + field / 2 : EnvLook.rowMinHeight / 2
        let middle = top + line
        plus.frame = NSRect(x: EnvLook.numberColumn - 6 - EnvLook.rowIcon, y: middle - EnvLook.rowIcon / 2, width: EnvLook.rowIcon, height: EnvLook.rowIcon)
        let tailX = buttonX - gap - tail
        if narrow {
            place(keyField, in: keyBox, frame: NSRect(x: keyX, y: middle - field / 2, width: max(0, tailX - gap - keyX), height: field))
            place(valueField, in: valueBox, frame: NSRect(x: keyX, y: middle + field / 2 + 1 + 6, width: max(0, grid - keyX), height: field))
        } else {
            let valueX = keyX + keyWidth + gap
            place(keyField, in: keyBox, frame: NSRect(x: keyX, y: middle - field / 2, width: keyWidth, height: field))
            place(valueField, in: valueBox, frame: NSRect(x: valueX, y: middle - field / 2, width: max(0, tailX - gap - valueX), height: field))
        }
        note.frame = NSRect(x: tailX, y: middle - field / 2, width: noteWidth, height: field)
        addButton.frame = NSRect(x: buttonX - gap - addWidth, y: middle - EnvLook.addHeight / 2, width: addWidth, height: EnvLook.addHeight)
        cancelButton.frame = NSRect(x: buttonX, y: middle - EnvLook.cancelSize / 2, width: EnvLook.cancelSize, height: EnvLook.cancelSize)
    }

    /// A field in its box: `px-2` inside, the text in the middle. A fixed key has no padding at its left.
    private func place(_ field: EnvTextField, in box: EnvFieldBox, frame: NSRect) {
        box.frame = frame
        let padding = box.bare ? 0 : EnvLook.fieldPaddingX
        let height = fittedSize(field).height
        field.frame = NSRect(x: padding, y: ((frame.height - height) / 2).rounded(), width: max(0, frame.width - 2 * padding), height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: EnvLook.draftRadius, yRadius: EnvLook.draftRadius)
        EnvLook.tint.setFill()
        shape.fill()
        EnvLook.line.setStroke()
        shape.lineWidth = 1
        shape.stroke()
    }
}

/// What the form says at the right: a problem in apricot ("Already on line 6"), or where the key lands ("Goes to",
/// the dot of the group's family, its name in `soft`).
@MainActor
final class EnvDraftNote: NSView {
    enum Said: Equatable {
        case problem(String)
        case lands(String, String, NSColor)
    }

    private(set) var said: Said?

    /// The words, for a test and for accessibility.
    var text: String {
        switch said {
        case .problem(let text): text
        case .lands(let verb, let name, _): "\(verb) \(name)"
        case nil: ""
        }
    }

    func show(_ next: Said?) {
        guard next != said else { return }
        said = next
        setAccessibilityElement(next != nil)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(text)
        needsDisplay = true
    }

    override var isFlipped: Bool { true }

    private var wordFont: NSFont { Theme.Font.ui(EnvLook.segmentSize) }

    var wantedWidth: CGFloat {
        switch said {
        case .problem(let text):
            return envWidth(NSAttributedString(string: text, attributes: [.font: wordFont]))
        case .lands(let verb, let name, _):
            return envWidth(NSAttributedString(string: verb, attributes: [.font: wordFont])) + 2 * EnvLook.draftWordsGap + EnvLook.draftDot
                + envWidth(NSAttributedString(string: name, attributes: [.font: wordFont]))
        case nil:
            return 0
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        switch said {
        case .problem(let text):
            envDraw(NSAttributedString(string: text, attributes: [.font: wordFont, .foregroundColor: EnvLook.apricot]), in: bounds)
        case .lands(let verb, let name, let color):
            var x = envDraw(NSAttributedString(string: verb, attributes: [.font: wordFont, .foregroundColor: EnvLook.mute]), in: bounds) + EnvLook.draftWordsGap
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: bounds.midY - EnvLook.draftDot / 2, width: EnvLook.draftDot, height: EnvLook.draftDot)).fill()
            x += EnvLook.draftDot + EnvLook.draftWordsGap
            envDraw(
                NSAttributedString(string: name, attributes: [.font: wordFont, .foregroundColor: EnvLook.soft]),
                in: NSRect(x: x, y: 0, width: max(0, bounds.width - x), height: bounds.height))
        case nil:
            break
        }
    }
}
