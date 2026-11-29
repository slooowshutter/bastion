import AppKit
import BastionKit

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
    /// Card A926. The close button of the dialog's header.
    public static let dismiss = "oldCopy.dismiss"
}

/// The sheet, card A926: a dialog over the dock window in the language of
/// the web's Settings window (`Theme.Dialog`). The header with the heading
/// (`title`) and its close button; what the removal does; the field of the
/// name under its label; after a refusal of a changed copy the second text,
/// with the dot of a warning, and a second field; the problem; at the foot
/// "Cancel" and "Remove", the button that destroys (enabled as
/// `canRemove`). "Dumb": typing and clicks send actions; the model decides.
@MainActor
public final class OldCopyView: NSView, DialogSizing {
    public static var size: NSSize {
        NSSize(width: width, height: OldCopyView.height(changed: false, second: "", error: false))
    }

    /// The height that the content needs: more when the second text and
    /// field show, and with a problem.
    public var neededHeight: CGFloat {
        Self.height(changed: model.changedFiles != nil, second: model.secondText, error: !model.error.isEmpty, body: model.bodyText)
    }

    var dialogHeight: CGFloat { neededHeight }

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

    private let header = DialogHeader(closeID: OldCopyID.dismiss)
    private let textLabel = DialogText.wrapping(size: Theme.Dialog.textSize, color: Theme.Color.soft, line: Theme.Dialog.textLine)
    private let nameLabel = DialogText.label("Type the name of the workspace to remove it", size: SettingsMetrics.labelFont, color: Theme.Color.text)
    private let secondLabel = DialogText.wrapping(size: Theme.Dialog.textSize, color: Theme.Color.text, line: Theme.Dialog.textLine)
    private let problemLabel = DialogText.label("", size: Theme.Dialog.textSize, color: Theme.Color.del)
    private let nameBox: DialogField
    private let againBox: DialogField
    private var nameField: NSTextField { nameBox.field }
    private var againField: NSTextField { againBox.field }
    private let removeButton = DialogButton()
    private let cancelButton = DialogButton()

