import AppKit
import PitwallKit

// Card A40. The agents sheet: the registry of a host with the status of
// each entry, and the form that adds or edits one. Card A948: the list is
// the Settings window's Agents page (`Settings/Pages/Agents*.swift`), which
// keeps the model and the actions below; the form stays here for the tests
// of its typing (A40TypingTests). The rows and the checks
// are `AgentRegistry` and `AgentDraft` (PitwallKit). Every size, font and
// color is in `Theme.Sheet` and `Theme.Color`; the sheets follow the sheets
// of part 6 (`ArchiveSheet`). CONTRACTS-5.md 18.4.

// MARK: - The rows (card A948: the Settings window's Agents page)

/// What "Installed" of the Agents page shows for a host. Its owner (card A42,
/// then A948) makes it from the registry, the answers of `check_agent` and
/// the chats of the host. The sheet that showed it is gone (card A948).
public struct AgentsSheetModel: Equatable, Sendable {
    public var hostName = ""
    /// `AgentRegistry.rows`.
    public var rows: [AgentRow] = []
    /// The version that `check_agent` found, by `agent_id`; none for an agent
    /// that was not checked or not found.
    public var versions: [String: String] = [:]
    /// Why the host refused the last command of a row, by `agent_id`.
    public var rowErrors: [String: String] = [:]
    /// The form of an entry, open on the page. `nil`: none.
    public var form: AgentEditModel?

    public init() {}
}

/// What the owner did on the rows of "Installed".
public enum AgentsSheetAction: Equatable, Sendable {
    /// "Add an agent": the form of a new entry, an empty `AgentDraft`.
    case add
    /// "Edit" of a row: its form, `AgentDraft(agent:)`.
    case edit(agentID: String)
    /// "Remove" of a row: `remove_agent`.
    case remove(agentID: String)
    /// The command of a row that is not built in, typed in its field: the
    /// same `upsert_agent` as "Save" of its form, with only the command
    /// changed, when the draft has no problem. `hostID` is the host of the
    /// row: when the page shows another host now, nothing is sent (card A948b).
    case setCommand(hostID: String, agentID: String, command: String)
    /// A button of 18.1 under a blocked status.
    case line(agentID: String, AgentLineAction)
}

// MARK: - The form

/// What the form of an entry shows. Its owner (card A42) keeps the draft.
public struct AgentEditModel: Equatable, Sendable {
    public var draft = AgentDraft()
    /// `upsert_agent` is on its way.
    public var isSaving = false
    /// Why the host refused. Empty: it did not.
    public var error = ""

    public init() {}

    /// A new entry: `draft.agentID` is empty.
    public var isNew: Bool { draft.agentID.isEmpty }
}

public enum AgentEditAction: Equatable, Sendable {
    /// A field changed by the hand of the owner: the whole new draft. The
    /// owner of the view sets a new model with it.
    case changed(AgentDraft)
    /// "Save": `upsert_agent` with `draft.agent(existing:)`.
    case save(AgentDraft)
    /// "Log in…" under the provider: `open_agent_login` of the entry
    /// (18.5). Only for an entry that exists.
    case logIn
    case cancel
}

public enum AgentEditID {
    public static let heading = "agentEdit.heading"
    /// The fields: `NSTextField`s that can be edited, and an `NSTextView`
    /// for the variables.
    public static let name = "agentEdit.name"
    /// The kind: an `NSPopUpButton` for a new entry, a label else.
    public static let kind = "agentEdit.kind"
    public static let command = "agentEdit.command"
    public static let variables = "agentEdit.variables"
    public static let provider = "agentEdit.provider"
    public static let models = "agentEdit.models"
    /// The texts under the fields: labels.
    public static let commandNote = "agentEdit.commandNote"
    public static let variablesNote = "agentEdit.variablesNote"
    public static let providerNote = "agentEdit.providerNote"
    public static let logIn = "agentEdit.logIn"
    /// The first entry of `draft.problems`, or `error`: a label.
    public static let problem = "agentEdit.problem"
    public static let save = "agentEdit.save"
    public static let cancel = "agentEdit.cancel"
}

