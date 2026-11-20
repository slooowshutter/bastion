import AppKit
import PitwallKit

// Card A28a. The sheet that makes a pull request: its title, its body, the
// draft mark, and how many files are not committed. A pull request is made
// only on the owner's click (ARCHITECTURE.md section 9). The words and the
// checks are `PullRequestDraft` (PitwallKit). Every size, font and color is
// in `Theme.Sheet` and `Theme.Color`. CONTRACTS-6.md 5.3.

/// What the pull request sheet shows. Its owner (card A35) makes it.
public struct PullRequestSheetModel: Equatable, Sendable {
    /// What the fields start with: `PullRequestDraft.make(chatTitles:)`.
    public var draft = PullRequestDraft(title: "", body: "", isDraft: false)
    /// The branch of the workspace and the base branch of the project, for
    /// the line under the title of the sheet.
    public var branch = ""
    public var baseBranch = ""
    /// The count of files of the worktree that are not committed.
    public var uncommitted = 0
    /// `create_pull_request` is on its way.
    public var isCreating = false
    /// Why the host refused. Empty: it did not.
    public var error = ""
    /// Card A945c. Not `nil`: the workspace moves or moved, and its host
    /// takes no pull request (CONTRACTS-8.md 7.12). "Create" is off, with
    /// this reason as its tooltip; the fields keep what the owner wrote.
    public var offReason: String?

    public init() {}
}

/// What the owner did in the pull request sheet.
public enum PullRequestSheetAction: Equatable, Sendable {
    /// "Create": the draft as the fields have it, cleaned
    /// (`PullRequestDraft.cleaned`).
    case create(PullRequestDraft)
    case cancel
}

/// The identifiers of the views of the pull request sheet.
public enum PullRequestSheetID {
    public static let heading = "pr.heading"
    /// "<branch> into <baseBranch>".
    public static let branches = "pr.branches"
    /// The text field of the title.
    public static let title = "pr.title"
    /// The `NSTextView` of the body.
    public static let body = "pr.body"
    /// The checkbox "Draft".
    public static let draft = "pr.draft"
    /// The line of files that are not committed.
    public static let uncommitted = "pr.uncommitted"
    /// The line of a problem or of an error.
    public static let problem = "pr.problem"
    public static let create = "pr.create"
    public static let cancel = "pr.cancel"
}