    public init(model: OldCopyModel) {
        self.model = model
        nameBox = DialogField(placeholder: model.workspaceName)
        againBox = DialogField(placeholder: model.workspaceName)
        super.init(frame: NSRect(origin: .zero, size: OldCopyView.size))

        header.titleField.identifier = NSUserInterfaceItemIdentifier(OldCopyID.heading)
        header.closeButton.onPress = { [weak self] in
            guard let self, !self.model.isRemoving else { return }
            self.onAction?(.cancel)
        }
        textLabel.identifier = NSUserInterfaceItemIdentifier(OldCopyID.text)
        nameField.identifier = NSUserInterfaceItemIdentifier(OldCopyID.name)
        secondLabel.identifier = NSUserInterfaceItemIdentifier(OldCopyID.second)
        againField.identifier = NSUserInterfaceItemIdentifier(OldCopyID.nameAgain)
        problemLabel.identifier = NSUserInterfaceItemIdentifier(OldCopyID.problem)
        removeButton.identifier = NSUserInterfaceItemIdentifier(OldCopyID.remove)
        cancelButton.identifier = NSUserInterfaceItemIdentifier(OldCopyID.cancel)
        nameField.setAccessibilityLabel(nameLabel.stringValue)
        againField.setAccessibilityLabel("Type the name again to remove it anyway")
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

        for view in [header, textLabel, nameLabel, nameBox, secondLabel, againBox, problemLabel, removeButton, cancelButton] {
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
        DialogGround.draw(bounds, footLine: nil)
        guard model.changedFiles != nil, !secondLabel.frame.isEmpty else { return }
        // The second question is a warning: the dot of the web's states, in amber.
        let dot = Theme.Dialog.dot
        Theme.Color.amber.setFill()
        NSBezierPath(
            ovalIn: NSRect(
                x: SettingsMetrics.pageInset + (Theme.Dialog.markSlot - dot) / 2, y: secondLabel.frame.minY + (Theme.Dialog.textLine - dot) / 2, width: dot,
                height: dot)
        ).fill()
    }

    // MARK: - From the model

    private func refresh() {
        let asksAgain = model.changedFiles != nil
        header.titleField.stringValue = model.title
        textLabel.set(model.bodyText)
        secondLabel.set(model.secondText)
        secondLabel.isHidden = !asksAgain
        againBox.isHidden = !asksAgain
        problemLabel.stringValue = model.error
        problemLabel.isHidden = model.error.isEmpty
        setFrameSize(NSSize(width: Self.size.width, height: neededHeight))
        removeButton.show(title: model.isRemoving ? "Removing…" : "Remove", style: .destructive, enabled: model.canRemove)
        cancelButton.show(title: "Cancel", style: .normal, enabled: !model.isRemoving)
        needsDisplay = true
        // The overlay sizes the dialog from what it shows.
        superview?.needsLayout = true
    }

    @objc private func nameChanged() {
        onAction?(.typed(nameField.stringValue))
    }

    @objc private func againChanged() {
        onAction?(.typedAgain(againField.stringValue))
    }

    // MARK: - Layout

    /// The width of the dialog, and its column of text.
    private static let width: CGFloat = 480
    private static var column: CGFloat { width - 2 * SettingsMetrics.pageInset }
    private static var noteX: CGFloat { Theme.Dialog.markSlot + Theme.Dialog.markGap }

    /// The height of the dialog for its texts.
    private static func height(changed: Bool, second: String, error: Bool, body: String = OldCopyView.longestBody) -> CGFloat {
        var height = SettingsMetrics.header + SettingsMetrics.pageTop
        height += paragraphHeight(body, color: Theme.Color.soft, width: column) + SettingsMetrics.rowPadding + SettingsMetrics.rowPadding
        height += SettingsMetrics.labelLeading + SettingsMetrics.headingBottom + Theme.Dialog.fieldHeight
        if changed {
            height += SettingsMetrics.headingTop - SettingsMetrics.rowPadding
            height += paragraphHeight(second, color: Theme.Color.text, width: column - noteX) + SettingsMetrics.rowPadding + Theme.Dialog.fieldHeight
        }
        if error { height += SettingsMetrics.rowPadding + Theme.Dialog.textLine }
        return height + SettingsMetrics.rowPadding + DialogGround.foot
    }

    /// The longer of the two bodies, for the size of a sheet with no model.
    private static let longestBody =
        "This removes the old copy of a workspace from the host: its folder, and its chats and checkpoints there. The moved workspace is not touched. Its branch stays. This cannot be undone."

    private static func paragraphHeight(_ text: String, color: NSColor, width: CGFloat) -> CGFloat {
        DialogText.height(
            DialogText.attributed(text, font: DialogText.font(Theme.Dialog.textSize), color: color, line: Theme.Dialog.textLine), width: width,
            line: Theme.Dialog.textLine)
    }

    public override func layout() {
        super.layout()
        header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: SettingsMetrics.header)
        let pad = SettingsMetrics.pageInset
        let content = max(0, bounds.width - 2 * pad)

        var y = SettingsMetrics.header + SettingsMetrics.pageTop
        let textHeight = textLabel.height(forWidth: content)
        textLabel.frame = NSRect(x: pad, y: y, width: content, height: textHeight)
        y += textHeight + 2 * SettingsMetrics.rowPadding

        let label = fittedSize(nameLabel)
        nameLabel.frame = NSRect(x: pad, y: y + ((SettingsMetrics.labelLeading - label.height) / 2).rounded(), width: content, height: label.height)
        y += SettingsMetrics.labelLeading + SettingsMetrics.headingBottom
        nameBox.frame = NSRect(x: pad, y: y, width: content, height: Theme.Dialog.fieldHeight)
        y += Theme.Dialog.fieldHeight

        if model.changedFiles != nil {
            y += SettingsMetrics.headingTop - SettingsMetrics.rowPadding
            let x = pad + Self.noteX
            let height = secondLabel.height(forWidth: content - Self.noteX)
            secondLabel.frame = NSRect(x: x, y: y, width: content - Self.noteX, height: height)
            y += height + SettingsMetrics.rowPadding
            againBox.frame = NSRect(x: pad, y: y, width: content, height: Theme.Dialog.fieldHeight)
            y += Theme.Dialog.fieldHeight
        } else {
            secondLabel.frame = .zero
            againBox.frame = .zero
        }
        if !problemLabel.isHidden {
            let text = fittedSize(problemLabel)
            problemLabel.frame = NSRect(
                x: pad, y: y + SettingsMetrics.rowPadding + ((Theme.Dialog.textLine - text.height) / 2).rounded(), width: content, height: text.height)
        }

        let buttonsY = bounds.height - SettingsMetrics.pageInset - SettingsMetrics.buttonHeight
        let removeWidth = max(DialogButton.width(of: "Remove", style: .destructive), DialogButton.width(of: "Removing…", style: .destructive))
        removeButton.frame = NSRect(x: bounds.width - pad - removeWidth, y: buttonsY, width: removeWidth, height: SettingsMetrics.buttonHeight)
        let cancelWidth = DialogButton.width(of: "Cancel")
        cancelButton.frame = NSRect(
            x: removeButton.frame.minX - SettingsMetrics.buttonSpacing - cancelWidth, y: buttonsY, width: cancelWidth, height: SettingsMetrics.buttonHeight)
    }
}