/// The form of an entry: a view of `AgentEditSheet.size`, on `surface`,
/// with `Theme.Sheet.padding` around. "Dumb" as `AgentsSheet`, except for
/// the text that the owner types: each change of a field, and each pick
/// of the kind, sends `.changed(draft)` with the whole new draft as the
/// fields show it now (the draft of the model with the text of every
/// field and the kind of the menu), and a new `model` puts its
/// draft into a field only when it differs from the text of that field
/// (so typing is never undone). A new model never sends an action.
///
/// **The layout**, from the top, each field `Theme.Sheet.fieldHeight`
/// high (`raised`, corners of `fieldRadius`, `fieldPaddingX` at each side
/// of its text, the text in `Theme.Font.ui(textSize)`, `text`), with its
/// label above it (13 in `soft`, a line of `labelHeight`, `labelGap`
/// above the field) and `gap` between two parts:
/// 1. The heading (`AgentEditID.heading`): "Add an agent" for a new entry,
///    "Edit <name of the entry as the host has it>" else (the name of the
///    draft at the time the sheet opened is fine: the owner passes the
///    draft of the entry), as the title of a sheet.
/// 2. "Name": the field `AgentEditID.name` (`draft.name`).
/// 3. "Kind": for a new entry an `NSPopUpButton` (`AgentEditID.kind`) of
///    `rowMenuWidth` in the dark look with two items, "ACP" and "Codex",
///    whose `representedObject`s are "acp" and "codex", each with its own
///    `target` and `action`; a pick sends `.changed` with that kind. For an
///    entry that exists a label (`AgentEditID.kind`) with
///    `AgentRegistry.kindText` of the draft's kind and flavor, in
///    `Theme.Font.ui(textSize)`, `body`.
/// 4. "Command": the field `AgentEditID.command` (`draft.command`) in
///    `Theme.Font.mono(agentCommandSize)`; under it, `labelGap` apart, the
///    note (`AgentEditID.commandNote`): "The program and its first
///    arguments, split by spaces. The host finds the program in its
///    PATH." in `Theme.Font.ui(metaSize)`, `mute`, on as many lines as it
///    needs.
/// 5. "Variables": a text view that can be edited (`AgentEditID.variables`,
///    `draft.variables`) in a box `agentVariablesLines` times
///    `textLineHeight` + 2 times `agentVariablesPaddingY` high, on `raised`
///    with corners of `fieldRadius` and `fieldPaddingX` at its sides, in
///    `Theme.Font.mono(agentCommandSize)`, `text`, rich text off, scrolling
///    up and down. Under it the note (`AgentEditID.variablesNote`): "One
///    variable on each line: NAME=value. Never put a key or a password
///    here. A variable is stored as it is." in `Theme.Font.ui(metaSize)`,
///    `amber`.
/// 6. With `draft.canHaveProvider`: "Model provider" with the field
///    `AgentEditID.provider` (`draft.provider`, placeholder "The ID in the
///    agent's own config, for example local"), then "Models" with the field
///    `AgentEditID.models` (`draft.models`, placeholder "Model names,
///    split by commas. The first is the default."), then the note
///    (`AgentEditID.providerNote`): "The address and the key of a provider
///    live in the agent's own setup. Bastion stores neither." in
///    `Theme.Font.ui(metaSize)`, `mute`, and `labelGap` under it "Log in…"
///    (`AgentEditID.logIn`), a sheet button, shown only for an entry that
///    exists (`isNew` false); it sends `.logIn`. Without
///    `canHaveProvider` none of these is in the view.
/// 7. The problem (`AgentEditID.problem`): `error` when it is not empty,
///    else the first of `draft.problems` when there is one, in
///    `Theme.Font.ui(problemSize)`, `del`, on up to two lines. Hidden when
///    both are empty.
/// 8. At the bottom right: "Save" (`AgentEditID.save`), the main button,
///    enabled when `draft.problems` is empty and `isSaving` is false,
///    reading "Saving…" while `isSaving`; it sends `.save(draft)`. And,
///    `buttonGap` to its left, "Cancel" (`AgentEditID.cancel`), which
///    sends `.cancel`.
///
/// When the parts are higher than the sheet, the parts 2 to 7 scroll
/// inside it and the buttons stay at the bottom.
@MainActor
public final class AgentEditSheet: NSView, NSTextFieldDelegate, NSTextViewDelegate {
    public static let size = NSSize(width: 560, height: 640)