/// The pull request sheet: a view of `PullRequestSheet.size`, on `surface`.
///
/// The view keeps what the owner types (the title, the body, the draft
/// mark): that is its only state. A click sends an action through
/// `onAction`. Every button is an `NSControl`. The view lays out with no
/// window on the screen. A label of one line is as wide as its
/// `fittingSize`, or it cuts its text with "…".
///
/// **The layout**, with `Theme.Sheet.padding` at each side, above and
/// under, from the top:
/// 1. The heading (`PullRequestSheetID.heading`): "New pull request", in
///    `Theme.Font.ui(titleSize, .semibold)`, `text`, a line of `titleHeight`.
/// 2. `labelGap`, then the branches (`PullRequestSheetID.branches`):
///    "<branch> into <baseBranch>" in `Theme.Font.mono(metaSize)`, `mute`,
///    a line of `labelHeight`, cut in its middle when too long. Then
///    `titleBottom`.
/// 3. The label "Title" (`Theme.Font.ui(textSize)`, `soft`, `labelHeight`
///    high), `labelGap`, and the field of the title: `fieldHeight` high,
///    `raised` behind, corners of `fieldRadius`, with inside it,
///    `fieldPaddingX` from each side, a text field with the identifier
///    `PullRequestSheetID.title`: no border, no background, no focus ring,
///    `Theme.Font.ui(textSize)` in `text`. Then `gap`.
/// 4. The label "Description", `labelGap`, and the body: a box that takes
///    all the height that is left, `raised` behind, corners of
///    `fieldRadius`, with inside it a scroll view (a vertical scroller of
///    the overlay style) and an `NSTextView` with the identifier
///    `PullRequestSheetID.body`: plain text (`isRichText` false),
///    `Theme.Font.ui(textSize)` in `text`, the line height
///    `textLineHeight`, no background, `fieldPaddingX` at the sides and 8
///    above and under its text, lines wrap at the width of the box, no
///    automatic quotes, dashes or text replacement. Then `gap`.
/// 5. A row of `buttonHeight`: at the left the checkbox "Draft"
///    (`PullRequestSheetID.draft`: an `NSButton` of the type `.switch`,
///    its title in `Theme.Font.ui(textSize)`, `body`; a click on it
///    changes its state and sends nothing). At the right "Create"
///    (`PullRequestSheetID.create`) and, `buttonGap` to its left, "Cancel"
///    (`PullRequestSheetID.cancel`): buttons of the sheet as `Theme.Sheet`
///    says ("Create" is the main button). While `isCreating`, "Create"
///    reads "Creating…".
/// 6. Between the body and that row, each only when it has a text, each a
///    line of `textLineHeight` in `Theme.Font.ui(textSize)`, cut with "…":
///    the files that are not committed (`PullRequestSheetID.uncommitted`:
///    `PullRequestDraft.uncommittedText(model.uncommitted)`, in `amber`),
///    and the problem (`PullRequestSheetID.problem`, in `del`): `model.error`
///    when it is not empty, else the `text` of the problem of what the
///    fields hold now, but not for an empty title (an empty title only
///    turns "Create" off). The body gives them their room.
///
/// **Create** is enabled when the draft of the fields has no problem
/// (`PullRequestDraft.problem`) and `isCreating` is false. A click sends
/// `.create` with the cleaned draft. "Cancel" sends `.cancel`, also while
/// `isCreating`. The fields cannot be edited while `isCreating`.
///
/// A change of the title is heard by the notification
/// `NSControl.textDidChangeNotification` of the field and by its action; a
/// change of the body by `textDidChange` of the text view. Each one looks
/// at the problem again.
/// A button of the pull request sheet: no border, a dark pill, and a title
/// in `Theme.Sheet.buttonSize`. The main button has `text` behind and its
/// word in `bg`; off, both are `raised` and `mute`. It reports a press
/// through `onPress` and never changes `isEnabled` itself: the owner does.
@MainActor
private final class PullRequestSheetButton: NSButton {
    var onPress: (@MainActor () -> Void)?

    private let isMain: Bool

    init(isMain: Bool) {
        self.isMain = isMain
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = Theme.Sheet.buttonRadius
        layer?.backgroundColor = Theme.Color.raised.cgColor
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PullRequestSheetButton is made in code")
    }

    override var isFlipped: Bool { true }

    /// Shows `title`, in the colors of `enabled`.
    func show(_ title: String, enabled: Bool) {
        self.title = title
        isEnabled = enabled
        let background: NSColor
        let foreground: NSColor
        if isMain {
            background = enabled ? Theme.Color.text : Theme.Color.raised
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
            ]
        )
    }

    @objc private func fire() {
        onPress?()
    }
}

/// The cell of the title: its one line draws at the left of the field and is
/// centered in its height, so the title lines up with the body's text.
@MainActor
private final class PullRequestTitleCell: NSTextFieldCell {
    /// Where the one line draws: the left edge of the field, centered in its
    /// height.
    private func lineRect(for bounds: NSRect) -> NSRect {
        let size = attributedStringValue.size()
        let height = size.height > 0 ? size.height : bounds.height
        return NSRect(x: bounds.minX, y: bounds.midY - height / 2, width: bounds.width, height: height)
    }

    override func titleRect(forBounds bounds: NSRect) -> NSRect { lineRect(for: bounds) }

