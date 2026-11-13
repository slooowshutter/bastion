import AppKit
import PitwallKit

// Card A30b. The archived workspaces in the open rail, with "Restore" and
// "Delete", and the sheet that deletes one after its name was typed.
// Every size, font and color is in `Theme.Review`, `Theme.Sheet` and
// `Theme.Color`. CONTRACTS-6.md 7.5 and 7.6,
// `design/reference/v15-rail-open.png` (the groups of the list).

/// One archived workspace of the list.
public struct ArchivedRow: Equatable, Sendable, Identifiable {
    public enum State: Equatable, Sendable {
        /// Archived. It can be restored and deleted.
        case archived
        /// A restore runs (the workspace state `RESTORING` with no error).
        case restoring
        /// A delete runs.
        case deleting
        /// The last restore or delete failed. The text says why. Both
        /// buttons are on again (a restore that stopped goes on from its step).
        case failed(String)
    }

    /// The workspace ID.
    public var id: String
    public var name: String
    /// When it was archived, as the row writes it (`dateText`).
    public var date: String
    public var state: State

    public init(id: String, name: String, date: String, state: State = .archived) {
        self.id = id
        self.name = name
        self.date = date
        self.state = state
    }

    /// `Workspace.archived_ms` for a row: the day and the short month
    /// ("12 Nov", the format `d MMM` of a `DateFormatter` with this time
    /// zone and this locale); with the year when it is not the year of
    /// `now` ("12 Nov 2025", `d MMM yyyy`). 0: empty.
    public static func dateText(archivedMs: UInt64, now: Date, timeZone: TimeZone, locale: Locale) -> String {
        guard archivedMs != 0 else { return "" }
        let date = Date(timeIntervalSince1970: Double(archivedMs) / 1000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateFormat = sameYear ? "d MMM" : "d MMM yyyy"
        return formatter.string(from: date)
    }
}

public enum ArchivedListAction: Equatable, Sendable {
    /// "Restore": `restore_workspace` of this workspace.
    case restore(String)
    /// "Delete": the owner of the view shows the delete sheet.
    case delete(String)
}

public enum ArchivedListID {
    /// The head of the group and its count.
    public static let head = "archived.head"
    public static let count = "archived.count"
    /// The row of a workspace, its name, its small text and its two
    /// buttons, by the workspace ID.
    public static func row(_ id: String) -> String { "archived.row.\(id)" }
    public static func name(_ id: String) -> String { "archived.name.\(id)" }
    public static func meta(_ id: String) -> String { "archived.meta.\(id)" }
    public static func restore(_ id: String) -> String { "archived.restore.\(id)" }
    public static func delete(_ id: String) -> String { "archived.delete.\(id)" }
}

/// The group "Archived" of the open rail: a head and one row for each
/// archived workspace. Its owner puts it under the list of workspaces, as
/// wide as the list. The view is "dumb", draws nothing behind itself, and
/// lays out with no window on the screen. With no row it is empty and
/// `preferredHeight` is 0.
///
/// From the top:
/// 1. `groupTop`, then **the head**, `groupHeadHeight` high, with
///    `groupHeadPaddingX` at each side: "Archived" (`ArchivedListID.head`)
///    at the left in `Theme.Font.ui(groupHeadSize, .medium)`, `mute`, and
///    the count of rows (`ArchivedListID.count`) at the right in the same
///    size, `faint`. Then `groupHeadBottom`.
/// 2. **The rows**, each `railRowHeight` high, with corners of `rowRadius`
///    and `hoverWash` behind while the pointer is over it. A row
///    (`ArchivedListID.row(id)`) has `railRowPaddingX` at each side and
///    `railRowGap` between its parts. From the left: a round dot of
///    `railRowDot` in `faint`, and the name (`ArchivedListID.name(id)`,
///    empty: "New workspace") in `Theme.Font.ui(railRowSize)`, `soft`, cut
///    with "…". From the right, in `Theme.Font.ui(railRowMetaSize)`:
///    - `.archived`: "Delete" (`ArchivedListID.delete(id)`, medium, `del`),
///      "Restore" (`ArchivedListID.restore(id)`, medium, `text`), and the
///      date (`ArchivedListID.meta(id)`, `mute`; no label for an empty date).
///    - `.restoring`: only the small text "Restoring…" (`mute`).
///    - `.deleting`: only the small text "Deleting…" (`mute`).
///    - `.failed(text)`: the two buttons, and the text of the failure as
///      the small text, in `del`, cut with "…", with the whole text as
///      its tooltip.
///
///    The two buttons are borderless text buttons (`NSControl`). They
///    send `.restore(id)` and `.delete(id)`. The name is never cut before
///    the small text is; the buttons are never cut.
@MainActor
public final class ArchivedListView: NSView {
    public var rows: [ArchivedRow] {
        get { storedRows }
        set {
            storedRows = newValue
            rebuild()
            invalidateIntrinsicContentSize()
        }
    }