    private var storedModel: AgentEditModel
    /// The name when the sheet opened: the heading does not follow typing.
    private let openedName: String
    /// True while a new model goes into the fields: no action then.
    private var isRendering = false

    private let headingField = shellLabel("", font: Theme.Font.ui(Theme.Sheet.titleSize, .semibold), color: Theme.Color.text)
    private let scroll = NSScrollView()
    private let document = FlippedView()
    private var documentViews: [NSView] = []

    private let nameLabel = AgentEditSheet.fieldLabel("Name")
    private let nameBox = AgentFieldBox(id: AgentEditID.name, mono: false, placeholder: "")
    private let kindLabel = AgentEditSheet.fieldLabel("Kind")
    private let kindPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let kindText = shellLabel("", font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.body)
    private let commandLabel = AgentEditSheet.fieldLabel("Command")
    private let commandBox = AgentFieldBox(id: AgentEditID.command, mono: true, placeholder: "")
    private let commandNote = wrappingLabel(font: Theme.Font.ui(Theme.Sheet.metaSize), color: Theme.Color.mute)
    private let variablesLabel = AgentEditSheet.fieldLabel("Variables")
    private let variablesBox = AgentVariablesBox()
    private let variablesNote = wrappingLabel(font: Theme.Font.ui(Theme.Sheet.metaSize), color: Theme.Color.amber)
    private let providerLabel = AgentEditSheet.fieldLabel("Model provider")
    private let providerBox = AgentFieldBox(id: AgentEditID.provider, mono: false, placeholder: "The ID in the agent's own config, for example local")
    private let modelsLabel = AgentEditSheet.fieldLabel("Models")
    private let modelsBox = AgentFieldBox(id: AgentEditID.models, mono: false, placeholder: "Model names, split by commas. The first is the default.")
    private let providerNote = wrappingLabel(font: Theme.Font.ui(Theme.Sheet.metaSize), color: Theme.Color.mute)
    private let logInButton = AgentSheetButton(size: Theme.Sheet.buttonSize)
    private let problemField = wrappingLabel(font: Theme.Font.ui(Theme.Sheet.problemSize), color: Theme.Color.del)
    private let saveButton = AgentSheetButton(size: Theme.Sheet.buttonSize)
    private let cancelButton = AgentSheetButton(size: Theme.Sheet.buttonSize)

    /// What the view shows. A new value never sends an action, and a field
    /// changes only when its text differs from the draft.
    public var model: AgentEditModel {
        get { storedModel }
        set {
            storedModel = newValue
            refresh()
        }
    }

    public var onAction: (@MainActor (AgentEditAction) -> Void)?

    public init(model: AgentEditModel) {
        storedModel = model
        openedName = model.draft.name.isEmpty ? model.draft.agentID : model.draft.name
        super.init(frame: NSRect(origin: .zero, size: AgentEditSheet.size))
        build()
        refresh()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("AgentEditSheet is made in code")
    }

    public override var isFlipped: Bool { true }

    public override func draw(_ dirtyRect: NSRect) {
        Theme.Color.surface.setFill()
        dirtyRect.fill()
    }

    // MARK: Building

    private static func fieldLabel(_ text: String) -> NSTextField {
        shellLabel(text, font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.soft)
    }

