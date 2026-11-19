import AppKit
import PitwallKit

// Card A805. The sheets "Remove the old copy…" of a `MOVED` workspace and
// "Remove the half-made copy…" of a target in `MOVING` with an error
// (CONTRACTS-8.md 7.9, 7.12, section 9). Both ask for the name of the
// workspace, typed, as the delete of an archived workspace does
// (`DeleteWorkspaceSheet`); then the wiring (card A806) sends
// `delete_workspace` (`Connection.removeCopy`). An old copy that changed
// after its move is refused by the host with "the old copy changed after the
// move: <n> files"; the sheet then asks a second typed confirmation that
// names the count, and sends again with `even_if_changed`.

/// What the sheet shows.
public struct OldCopyModel: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// The old copy of a `MOVED` workspace (7.12).
        case oldCopy
        /// The half-made copy of a target (7.9).
        case halfMade
    }

    public var kind: Kind
    public var workspaceID: String
    /// The name that the owner must type.
    public var workspaceName: String
    /// The host that holds the copy, for the texts.
    public var hostName: String
    public var typed = ""
    /// After the refusal "the old copy changed after the move: <n> files":
    /// n. Then the sheet asks again.
    public var changedFiles: Int?
    /// The second typed name.
    public var typedAgain = ""
    /// `delete_workspace` is on its way.
    public var isRemoving = false
    /// Why the host refused, for people. Empty: it did not.
    public var error = ""

    public init(kind: Kind, workspaceID: String, workspaceName: String, hostName: String) {
        self.kind = kind
        self.workspaceID = workspaceID
        self.workspaceName = workspaceName
        self.hostName = hostName
    }

    /// "Remove the old copy of <name>?" or "Remove the half-made copy of
    /// <name>?".
    public var title: String {
        switch kind {
        case .oldCopy: "Remove the old copy of \(workspaceName)?"
        case .halfMade: "Remove the half-made copy of \(workspaceName)?"
        }
    }

    static func cut(_ name: String, limit: Int = 32) -> String {
        guard name.count > limit else { return name }
        let half = (limit - 1) / 2
        return String(name.prefix(half)) + "…" + String(name.suffix(half))
    }

    /// What the removal does (7.9, 7.12).
    var bodyText: String {
        // A long host name is cut in its middle so the text keeps its lines.
        let place = hostName.isEmpty ? "the host" : OldCopyModel.cut(hostName)
        switch kind {
        case .oldCopy:
            return "This removes the old copy of \(workspaceName) from \(place): its folder, and its chats and checkpoints there. The moved workspace is not touched. Its branch stays. This cannot be undone."
        case .halfMade:
            return "This removes the half-made copy of \(workspaceName) from \(place): its folder and its chats there. The workspace on the other host is not touched. Its branch stays. This cannot be undone."
        }
    }

    /// After the refusal of a changed old copy: a line that names the count
    /// ("1 file" or "<n> files") and asks for the name again. Empty before.
    public var secondText: String {
        guard let changedFiles else { return "" }
        let count = changedFiles == 1 ? "1 file" : "\(changedFiles) files"
        return "\(count) of the old copy changed after the move. Removing it loses those changes. Type the name again to remove it anyway."
    }

    /// "Remove" is on: `typed` is the name exactly, and after a refusal of
    /// a changed copy `typedAgain` is the name too, and nothing is on its way.
    public var canRemove: Bool {
        guard !workspaceName.isEmpty, typed == workspaceName, !isRemoving else { return false }
        return changedFiles == nil || typedAgain == workspaceName
    }

    /// `even_if_changed` of the next send: true only after the second typed
    /// confirmation was asked (7.12).
    public var evenIfChanged: Bool {
        changedFiles != nil && !workspaceName.isEmpty && typedAgain == workspaceName
    }

    /// Takes the refusal of the host: for an old copy, `FAILED_PRECONDITION`
    /// "the old copy changed after the move: <n> files" sets `changedFiles`
    /// (and clears `typedAgain`); any other refusal goes into `error`.
    /// `isRemoving` ends.
    public mutating func refused(_ error: CommandError) {
        isRemoving = false
        // The one text of a host that the app reads: the fixed start of the
        // refusal of 7.12. Everything else of a host is shown as it came.
        let start = "the old copy changed after the move: "
        if kind == .oldCopy, error.code == .failedPrecondition, error.message.hasPrefix(start),
            let count = Int(error.message.dropFirst(start.count).prefix(while: \.isNumber))
        {
            changedFiles = count
            typedAgain = ""
            self.error = ""
        } else {
            self.error = error.message
        }
    }
}