    public var onAction: (@MainActor (ArchivedListAction) -> Void)?

    private var storedRows: [ArchivedRow]

    private let headLabel = shellLabel("Archived", font: Theme.Font.ui(Theme.Review.groupHeadSize, .medium), color: Theme.Color.mute)
    private let countLabel = shellLabel("", font: Theme.Font.ui(Theme.Review.groupHeadSize, .medium), color: Theme.Color.faint)
    private var rowViews: [ArchivedRowViews] = []

    public init(rows: [ArchivedRow]) {
        storedRows = rows
        super.init(frame: .zero)
        headLabel.identifier = NSUserInterfaceItemIdentifier(ArchivedListID.head)
        countLabel.identifier = NSUserInterfaceItemIdentifier(ArchivedListID.count)
        addSubview(headLabel)
        addSubview(countLabel)
        rebuild()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("ArchivedListView is made in code")
    }

    public override var isFlipped: Bool { true }

    /// With rows: `groupTop` + `groupHeadHeight` + `groupHeadBottom` + the
    /// count of rows times `railRowHeight`. With none: 0. The view calls
    /// `invalidateIntrinsicContentSize()` when it changes, and
    /// `intrinsicContentSize.height` is this value.
    public var preferredHeight: CGFloat {
        guard !storedRows.isEmpty else { return 0 }
        return Theme.Review.groupTop + Theme.Review.groupHeadHeight + Theme.Review.groupHeadBottom
            + CGFloat(storedRows.count) * Theme.Review.railRowHeight
    }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: preferredHeight)
    }

    // MARK: - The rows

    private func rebuild() {
        for row in rowViews {
            row.box.removeFromSuperview()
        }
        rowViews.removeAll()
        let empty = storedRows.isEmpty
        headLabel.isHidden = empty
        countLabel.isHidden = empty
        countLabel.stringValue = "\(storedRows.count)"
        for row in storedRows {
            let views = makeRow(row)
            addSubview(views.box)
            rowViews.append(views)
        }
        needsLayout = true
    }

    private func makeRow(_ row: ArchivedRow) -> ArchivedRowViews {
        let box = ArchivedRowBox()
        box.identifier = NSUserInterfaceItemIdentifier(ArchivedListID.row(row.id))

        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.backgroundColor = Theme.Color.faint.cgColor
        dot.layer?.cornerRadius = Theme.Review.railRowDot / 2

        let name = shellLabel("", font: Theme.Font.ui(Theme.Review.railRowSize), color: Theme.Color.soft)
        name.identifier = NSUserInterfaceItemIdentifier(ArchivedListID.name(row.id))

        let meta = shellLabel("", font: Theme.Font.ui(Theme.Review.railRowMetaSize), color: Theme.Color.mute)
        meta.identifier = NSUserInterfaceItemIdentifier(ArchivedListID.meta(row.id))

        let restore = makeRowButton(title: "Restore", color: Theme.Color.text, id: ArchivedListID.restore(row.id))
        restore.onPress = { [weak self] in self?.onAction?(.restore(row.id)) }

        let delete = makeRowButton(title: "Delete", color: Theme.Color.del, id: ArchivedListID.delete(row.id))
        delete.onPress = { [weak self] in self?.onAction?(.delete(row.id)) }

        for view in [dot, name, meta, restore, delete] {
            box.addSubview(view)
        }

        let views = ArchivedRowViews(box: box, dot: dot, name: name, meta: meta, restore: restore, delete: delete, row: row)
        update(views)
        return views
    }

    private func makeRowButton(title: String, color: NSColor, id: String) -> ArchivedRowButton {
        let button = ArchivedRowButton(frame: .zero)
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.isBordered = false
        button.setButtonType(.momentaryChange)
        button.focusRingType = .none
        button.font = Theme.Font.ui(Theme.Review.railRowMetaSize, .medium)
        button.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: Theme.Font.ui(Theme.Review.railRowMetaSize, .medium),
                .foregroundColor: color,
            ])
        return button
    }

    private func update(_ views: ArchivedRowViews) {
        let row = views.row
        views.name.stringValue = row.name.isEmpty ? "New workspace" : row.name
        switch row.state {
        case .archived:
            views.restore.isHidden = false
            views.delete.isHidden = false
            views.meta.isHidden = row.date.isEmpty
            views.meta.stringValue = row.date
            views.meta.textColor = Theme.Color.mute
            views.meta.toolTip = nil
        case .restoring:
            views.restore.isHidden = true
            views.delete.isHidden = true
            views.meta.isHidden = false
            views.meta.stringValue = "Restoring…"
            views.meta.textColor = Theme.Color.mute
            views.meta.toolTip = nil
        case .deleting:
            views.restore.isHidden = true
            views.delete.isHidden = true
            views.meta.isHidden = false
            views.meta.stringValue = "Deleting…"
            views.meta.textColor = Theme.Color.mute
            views.meta.toolTip = nil
        case .failed(let text):
            views.restore.isHidden = false
            views.delete.isHidden = false
            views.meta.isHidden = false
            views.meta.stringValue = text
            views.meta.textColor = Theme.Color.del
            views.meta.toolTip = text
        }
    }

    // MARK: - Layout

    public override func layout() {
        super.layout()
        let width = bounds.width
        if !storedRows.isEmpty {
            let headSize = fittedSize(headLabel)
            headLabel.frame = NSRect(
                x: Theme.Review.groupHeadPaddingX,
                y: Theme.Review.groupTop + (Theme.Review.groupHeadHeight - headSize.height) / 2,
                width: headSize.width, height: headSize.height)
            let countSize = fittedSize(countLabel)
            countLabel.frame = NSRect(
                x: width - Theme.Review.groupHeadPaddingX - countSize.width,
                y: Theme.Review.groupTop + (Theme.Review.groupHeadHeight - countSize.height) / 2,
                width: countSize.width, height: countSize.height)
        }
        var y = Theme.Review.groupTop + Theme.Review.groupHeadHeight + Theme.Review.groupHeadBottom
        for views in rowViews {
            views.box.frame = NSRect(x: 0, y: y, width: width, height: Theme.Review.railRowHeight)
            layoutRow(views)
            y += Theme.Review.railRowHeight
        }
    }

    private func layoutRow(_ views: ArchivedRowViews) {
        let height = views.box.bounds.height
        let width = views.box.bounds.width
        let pad = Theme.Review.railRowPaddingX
        let gap = Theme.Review.railRowGap

        let dotSize = Theme.Review.railRowDot
        views.dot.frame = NSRect(x: pad, y: (height - dotSize) / 2, width: dotSize, height: dotSize)

        var cursor = width - pad
        if !views.delete.isHidden {
            let size = buttonSize("Delete")
            views.delete.frame = NSRect(x: cursor - size.width, y: (height - size.height) / 2, width: size.width, height: size.height)
            cursor = views.delete.frame.minX - gap
        }
        if !views.restore.isHidden {
            let size = buttonSize("Restore")
            views.restore.frame = NSRect(x: cursor - size.width, y: (height - size.height) / 2, width: size.width, height: size.height)
            cursor = views.restore.frame.minX - gap
        }

        let nameX = pad + dotSize + gap
        let nameSize = fittedSize(views.name)
        // The name keeps its whole text; the small text gives it the room.
        let nameWidth = min(nameSize.width, max(0, cursor - gap - nameX))
        views.name.frame = NSRect(x: nameX, y: (height - nameSize.height) / 2, width: nameWidth, height: nameSize.height)
        let nameEnd = nameX + nameWidth

        if !views.meta.isHidden {
            let metaSize = fittedSize(views.meta)
            let metaWidth = min(metaSize.width, max(0, cursor - gap - nameEnd))
            views.meta.frame = NSRect(x: cursor - metaWidth, y: (height - metaSize.height) / 2, width: metaWidth, height: metaSize.height)
        }
    }

    private func buttonSize(_ title: String) -> NSSize {
        shellTextSize(title, font: Theme.Font.ui(Theme.Review.railRowMetaSize, .medium))
    }
}