    private func build() {
        headingField.identifier = NSUserInterfaceItemIdentifier(AgentEditID.heading)
        headingField.lineBreakMode = .byTruncatingMiddle

        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.documentView = document

        kindPopup.identifier = NSUserInterfaceItemIdentifier(AgentEditID.kind)
        kindPopup.appearance = NSAppearance(named: .darkAqua)
        kindPopup.font = Theme.Font.ui(Theme.Sheet.textSize)
        for (title, raw) in [("ACP", "acp"), ("Codex", "codex")] {
            let item = NSMenuItem(title: title, action: #selector(kindPicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = raw
            kindPopup.menu?.addItem(item)
        }
        kindText.identifier = NSUserInterfaceItemIdentifier(AgentEditID.kind)

        commandNote.identifier = NSUserInterfaceItemIdentifier(AgentEditID.commandNote)
        commandNote.stringValue = "The program and its first arguments, split by spaces. The host finds the program in its PATH."
        variablesNote.identifier = NSUserInterfaceItemIdentifier(AgentEditID.variablesNote)
        variablesNote.stringValue = "One variable on each line: NAME=value. Never put a key or a password here. A variable is stored as it is."
        providerNote.identifier = NSUserInterfaceItemIdentifier(AgentEditID.providerNote)
        providerNote.stringValue = "The address and the key of a provider live in the agent's own setup. Bastion stores neither."
        problemField.identifier = NSUserInterfaceItemIdentifier(AgentEditID.problem)
        problemField.maximumNumberOfLines = 2
        problemField.lineBreakMode = .byTruncatingTail

        for box in [nameBox, commandBox, providerBox, modelsBox] { box.field.delegate = self }
        variablesBox.textView.identifier = NSUserInterfaceItemIdentifier(AgentEditID.variables)
        variablesBox.textView.delegate = self

        logInButton.identifier = NSUserInterfaceItemIdentifier(AgentEditID.logIn)
        logInButton.show(title: "Log in…", style: .normal, enabled: true)
        logInButton.onPress = { [weak self] in self?.onAction?(.logIn) }
        saveButton.identifier = NSUserInterfaceItemIdentifier(AgentEditID.save)
        saveButton.onPress = { [weak self] in
            guard let self else { return }
            self.onAction?(.save(self.currentDraft()))
        }
        cancelButton.identifier = NSUserInterfaceItemIdentifier(AgentEditID.cancel)
        cancelButton.show(title: "Cancel", style: .normal, enabled: true)
        cancelButton.onPress = { [weak self] in self?.onAction?(.cancel) }

        for view in [headingField, scroll, saveButton, cancelButton] { addSubview(view) }
    }

    // MARK: From the model

    private func refresh() {
        isRendering = true
        defer { isRendering = false }
        let draft = storedModel.draft

        headingField.stringValue = storedModel.isNew ? "Add an agent" : "Edit \(openedName)"
        nameBox.show(draft.name)
        commandBox.show(draft.command)
        variablesBox.show(draft.variables)
        providerBox.show(draft.provider)
        modelsBox.show(draft.models)
        let kindIndex = draft.kind == .codex ? 1 : 0
        if kindPopup.indexOfSelectedItem != kindIndex { kindPopup.selectItem(at: kindIndex) }
        kindText.stringValue = AgentRegistry.kindText(representing(draft))

        var views: [NSView] = [nameLabel, nameBox, kindLabel, storedModel.isNew ? kindPopup : kindText]
        views += [commandLabel, commandBox, commandNote, variablesLabel, variablesBox, variablesNote]
        if draft.canHaveProvider {
            views += [providerLabel, providerBox, modelsLabel, modelsBox, providerNote]
            if !storedModel.isNew { views.append(logInButton) }
        }
        views.append(problemField)
        if views.map(ObjectIdentifier.init) != documentViews.map(ObjectIdentifier.init) {
            // Only the parts that leave or come move: a field that is taken
            // out of the view ends its editing, and the typing that follows
            // is lost.
            let kept = Set(views.map(ObjectIdentifier.init))
            for view in documentViews where !kept.contains(ObjectIdentifier(view)) { view.removeFromSuperview() }
            for view in views where view.superview !== document { document.addSubview(view) }
            documentViews = views
        }

        let problems = draft.problems
        let shown = storedModel.error.isEmpty ? (problems.first ?? "") : storedModel.error
        problemField.stringValue = shown
        problemField.isHidden = shown.isEmpty

        let canSave = problems.isEmpty && !storedModel.isSaving
        saveButton.show(title: storedModel.isSaving ? "Saving…" : "Save", style: .main, enabled: canSave)
        needsLayout = true
    }

    /// A stand-in entry that has the kind and the flavor of the draft, for
    /// `AgentRegistry.kindText`.
    private func representing(_ draft: AgentDraft) -> PWAgent {
        var agent = PWAgent()
        agent.kind = draft.kind
        agent.flavor = draft.flavor
        return agent
    }

    // MARK: From the fields

    private func currentDraft() -> AgentDraft {
        var draft = storedModel.draft
        draft.name = nameBox.field.stringValue
        draft.command = commandBox.field.stringValue
        draft.variables = variablesBox.textView.string
        draft.provider = providerBox.field.stringValue
        draft.models = modelsBox.field.stringValue
        if storedModel.isNew, let raw = kindPopup.selectedItem?.representedObject as? String {
            draft.kind = raw == "codex" ? .codex : .acp
        }
        return draft
    }

    @objc private func kindPicked(_ sender: NSMenuItem) {
        guard !isRendering else { return }
        kindPopup.select(sender)
        onAction?(.changed(currentDraft()))
    }

    public func controlTextDidBeginEditing(_ notification: Notification) {
        // A command or a variable must reach the host as typed: no smart
        // dashes, no smart quotes.
        guard let editor = notification.userInfo?["NSFieldEditor"] as? NSTextView else { return }
        AgentEditSheet.plainTyping(editor)
    }

    public func controlTextDidChange(_ notification: Notification) {
        guard !isRendering else { return }
        onAction?(.changed(currentDraft()))
    }

    public func textDidChange(_ notification: Notification) {
        guard !isRendering, (notification.object as? NSTextView) === variablesBox.textView else { return }
        onAction?(.changed(currentDraft()))
    }

    fileprivate static func plainTyping(_ view: NSTextView) {
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
    }

    // MARK: Layout

    public override func layout() {
        super.layout()
        let pad = Theme.Sheet.padding
        let content = max(0, bounds.width - 2 * pad)
        headingField.frame = NSRect(x: pad, y: pad, width: content, height: Theme.Sheet.titleHeight)

        let buttonsY = bounds.height - pad - Theme.Sheet.buttonHeight
        let saveWidth = AgentSheetButton.width(of: saveButton.title, size: Theme.Sheet.buttonSize)
        saveButton.frame = NSRect(x: bounds.width - pad - saveWidth, y: buttonsY, width: saveWidth, height: Theme.Sheet.buttonHeight)
        let cancelWidth = AgentSheetButton.width(of: "Cancel", size: Theme.Sheet.buttonSize)
        cancelButton.frame = NSRect(
            x: saveButton.frame.minX - Theme.Sheet.buttonGap - cancelWidth, y: buttonsY, width: cancelWidth, height: Theme.Sheet.buttonHeight)

        let scrollTop = pad + Theme.Sheet.titleHeight + Theme.Sheet.titleBottom
        scroll.frame = NSRect(x: 0, y: scrollTop, width: bounds.width, height: max(0, buttonsY - Theme.Sheet.gap - scrollTop))
        layoutDocument(x: pad, width: content)
    }

    private func layoutDocument(x: CGFloat, width: CGFloat) {
        var y: CGFloat = 0
        func label(_ field: NSTextField) {
            let size = fittedSize(field)
            field.frame = NSRect(x: x, y: y + (Theme.Sheet.labelHeight - size.height) / 2, width: min(size.width, width), height: size.height)
            y += Theme.Sheet.labelHeight + Theme.Sheet.labelGap
        }
        func box(_ view: NSView, height: CGFloat = Theme.Sheet.fieldHeight) {
            view.frame = NSRect(x: x, y: y, width: width, height: height)
            y += height
        }
        func note(_ field: NSTextField, maxLines: Int? = nil) {
            y += Theme.Sheet.labelGap
            field.preferredMaxLayoutWidth = width
            var height = wrappedHeight(field, width: width, minimum: 0)
            if let maxLines, let font = field.font {
                height = min(height, CGFloat(maxLines) * ceil(font.ascender - font.descender + font.leading))
            }
            field.frame = NSRect(x: x, y: y, width: width, height: height)
            y += height
        }

        label(nameLabel)
        box(nameBox)
        y += Theme.Sheet.gap

        label(kindLabel)
        if storedModel.isNew {
            kindPopup.frame = NSRect(x: x, y: y, width: Theme.Sheet.rowMenuWidth, height: Theme.Sheet.fieldHeight)
        } else {
            let size = fittedSize(kindText)
            kindText.frame = NSRect(
                x: x, y: y + (Theme.Sheet.fieldHeight - size.height) / 2, width: min(size.width, width), height: size.height)
        }
        y += Theme.Sheet.fieldHeight + Theme.Sheet.gap

        label(commandLabel)
        box(commandBox)
        note(commandNote)
        y += Theme.Sheet.gap

        label(variablesLabel)
        box(variablesBox, height: CGFloat(Theme.Sheet.agentVariablesLines) * Theme.Sheet.textLineHeight + 2 * Theme.Sheet.agentVariablesPaddingY)
        note(variablesNote)

        if storedModel.draft.canHaveProvider {
            y += Theme.Sheet.gap
            label(providerLabel)
            box(providerBox)
            y += Theme.Sheet.gap
            label(modelsLabel)
            box(modelsBox)
            note(providerNote)
            if !storedModel.isNew {
                y += Theme.Sheet.labelGap
                let logInWidth = AgentSheetButton.width(of: "Log in…", size: Theme.Sheet.buttonSize)
                logInButton.frame = NSRect(x: x, y: y, width: logInWidth, height: Theme.Sheet.buttonHeight)
                y += Theme.Sheet.buttonHeight
            }
        }

        if !problemField.isHidden {
            y += Theme.Sheet.gap
            note2(problemField, x: x, y: &y, width: width)
        } else {
            problemField.frame = .zero
        }
        document.frame = NSRect(x: 0, y: 0, width: bounds.width, height: y)
    }

    /// The problem, on up to two lines, with no `labelGap` above it.
    private func note2(_ field: NSTextField, x: CGFloat, y: inout CGFloat, width: CGFloat) {
        field.preferredMaxLayoutWidth = width
        let line = Theme.Sheet.textLineHeight
        let height = min(wrappedHeight(field, width: width, minimum: line), 2 * line)
        field.frame = NSRect(x: x, y: y, width: width, height: height)
        y += height
    }
}

// MARK: - Parts

/// A field: `raised`, corners of `fieldRadius`, with its text field inside
/// at `fieldPaddingX` from each side. The identifier is on the text field.
@MainActor
private final class AgentFieldBox: FlippedView {
    let field = NSTextField()