    override func drawingRect(forBounds bounds: NSRect) -> NSRect { lineRect(for: bounds) }

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        NSAttributedString(
            string: stringValue,
            attributes: [
                .font: font ?? Theme.Font.ui(Theme.Sheet.textSize),
                .foregroundColor: textColor ?? Theme.Color.text,
                .paragraphStyle: style,
            ]
        ).draw(with: lineRect(for: cellFrame), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// The single-line field of the title.
@MainActor
private func pullRequestTitleField() -> NSTextField {
    let field = NSTextField(frame: .zero)
    field.cell = PullRequestTitleCell(textCell: "")
    field.isBordered = false
    field.isBezeled = false
    field.drawsBackground = false
    field.textColor = Theme.Color.text
    field.font = Theme.Font.ui(Theme.Sheet.textSize)
    field.focusRingType = .none
    field.usesSingleLineMode = true
    field.maximumNumberOfLines = 1
    field.lineBreakMode = .byTruncatingTail
    return field
}

/// The text view of the body: plain text, the line height of the sheet, no
/// background, and no automatic quote, dash or text replacement.
@MainActor
private func pullRequestBodyTextView() -> NSTextView {
    let storage = NSTextStorage()
    let manager = NSLayoutManager()
    storage.addLayoutManager(manager)
    let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
    container.lineFragmentPadding = 0
    container.widthTracksTextView = true
    manager.addTextContainer(container)
    let view = NSTextView(frame: .zero, textContainer: container)
    view.isRichText = false
    view.isEditable = true
    view.isSelectable = true
    view.drawsBackground = false
    view.textContainerInset = NSSize(width: Theme.Sheet.fieldPaddingX, height: 8)
    view.isVerticallyResizable = true
    view.isHorizontallyResizable = false
    view.autoresizingMask = [.width]
    view.allowsUndo = true
    view.isAutomaticQuoteSubstitutionEnabled = false
    view.isAutomaticDashSubstitutionEnabled = false
    view.isAutomaticTextReplacementEnabled = false
    view.font = Theme.Font.ui(Theme.Sheet.textSize)
    view.textColor = Theme.Color.text
    view.defaultParagraphStyle = pullRequestBodyStyle()
    view.typingAttributes = pullRequestBodyAttributes()
    return view
}

/// The paragraph style the body writes with: the line height of the sheet.
@MainActor
private func pullRequestBodyStyle() -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    style.minimumLineHeight = Theme.Sheet.textLineHeight
    style.maximumLineHeight = Theme.Sheet.textLineHeight
    return style
}

/// The attributes the body writes with.
@MainActor
private func pullRequestBodyAttributes() -> [NSAttributedString.Key: Any] {
    [
        .font: Theme.Font.ui(Theme.Sheet.textSize),
        .foregroundColor: Theme.Color.text,
        .paragraphStyle: pullRequestBodyStyle(),
    ]
}

/// A dark rounded box behind a field.
@MainActor
private func pullRequestBox() -> NSView {
    let box = NSView()
    box.wantsLayer = true
    box.layer?.backgroundColor = Theme.Color.raised.cgColor
    box.layer?.cornerRadius = Theme.Sheet.fieldRadius
    return box
}

/// The pull request sheet: a view of `PullRequestSheet.size`, on `surface`.
///
/// The view keeps what the owner types (the title, the body, the draft
/// mark): that is its only state. A click sends an action through
/// `onAction`. Every button is an `NSControl`. The view lays out with no
/// window on the screen. A label of one line is as wide as its
/// `fittingSize`, or it cuts its text with "…".
///
/// **The layout**, with `Theme.Sheet.padding` at each side, above and
/// under, from the top:
/// 1. The heading (`PullRequestSheetID.heading`): "New pull request", in
///    `Theme.Font.ui(titleSize, .semibold)`, `text`, a line of `titleHeight`.
/// 2. `labelGap`, then the branches (`PullRequestSheetID.branches`):
///    "<branch> into <baseBranch>" in `Theme.Font.mono(metaSize)`, `mute`,
///    a line of `labelHeight`, cut in its middle when too long. Then
///    `titleBottom`.
/// 3. The label "Title" (`Theme.Font.ui(textSize)`, `soft`, `labelHeight`
///    high), `labelGap`, and the field of the title: `fieldHeight` high,
///    `raised` behind, corners of `fieldRadius`, with inside it,
///    `fieldPaddingX` from each side, a text field with the identifier
///    `PullRequestSheetID.title`: no border, no background, no focus ring,
///    `Theme.Font.ui(textSize)` in `text`. Then `gap`.
/// 4. The label "Description", `labelGap`, and the body: a box that takes
///    all the height that is left, `raised` behind, corners of
///    `fieldRadius`, with inside it a scroll view (a vertical scroller of
///    the overlay style) and an `NSTextView` with the identifier
///    `PullRequestSheetID.body`: plain text (`isRichText` false),
///    `Theme.Font.ui(textSize)` in `text`, the line height
///    `textLineHeight`, no background, `fieldPaddingX` at the sides and 8
///    above and under its text, lines wrap at the width of the box, no
///    automatic quotes, dashes or text replacement. Then `gap`.
/// 5. A row of `buttonHeight`: at the left the checkbox "Draft"
///    (`PullRequestSheetID.draft`: an `NSButton` of the type `.switch`,
///    its title in `Theme.Font.ui(textSize)`, `body`; a click on it
///    changes its state and sends nothing). At the right "Create"
///    (`PullRequestSheetID.create`) and, `buttonGap` to its left, "Cancel"
///    (`PullRequestSheetID.cancel`): buttons of the sheet as `Theme.Sheet`
///    says ("Create" is the main button). While `isCreating`, "Create"
///    reads "Creating…".
/// 6. Between the body and that row, each only when it has a text, each a
///    line of `textLineHeight` in `Theme.Font.ui(textSize)`, cut with "…":
///    the files that are not committed (`PullRequestSheetID.uncommitted`:
///    `PullRequestDraft.uncommittedText(model.uncommitted)`, in `amber`),
///    and the problem (`PullRequestSheetID.problem`, in `del`): `model.error`
///    when it is not empty, else the `text` of the problem of what the
///    fields hold now, but not for an empty title (an empty title only
///    turns "Create" off). The body gives them their room.
///
/// **Create** is enabled when the draft of the fields has no problem
/// (`PullRequestDraft.problem`), `isCreating` is false and `offReason` is
/// `nil` (else that reason is its tooltip and the problem's line). A click sends
/// `.create` with the cleaned draft. "Cancel" sends `.cancel`, also while
/// `isCreating`. The fields cannot be edited while `isCreating`.
///
/// A change of the title is heard by the notification
/// `NSControl.textDidChangeNotification` of the field and by its action; a
/// change of the body by `textDidChange` of the text view. Each one looks
/// at the problem again.
@MainActor
public final class PullRequestSheet: NSView {
    public static let size = NSSize(width: 560, height: 480)