/// The views of one row, so the list places them in `layout`.
@MainActor
private final class ArchivedRowViews {
    let box: ArchivedRowBox
    let dot: NSView
    let name: NSTextField
    let meta: NSTextField
    let restore: NSButton
    let delete: NSButton
    let row: ArchivedRow

    init(box: ArchivedRowBox, dot: NSView, name: NSTextField, meta: NSTextField, restore: NSButton, delete: NSButton, row: ArchivedRow) {
        self.box = box
        self.dot = dot
        self.name = name
        self.meta = meta
        self.restore = restore
        self.delete = delete
        self.row = row
    }
}

/// The box of one row: the `hoverWash` behind it while the pointer is over.
@MainActor
private final class ArchivedRowBox: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = Theme.Review.rowRadius
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ArchivedRowBox is made in code")
    }

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        addTrackingArea(NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = Theme.Color.hoverWash.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = nil
    }
}

/// A borderless text button of a row. It reports a press and never changes
/// itself: the owner sets what shows from the model.
@MainActor
private final class ArchivedRowButton: NSButton {
    var onPress: (@MainActor () -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ArchivedRowButton is made in code")
    }

    override var isFlipped: Bool { true }

    @objc private func fire() {
        onPress?()
    }
}

// MARK: - The delete sheet