/// What the owner did in the sheet. The view sends it and changes nothing.
public enum OldCopyAction: Equatable, Sendable {
    case typed(String)
    case typedAgain(String)
    /// "Remove", with the name as typed and `even_if_changed`.
    case remove(name: String, evenIfChanged: Bool)
    case cancel
}

public enum OldCopyID {
    public static let heading = "oldCopy.heading"
    public static let text = "oldCopy.text"
    public static let name = "oldCopy.name"
    public static let second = "oldCopy.second"
    public static let nameAgain = "oldCopy.nameAgain"
    public static let problem = "oldCopy.problem"
    public static let remove = "oldCopy.remove"
    public static let cancel = "oldCopy.cancel"
}

/// A button of the sheet, as `DeleteWorkspaceSheet` draws its own: no
/// border, a dark pill. The button that destroys has `del` behind and its
/// word in `bg`; off, `raised` behind and the word in `mute`.
@MainActor
private final class OldCopyButton: NSButton {
    var onPress: (@MainActor () -> Void)?
    private let destructive: Bool

    init(destructive: Bool) {
        self.destructive = destructive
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
        fatalError("OldCopyButton is made in code")
    }

    override var isFlipped: Bool { true }

    func show(_ title: String, enabled: Bool) {
        self.title = title
        isEnabled = enabled
        let background: NSColor
        let foreground: NSColor
        if destructive {
            background = enabled ? Theme.Color.del : Theme.Color.raised
            foreground = enabled ? Theme.Color.bg : Theme.Color.mute
        } else {
            background = Theme.Color.raised
            foreground = enabled ? Theme.Color.text : Theme.Color.mute
        }
        layer?.backgroundColor = background.cgColor
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium), .foregroundColor: foreground])
    }

    @objc private func fire() {
        onPress?()
    }
}

/// The sheet, in the look of `DeleteWorkspaceSheet`: the heading (`title`),
/// what the removal does, the field of the name, and after a refusal of a
/// changed copy the second text and a second field; "Remove" (enabled as
/// `canRemove`, `del` behind) and "Cancel". "Dumb": typing and clicks send
/// actions; the model decides.
@MainActor
public final class OldCopyView: NSView {
    public static var size: NSSize {
        NSSize(width: 440, height: 280)
    }

    /// The height that the content needs: the size of the delete sheet, more
    /// when the second text and field show.
    public var neededHeight: CGFloat {
        guard model.changedFiles != nil else { return Self.size.height }
        let content = Self.size.width - 2 * Theme.Sheet.padding
        return Self.size.height + Theme.Sheet.gap + Self.height(of: model.secondText, width: content)
            + Theme.Sheet.labelGap + Theme.Sheet.fieldHeight + (model.error.isEmpty ? 0 : Theme.Sheet.gap + Theme.Sheet.textLineHeight)
    }

    /// A new value never sends an action. A field follows the model only
    /// when that part of the model changed, so what the owner typed stays.
    public var model: OldCopyModel {
        didSet {
            // Write a field only when it differs, so the caret of a typing owner stays.
            if nameField.stringValue != model.typed { nameField.stringValue = model.typed }
            if againField.stringValue != model.typedAgain { againField.stringValue = model.typedAgain }
            refresh()
            needsLayout = true
        }
    }

    public var onAction: ((OldCopyAction) -> Void)?