    private let headingLabel = shellLabel("New pull request", font: Theme.Font.ui(Theme.Sheet.titleSize, .semibold), color: Theme.Color.text)
    private let branchesLabel = shellLabel("", font: Theme.Font.mono(Theme.Sheet.metaSize), color: Theme.Color.mute)
    private let titleCaption = shellLabel("Title", font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.soft)
    private let titleBox = pullRequestBox()
    private let titleField = pullRequestTitleField()
    private let descriptionCaption = shellLabel("Description", font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.soft)
    private let bodyBox = pullRequestBox()
    private let bodyScroll = NSScrollView()
    private let bodyTextView = pullRequestBodyTextView()
    private let uncommittedLabel = shellLabel("", font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.amber)
    private let problemLabel = shellLabel("", font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.del)
    private let draftCheckbox = NSButton(checkboxWithTitle: "Draft", target: nil, action: nil)
    private let createButton = PullRequestSheetButton(isMain: true)
    private let cancelButton = PullRequestSheetButton(isMain: false)

    private var storedModel: PullRequestSheetModel
    private var appliedDraft: PullRequestDraft
    private var isApplying = false

    /// What the view shows. A new value never sends an action. The fields
    /// take `model.draft` only when the draft of the new value is not the
    /// draft of the value before: a new `error` or `isCreating` does not
    /// touch what the owner typed.
    public var model: PullRequestSheetModel {
        get { storedModel }
        set { apply(newValue) }
    }

    public var onAction: (@MainActor (PullRequestSheetAction) -> Void)?

    public init(model: PullRequestSheetModel) {
        storedModel = model
        appliedDraft = model.draft
        super.init(frame: NSRect(origin: .zero, size: PullRequestSheet.size))
        build()
        applyFields()
        refresh()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("PullRequestSheet is made in code")
    }

    public override var isFlipped: Bool { true }

    public override func draw(_ dirtyRect: NSRect) {
        Theme.Color.surface.setFill()
        dirtyRect.fill()
    }

    /// The draft as the fields have it now, not cleaned.
    public var draft: PullRequestDraft {
        PullRequestDraft(
            title: titleField.stringValue,
            body: bodyTextView.string,
            isDraft: draftCheckbox.state == .on
        )
    }

    // MARK: building