/// What the delete sheet shows.
public struct DeleteWorkspaceModel: Equatable, Sendable {
    /// The name that the owner must type.
    public var workspaceName = ""
    /// `delete_workspace` is on its way.
    public var isDeleting = false
    /// Why the host refused. Empty: it did not.
    public var error = ""

    public init() {}
}

public enum DeleteWorkspaceAction: Equatable, Sendable {
    /// "Delete": the name as it was typed, for `delete_workspace`.
    case delete(name: String)
    case cancel
}

public enum DeleteWorkspaceID {
    public static let heading = "delete.heading"
    public static let text = "delete.text"
    public static let label = "delete.label"
    /// The text field of the name.
    public static let name = "delete.name"
    public static let problem = "delete.problem"
    public static let delete = "delete.delete"
    public static let cancel = "delete.cancel"
}

/// A button of the delete sheet: no border, a dark pill in
/// `Theme.Sheet`. The button that destroys has `del` behind and its word
/// in `bg`; off, `raised` behind and the word in `mute`. It reports a press
/// and never changes `isEnabled` itself: the owner does.
@MainActor
private final class DeleteSheetButton: NSButton {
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
        fatalError("DeleteSheetButton is made in code")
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
            attributes: [
                .font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium),
                .foregroundColor: foreground,
            ])
    }

    @objc private func fire() {
        onPress?()
    }
}

/// The delete sheet: a view of `DeleteWorkspaceSheet.size`, on `surface`,
/// with `Theme.Sheet.padding` around. Delete is only for an archived
/// workspace, with its name typed (CONTRACTS-6.md decision 16). From the top:
/// 1. The heading (`DeleteWorkspaceID.heading`): "Delete <workspaceName>?",
///    as the title of a sheet, cut in its middle. Then `titleBottom`.
/// 2. The text (`DeleteWorkspaceID.text`): `DeleteWorkspaceSheet.warning`,
///    in `Theme.Font.ui(textSize)`, `body`, the line height
///    `textLineHeight`, on as many lines as it needs.
/// 3. `gap`, the label (`DeleteWorkspaceID.label`): "Type the name of the
///    workspace to delete it" (`Theme.Font.ui(textSize)`, `soft`,
///    `labelHeight` high), `labelGap`, and a field as the fields of the
///    sheets (`fieldHeight`, `raised`, corners of `fieldRadius`) with the
///    text field `DeleteWorkspaceID.name` inside it, `fieldPaddingX` from
///    each side: empty at the start, its placeholder is the name of the
///    workspace.
/// 4. When `error` is not empty: `gap`, and the problem
///    (`DeleteWorkspaceID.problem`) in `Theme.Font.ui(problemSize)`,
///    `del`, cut with "…".
/// 5. At the bottom right: "Delete" (`DeleteWorkspaceID.delete`, a button
///    that destroys) and, `buttonGap` to its left, "Cancel"
///    (`DeleteWorkspaceID.cancel`).
///
/// "Delete" is enabled only while the text of the field is exactly
/// `workspaceName` (every character, with no trimming and with regard to
/// case), the name is not empty, and `isDeleting` is false. While
/// `isDeleting` it reads "Deleting…". A click on it sends `.delete(name:)`
/// with the typed text. "Cancel" sends `.cancel`; it is not enabled while
/// `isDeleting`. A change of the field is heard by its notification
/// `NSControl.textDidChangeNotification` and by its action; both only
/// look at the button again, and send nothing (Return deletes nothing).
@MainActor
public final class DeleteWorkspaceSheet: NSView {
    public static let size = NSSize(width: 440, height: 280)