    private let headingLabel = shellLabel("", font: Theme.Font.ui(Theme.Sheet.titleSize, .semibold), color: Theme.Color.text)
    private let textLabel = NSTextField(labelWithString: "")
    private let nameLabel = shellLabel(
        "Type the name of the workspace to remove it", font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.soft)
    private let secondLabel = NSTextField(labelWithString: "")
    private let problemLabel = shellLabel("", font: Theme.Font.ui(Theme.Sheet.problemSize), color: Theme.Color.del)
    private let nameBox = OldCopyView.makeFieldBox()
    private let againBox = OldCopyView.makeFieldBox()
    private let nameField = OldCopyView.makeField()
    private let againField = OldCopyView.makeField()
    private let removeButton = OldCopyButton(destructive: true)
    private let cancelButton = OldCopyButton(destructive: false)

    public init(model: OldCopyModel) {
        self.model = model
        super.init(frame: NSRect(origin: .zero, size: OldCopyView.size))

        headingLabel.identifier = NSUserInterfaceItemIdentifier(OldCopyID.heading)
        headingLabel.lineBreakMode = .byTruncatingMiddle
        textLabel.identifier = NSUserInterfaceItemIdentifier(OldCopyID.text)
        nameField.identifier = NSUserInterfaceItemIdentifier(OldCopyID.name)
        secondLabel.identifier = NSUserInterfaceItemIdentifier(OldCopyID.second)
        againField.identifier = NSUserInterfaceItemIdentifier(OldCopyID.nameAgain)
        problemLabel.identifier = NSUserInterfaceItemIdentifier(OldCopyID.problem)
        removeButton.identifier = NSUserInterfaceItemIdentifier(OldCopyID.remove)
        cancelButton.identifier = NSUserInterfaceItemIdentifier(OldCopyID.cancel)
        for label in [textLabel, secondLabel] {
            label.lineBreakMode = .byWordWrapping
            label.maximumNumberOfLines = 0
            label.cell?.wraps = true
        }
        nameField.setAccessibilityLabel(nameLabel.stringValue)
        againField.setAccessibilityLabel("Type the name again to remove it anyway")
        nameField.placeholderString = model.workspaceName
        againField.placeholderString = model.workspaceName
        nameField.stringValue = model.typed
        againField.stringValue = model.typedAgain

        // Typing only reports. The model decides what it means.
        NotificationCenter.default.addObserver(
            self, selector: #selector(nameChanged), name: NSControl.textDidChangeNotification, object: nameField)
        NotificationCenter.default.addObserver(
            self, selector: #selector(againChanged), name: NSControl.textDidChangeNotification, object: againField)

        removeButton.onPress = { [weak self] in
            guard let self, self.model.canRemove else { return }
            self.onAction?(.remove(name: self.model.typed, evenIfChanged: self.model.evenIfChanged))
        }
        cancelButton.onPress = { [weak self] in
            guard let self, !self.model.isRemoving else { return }
            self.onAction?(.cancel)
        }

        nameBox.addSubview(nameField)
        againBox.addSubview(againField)
        for view in [headingLabel, textLabel, nameLabel, nameBox, secondLabel, againBox, problemLabel, removeButton, cancelButton] {
            addSubview(view)
        }
        refresh()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("this view is made in code")
    }

    public override var isFlipped: Bool { true }

    public override func draw(_ dirtyRect: NSRect) {
        Theme.Color.surface.setFill()
        dirtyRect.fill()
    }

    // MARK: - From the model

    private func refresh() {
        let asksAgain = model.changedFiles != nil
        headingLabel.stringValue = model.title
        textLabel.attributedStringValue = OldCopyView.paragraph(model.bodyText, color: Theme.Color.body)
        secondLabel.attributedStringValue = OldCopyView.paragraph(model.secondText, color: Theme.Color.body)
        secondLabel.isHidden = !asksAgain
        againBox.isHidden = !asksAgain
        problemLabel.stringValue = model.error
        problemLabel.isHidden = model.error.isEmpty
        setFrameSize(NSSize(width: Self.size.width, height: neededHeight))
        removeButton.show(model.isRemoving ? "Removing…" : "Remove", enabled: model.canRemove)
        cancelButton.show("Cancel", enabled: !model.isRemoving)
    }

    @objc private func nameChanged() {
        onAction?(.typed(nameField.stringValue))
    }

    @objc private func againChanged() {
        onAction?(.typedAgain(againField.stringValue))
    }

    // MARK: - Layout

    public override func layout() {
        super.layout()
        let pad = Theme.Sheet.padding
        let content = max(0, bounds.width - 2 * pad)

        var y = pad
        headingLabel.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.titleHeight)
        y += Theme.Sheet.titleHeight + Theme.Sheet.titleBottom

        let textHeight = OldCopyView.height(of: model.bodyText, width: content)
        textLabel.frame = NSRect(x: pad, y: y, width: content, height: textHeight)
        y += textHeight + Theme.Sheet.gap

        nameLabel.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.labelHeight)
        y += Theme.Sheet.labelHeight + Theme.Sheet.labelGap
        place(nameBox, nameField, y: y, width: content)
        y += Theme.Sheet.fieldHeight

        if model.changedFiles != nil {
            y += Theme.Sheet.gap
            let height = OldCopyView.height(of: model.secondText, width: content)
            secondLabel.frame = NSRect(x: pad, y: y, width: content, height: height)
            y += height + Theme.Sheet.labelGap
            place(againBox, againField, y: y, width: content)
            y += Theme.Sheet.fieldHeight
        }
        if !problemLabel.isHidden {
            problemLabel.frame = NSRect(x: pad, y: y + Theme.Sheet.gap, width: content, height: Theme.Sheet.textLineHeight)
        }

        let buttonsY = bounds.height - pad - Theme.Sheet.buttonHeight
        let removeWidth = buttonWidth(removeButton.title)
        removeButton.frame = NSRect(
            x: bounds.width - pad - removeWidth, y: buttonsY, width: removeWidth, height: Theme.Sheet.buttonHeight)
        let cancelWidth = buttonWidth("Cancel")
        cancelButton.frame = NSRect(
            x: removeButton.frame.minX - Theme.Sheet.buttonGap - cancelWidth, y: buttonsY,
            width: cancelWidth, height: Theme.Sheet.buttonHeight)
    }