    private func build() {
        headingLabel.identifier = NSUserInterfaceItemIdentifier(PullRequestSheetID.heading)
        branchesLabel.identifier = NSUserInterfaceItemIdentifier(PullRequestSheetID.branches)
        branchesLabel.lineBreakMode = .byTruncatingMiddle
        titleCaption.identifier = NSUserInterfaceItemIdentifier(PullRequestSheetID.title + ".label")
        titleField.identifier = NSUserInterfaceItemIdentifier(PullRequestSheetID.title)
        descriptionCaption.identifier = NSUserInterfaceItemIdentifier(PullRequestSheetID.body + ".label")
        bodyTextView.identifier = NSUserInterfaceItemIdentifier(PullRequestSheetID.body)
        uncommittedLabel.identifier = NSUserInterfaceItemIdentifier(PullRequestSheetID.uncommitted)
        problemLabel.identifier = NSUserInterfaceItemIdentifier(PullRequestSheetID.problem)
        draftCheckbox.identifier = NSUserInterfaceItemIdentifier(PullRequestSheetID.draft)
        createButton.identifier = NSUserInterfaceItemIdentifier(PullRequestSheetID.create)
        cancelButton.identifier = NSUserInterfaceItemIdentifier(PullRequestSheetID.cancel)

        titleBox.addSubview(titleField)

        bodyScroll.drawsBackground = false
        bodyScroll.borderType = .noBorder
        bodyScroll.hasVerticalScroller = true
        bodyScroll.hasHorizontalScroller = false
        bodyScroll.autohidesScrollers = true
        bodyScroll.scrollerStyle = .overlay
        bodyScroll.documentView = bodyTextView
        bodyBox.addSubview(bodyScroll)

        titleField.target = self
        titleField.action = #selector(fieldChanged)
        NotificationCenter.default.addObserver(
            self, selector: #selector(fieldChanged), name: NSControl.textDidChangeNotification, object: titleField)
        bodyTextView.delegate = self

        draftCheckbox.font = Theme.Font.ui(Theme.Sheet.textSize)
        draftCheckbox.contentTintColor = Theme.Color.body
        draftCheckbox.attributedTitle = NSAttributedString(
            string: "Draft",
            attributes: [
                .font: Theme.Font.ui(Theme.Sheet.textSize),
                .foregroundColor: Theme.Color.body,
            ])
        draftCheckbox.target = self
        draftCheckbox.action = #selector(draftToggled)

        createButton.onPress = { [weak self] in
            guard let self, !self.storedModel.isCreating, self.storedModel.offReason == nil else { return }
            let draft = self.draft
            guard draft.problem == nil else { return }
            self.onAction?(.create(draft.cleaned))
        }
        cancelButton.onPress = { [weak self] in
            self?.onAction?(.cancel)
        }

        for view in [headingLabel, branchesLabel, titleCaption, titleBox, descriptionCaption,
                     bodyBox, uncommittedLabel, problemLabel, draftCheckbox, createButton, cancelButton] {
            addSubview(view)
        }
    }

    // MARK: drawing from the model

    private func apply(_ newModel: PullRequestSheetModel) {
        let draftChanged = newModel.draft != appliedDraft
        storedModel = newModel
        if draftChanged {
            appliedDraft = newModel.draft
            applyFields()
        }
        refresh()
        needsLayout = true
    }

    private func applyFields() {
        isApplying = true
        titleField.stringValue = appliedDraft.title
        bodyTextView.textStorage?.setAttributedString(
            NSAttributedString(string: appliedDraft.body, attributes: pullRequestBodyAttributes()))
        bodyTextView.typingAttributes = pullRequestBodyAttributes()
        draftCheckbox.state = appliedDraft.isDraft ? .on : .off
        isApplying = false
    }

    private func refresh() {
        branchesLabel.stringValue = "\(storedModel.branch) into \(storedModel.baseBranch)"

        let note = PullRequestDraft.uncommittedText(storedModel.uncommitted)
        uncommittedLabel.stringValue = note
        uncommittedLabel.isHidden = note.isEmpty

        if let off = storedModel.offReason {
            // Card A945c: why "Create" is off, in the line of the problem.
            problemLabel.stringValue = off
            problemLabel.isHidden = false
        } else if !storedModel.error.isEmpty {
            problemLabel.stringValue = storedModel.error
            problemLabel.isHidden = false
        } else if let problem = draft.problem {
            if problem == .title, draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                problemLabel.isHidden = true
            } else {
                problemLabel.stringValue = problem.text
                problemLabel.isHidden = false
            }
        } else {
            problemLabel.isHidden = true
        }

        let creating = storedModel.isCreating
        let off = storedModel.offReason
        createButton.show(creating ? "Creating…" : "Create", enabled: draft.problem == nil && !creating && off == nil)
        createButton.toolTip = off
        cancelButton.show("Cancel", enabled: true)
        titleField.isEditable = !creating
        bodyTextView.isEditable = !creating
        draftCheckbox.isEnabled = !creating
    }