    init(id: String, mono: Bool, placeholder: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.raised.cgColor
        layer?.cornerRadius = Theme.Sheet.fieldRadius
        let font = mono ? Theme.Font.mono(Theme.Sheet.agentCommandSize) : Theme.Font.ui(Theme.Sheet.textSize)
        field.identifier = NSUserInterfaceItemIdentifier(id)
        field.font = font
        field.textColor = Theme.Color.text
        field.drawsBackground = false
        field.isBordered = false
        field.isBezeled = false
        field.focusRingType = .none
        field.isEditable = true
        field.isSelectable = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.cell?.usesSingleLineMode = true
        if !placeholder.isEmpty {
            field.placeholderAttributedString = NSAttributedString(
                string: placeholder, attributes: [.font: font, .foregroundColor: Theme.Color.mute])
        }
        addSubview(field)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AgentFieldBox is made in code")
    }

    /// Puts `text` into the field only when it differs, so typing is never undone.
    func show(_ text: String) {
        if field.stringValue != text { field.stringValue = text }
    }

    override func layout() {
        super.layout()
        let height = fittedSize(field).height
        let padX = Theme.Sheet.fieldPaddingX
        field.frame = NSRect(x: padX, y: (bounds.height - height) / 2, width: max(0, bounds.width - 2 * padX), height: height)
    }
}

/// The box of the variables: a text view that scrolls up and down.
@MainActor
private final class AgentVariablesBox: FlippedView {
    let scroll = NSScrollView()
    let textView = NSTextView(frame: .zero)