    private func place(_ box: NSView, _ field: NSTextField, y: CGFloat, width: CGFloat) {
        box.frame = NSRect(x: Theme.Sheet.padding, y: y, width: width, height: Theme.Sheet.fieldHeight)
        let height = min(Theme.Sheet.fieldHeight, fittedSize(field).height)
        field.frame = NSRect(
            x: Theme.Sheet.fieldPaddingX, y: (Theme.Sheet.fieldHeight - height) / 2,
            width: max(0, width - 2 * Theme.Sheet.fieldPaddingX), height: height)
    }

    private func buttonWidth(_ title: String) -> CGFloat {
        shellTextSize(title, font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium)).width + Theme.Sheet.buttonPaddingX * 2
    }

    // MARK: - The controls

    private static func paragraphStyle() -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = Theme.Sheet.textLineHeight
        style.maximumLineHeight = Theme.Sheet.textLineHeight
        return style
    }

    private static func paragraph(_ text: String, color: NSColor) -> NSAttributedString {
        NSAttributedString(
            string: text,
            attributes: [.font: Theme.Font.ui(Theme.Sheet.textSize), .foregroundColor: color, .paragraphStyle: paragraphStyle()])
    }

    private static func height(of text: String, width: CGFloat) -> CGFloat {
        let rect = (text as NSString).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: Theme.Font.ui(Theme.Sheet.textSize), .paragraphStyle: paragraphStyle()])
        return ceil(rect.height)
    }

    private static func makeFieldBox() -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = Theme.Color.raised.cgColor
        box.layer?.cornerRadius = Theme.Sheet.fieldRadius
        return box
    }

    private static func makeField() -> NSTextField {
        let field = NSTextField(frame: .zero)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.isEditable = true
        field.isSelectable = true
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.maximumNumberOfLines = 1
        field.lineBreakMode = .byTruncatingTail
        field.font = Theme.Font.ui(Theme.Sheet.textSize)
        field.textColor = Theme.Color.text
        return field
    }
}