    // MARK: actions of the fields

    @objc private func fieldChanged() {
        refresh()
        needsLayout = true
    }

    @objc private func draftToggled() {
        refresh()
    }

    // MARK: layout

    public override func layout() {
        super.layout()
        let pad = Theme.Sheet.padding
        let width = bounds.width
        let height = bounds.height
        let content = max(0, width - pad * 2)
        let lineHeight = Theme.Sheet.textLineHeight

        var y = pad
        headingLabel.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.titleHeight)
        y += Theme.Sheet.titleHeight + Theme.Sheet.labelGap
        branchesLabel.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.labelHeight)
        y += Theme.Sheet.labelHeight + Theme.Sheet.titleBottom

        titleCaption.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.labelHeight)
        y += Theme.Sheet.labelHeight + Theme.Sheet.labelGap
        titleBox.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.fieldHeight)
        titleField.frame = NSRect(
            x: Theme.Sheet.fieldPaddingX, y: 0,
            width: max(0, content - Theme.Sheet.fieldPaddingX * 2),
            height: Theme.Sheet.fieldHeight)
        y += Theme.Sheet.fieldHeight + Theme.Sheet.gap

        descriptionCaption.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.labelHeight)
        y += Theme.Sheet.labelHeight + Theme.Sheet.labelGap
        let bodyTop = y

        let buttonsY = height - pad - Theme.Sheet.buttonHeight
        var cursor = buttonsY
        if !problemLabel.isHidden {
            cursor -= lineHeight
            problemLabel.frame = NSRect(x: pad, y: cursor, width: content, height: lineHeight)
        }
        if !uncommittedLabel.isHidden {
            cursor -= lineHeight
            uncommittedLabel.frame = NSRect(x: pad, y: cursor, width: content, height: lineHeight)
        }
        let bodyBottom = cursor - Theme.Sheet.gap

        bodyBox.frame = NSRect(x: pad, y: bodyTop, width: content, height: max(0, bodyBottom - bodyTop))
        bodyScroll.frame = bodyBox.bounds
        let clipWidth = bodyScroll.contentSize.width
        if clipWidth > 0 {
            bodyTextView.frame = NSRect(
                x: 0, y: 0,
                width: clipWidth,
                height: max(bodyScroll.contentSize.height, bodyTextView.frame.height))
        }

        let createWidth = buttonWidth(createButton.title)
        let cancelWidth = buttonWidth("Cancel")
        createButton.frame = NSRect(
            x: width - pad - createWidth, y: buttonsY, width: createWidth, height: Theme.Sheet.buttonHeight)
        cancelButton.frame = NSRect(
            x: createButton.frame.minX - Theme.Sheet.buttonGap - cancelWidth, y: buttonsY,
            width: cancelWidth, height: Theme.Sheet.buttonHeight)

        let checkboxSize = draftCheckbox.fittingSize
        let checkboxWidth = checkboxSize.width > 0 ? checkboxSize.width : content
        draftCheckbox.frame = NSRect(x: pad, y: buttonsY, width: checkboxWidth, height: Theme.Sheet.buttonHeight)
    }

    private func buttonWidth(_ title: String) -> CGFloat {
        shellTextSize(title, font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium)).width
            + Theme.Sheet.buttonPaddingX * 2
    }
}

extension PullRequestSheet: NSTextViewDelegate {
    public func textDidChange(_ notification: Notification) {
        guard !isApplying else { return }
        refresh()
        needsLayout = true
    }
}