    private static var attributes: [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = Theme.Sheet.textLineHeight
        style.maximumLineHeight = Theme.Sheet.textLineHeight
        return [
            .font: Theme.Font.mono(Theme.Sheet.agentCommandSize),
            .foregroundColor: Theme.Color.text,
            .paragraphStyle: style,
        ]
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.raised.cgColor
        layer?.cornerRadius = Theme.Sheet.fieldRadius

        textView.isRichText = false
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.insertionPointColor = Theme.Color.text
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.typingAttributes = Self.attributes
        AgentEditSheet.plainTyping(textView)

        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.documentView = textView
        addSubview(scroll)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AgentVariablesBox is made in code")
    }

    /// Puts `text` into the view only when it differs, so typing is never undone.
    func show(_ text: String) {
        guard textView.string != text else { return }
        textView.string = text
        textView.textStorage?.setAttributes(Self.attributes, range: NSRange(location: 0, length: (text as NSString).length))
    }

    override func layout() {
        super.layout()
        let frame = bounds.insetBy(dx: Theme.Sheet.fieldPaddingX, dy: Theme.Sheet.agentVariablesPaddingY)
        scroll.frame = frame
        textView.minSize = NSSize(width: 0, height: frame.height)
        textView.textContainer?.containerSize = NSSize(width: frame.width, height: CGFloat.greatestFiniteMagnitude)
        if abs(textView.frame.width - frame.width) > 0.5 { textView.setFrameSize(NSSize(width: frame.width, height: textView.frame.height)) }
    }
}

/// A button of the sheet: `raised` behind and `text`; the main one `text`
/// behind and its title in `bg`; one that destroys `del` behind and its
/// title in `bg`; off: `raised` and `mute`. It has no border, as the
/// buttons of the other sheets. A button inside a row of the list (`inRow`)
/// has `hover` behind, because the row is `raised`. It reports a press through `onPress` and
/// never changes `isEnabled` itself.
@MainActor
private final class AgentSheetButton: NSButton {
    enum Style { case main, destructive, normal, inRow }