    /// What a delete removes (CONTRACTS-6.md 7.6).
    public static let warning =
        "This removes the workspace, its chats, its checkpoints and the files that were kept with its archive. Its branch stays. This cannot be undone."

    /// A new value never sends an action and keeps what the owner typed.
    public var model: DeleteWorkspaceModel {
        get { storedModel }
        set {
            storedModel = newValue
            refresh()
            needsLayout = true
        }
    }

    public var onAction: (@MainActor (DeleteWorkspaceAction) -> Void)?

    private var storedModel: DeleteWorkspaceModel

    private let headingLabel = shellLabel("", font: Theme.Font.ui(Theme.Sheet.titleSize, .semibold), color: Theme.Color.text)
    private let warningLabel = DeleteWorkspaceSheet.makeWarningLabel()
    private let nameLabel = shellLabel(
        "Type the name of the workspace to delete it", font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.soft)
    private let problemLabel = shellLabel("", font: Theme.Font.ui(Theme.Sheet.problemSize), color: Theme.Color.del)
    private let fieldBox = DeleteWorkspaceSheet.makeFieldBox()
    private let nameField = DeleteWorkspaceSheet.makeNameField()
    private let deleteButton = DeleteSheetButton(destructive: true)
    private let cancelButton = DeleteSheetButton(destructive: false)

    public init(model: DeleteWorkspaceModel) {
        storedModel = model
        super.init(frame: NSRect(origin: .zero, size: DeleteWorkspaceSheet.size))

        headingLabel.identifier = NSUserInterfaceItemIdentifier(DeleteWorkspaceID.heading)
        headingLabel.lineBreakMode = .byTruncatingMiddle
        warningLabel.identifier = NSUserInterfaceItemIdentifier(DeleteWorkspaceID.text)
        nameLabel.identifier = NSUserInterfaceItemIdentifier(DeleteWorkspaceID.label)
        problemLabel.identifier = NSUserInterfaceItemIdentifier(DeleteWorkspaceID.problem)
        nameField.identifier = NSUserInterfaceItemIdentifier(DeleteWorkspaceID.name)
        deleteButton.identifier = NSUserInterfaceItemIdentifier(DeleteWorkspaceID.delete)
        cancelButton.identifier = NSUserInterfaceItemIdentifier(DeleteWorkspaceID.cancel)

        nameField.target = self
        nameField.action = #selector(fieldChanged)
        NotificationCenter.default.addObserver(
            self, selector: #selector(fieldChanged), name: NSControl.textDidChangeNotification, object: nameField)

        deleteButton.onPress = { [weak self] in
            guard let self, !self.storedModel.isDeleting else { return }
            let typed = self.nameField.stringValue
            guard !self.storedModel.workspaceName.isEmpty, typed == self.storedModel.workspaceName else { return }
            self.onAction?(.delete(name: typed))
        }
        cancelButton.onPress = { [weak self] in self?.onAction?(.cancel) }

        fieldBox.addSubview(nameField)
        for view in [headingLabel, warningLabel, nameLabel, fieldBox, problemLabel, deleteButton, cancelButton] {
            addSubview(view)
        }
        refresh()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("DeleteWorkspaceSheet is made in code")
    }

    public override var isFlipped: Bool { true }

    public override func draw(_ dirtyRect: NSRect) {
        Theme.Color.surface.setFill()
        dirtyRect.fill()
    }

    // MARK: - From the model

    private func refresh() {
        headingLabel.stringValue = "Delete \(storedModel.workspaceName)?"
        nameField.placeholderString = storedModel.workspaceName
        problemLabel.stringValue = storedModel.error
        problemLabel.isHidden = storedModel.error.isEmpty

        let deleting = storedModel.isDeleting
        let typed = nameField.stringValue
        let canDelete = !storedModel.workspaceName.isEmpty && typed == storedModel.workspaceName && !deleting
        deleteButton.show(deleting ? "Deleting…" : "Delete", enabled: canDelete)
        cancelButton.show("Cancel", enabled: !deleting)
    }

    @objc private func fieldChanged() {
        refresh()
        needsLayout = true
    }

    // MARK: - Layout

    public override func layout() {
        super.layout()
        let pad = Theme.Sheet.padding
        let width = bounds.width
        let height = bounds.height
        let content = max(0, width - 2 * pad)

        var y = pad
        headingLabel.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.titleHeight)
        y += Theme.Sheet.titleHeight + Theme.Sheet.titleBottom

        let warningHeight = warningLabelHeight(content)
        warningLabel.frame = NSRect(x: pad, y: y, width: content, height: warningHeight)
        y += warningHeight + Theme.Sheet.gap

        nameLabel.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.labelHeight)
        y += Theme.Sheet.labelHeight + Theme.Sheet.labelGap

        fieldBox.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.fieldHeight)
        let fieldHeight = min(Theme.Sheet.fieldHeight, fittedSize(nameField).height)
        nameField.frame = NSRect(
            x: Theme.Sheet.fieldPaddingX, y: (Theme.Sheet.fieldHeight - fieldHeight) / 2,
            width: max(0, content - 2 * Theme.Sheet.fieldPaddingX), height: fieldHeight)

        let buttonsY = height - pad - Theme.Sheet.buttonHeight
        let deleteWidth = buttonWidth(deleteButton.title)
        deleteButton.frame = NSRect(
            x: width - pad - deleteWidth, y: buttonsY, width: deleteWidth, height: Theme.Sheet.buttonHeight)
        let cancelWidth = buttonWidth("Cancel")
        cancelButton.frame = NSRect(
            x: deleteButton.frame.minX - Theme.Sheet.buttonGap - cancelWidth, y: buttonsY,
            width: cancelWidth, height: Theme.Sheet.buttonHeight)

        if !problemLabel.isHidden {
            problemLabel.frame = NSRect(
                x: pad, y: buttonsY - Theme.Sheet.gap - Theme.Sheet.textLineHeight,
                width: content, height: Theme.Sheet.textLineHeight)
        }
    }

    private func warningLabelHeight(_ content: CGFloat) -> CGFloat {
        let font = Theme.Font.ui(Theme.Sheet.textSize)
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = Theme.Sheet.textLineHeight
        style.maximumLineHeight = Theme.Sheet.textLineHeight
        let rect = (DeleteWorkspaceSheet.warning as NSString).boundingRect(
            with: NSSize(width: content, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font, .paragraphStyle: style])
        return ceil(rect.height)
    }

    private func buttonWidth(_ title: String) -> CGFloat {
        shellTextSize(title, font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium)).width
            + Theme.Sheet.buttonPaddingX * 2
    }

    // MARK: - The controls

    private static func makeWarningLabel() -> NSTextField {
        let field = NSTextField(labelWithString: DeleteWorkspaceSheet.warning)
        field.font = Theme.Font.ui(Theme.Sheet.textSize)
        field.textColor = Theme.Color.body
        field.lineBreakMode = .byWordWrapping
        field.maximumNumberOfLines = 0
        field.cell?.wraps = true
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = Theme.Sheet.textLineHeight
        style.maximumLineHeight = Theme.Sheet.textLineHeight
        field.attributedStringValue = NSAttributedString(
            string: DeleteWorkspaceSheet.warning,
            attributes: [
                .font: Theme.Font.ui(Theme.Sheet.textSize),
                .foregroundColor: Theme.Color.body,
                .paragraphStyle: style,
            ])
        return field
    }

    private static func makeFieldBox() -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = Theme.Color.raised.cgColor
        box.layer?.cornerRadius = Theme.Sheet.fieldRadius
        return box
    }

    private static func makeNameField() -> NSTextField {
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