    var onPress: (@MainActor () -> Void)?
    private let titleSize: CGFloat

    // The cell draws the title itself, so the button has no label view
    // under it and an off button keeps the `mute` that is set.
    override class var cellClass: AnyClass? {
        get { AgentButtonCell.self }
        set {}
    }

    init(size: CGFloat) {
        titleSize = size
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
        fatalError("AgentSheetButton is made in code")
    }

    override var isFlipped: Bool { true }

    static func width(of title: String, size: CGFloat) -> CGFloat {
        shellTextSize(title, font: Theme.Font.ui(size, .medium)).width + Theme.Sheet.buttonPaddingX * 2
    }

    func show(title: String, style: Style, enabled: Bool) {
        self.title = title
        isEnabled = enabled
        let background: NSColor
        let foreground: NSColor
        switch style {
        case .main:
            background = enabled ? Theme.Color.text : Theme.Color.raised
            foreground = enabled ? Theme.Color.bg : Theme.Color.mute
        case .destructive:
            background = enabled ? Theme.Color.del : Theme.Color.raised
            foreground = enabled ? Theme.Color.bg : Theme.Color.mute
        case .normal:
            background = Theme.Color.raised
            foreground = enabled ? Theme.Color.text : Theme.Color.mute
        case .inRow:
            // The row is `raised` already, so a button in it takes `hover`.
            background = Theme.Color.hover
            foreground = enabled ? Theme.Color.text : Theme.Color.mute
        }
        layer?.backgroundColor = background.cgColor
        attributedTitle = NSAttributedString(
            string: title, attributes: [.font: Theme.Font.ui(titleSize, .medium), .foregroundColor: foreground])
    }

    @objc private func fire() {
        onPress?()
    }
}

/// Draws the attributed title as it is, centered, in every state.
private final class AgentButtonCell: NSButtonCell {
    override func drawTitle(_ title: NSAttributedString, withFrame frame: NSRect, in controlView: NSView) -> NSRect {
        let own = attributedTitle
        let size = own.size()
        let rect = NSRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
        own.draw(in: rect)
        return rect
    }
}

/// A label that wraps on as many lines as it needs.
@MainActor
private func wrappingLabel(font: NSFont, color: NSColor) -> NSTextField {
    let field = shellLabel("", font: font, color: color)
    field.maximumNumberOfLines = 0
    field.lineBreakMode = .byWordWrapping
    field.usesSingleLineMode = false
    field.cell?.wraps = true
    field.cell?.isScrollable = false
    return field
}

/// The height of the text of `field` when it wraps at `width`. The cell
/// knows its own insets and line height, so a last line is never cut.
@MainActor
private func wrappedHeight(_ field: NSTextField, width: CGFloat, minimum: CGFloat) -> CGFloat {
    guard width > 0, !field.stringValue.isEmpty, let cell = field.cell else { return minimum }
    let size = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10_000))
    return max(minimum, ceil(size.height))
}
