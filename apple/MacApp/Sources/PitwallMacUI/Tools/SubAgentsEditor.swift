import AppKit
import PitwallKit

// Card A405. The sub-agents tab of the organization settings
// (CONTRACTS-4.md 11.7, 12.1, 12.2, 12.5): the list of the sub-agents of one
// organization by family, and the edit form. The view gives actions; the
// wiring (card A408) sends the commands and puts the tab into
// `OrganizationSettingsSheet`. Every color, size and font comes from
// `Theme`.
//
// The prompt of the `host` stream is empty (12.2): the form of a sub-agent
// that exists waits for `read_subagent` before it shows a prompt, and never
// saves an empty prompt over a real one.

/// One row of the list.
public enum SubAgentsRow: Equatable, Sendable {
    /// The head of a family: "Claude", "OpenCode", and "Codex: not
    /// supported yet" (shown off: `enabled` false, and never a sub-agent
    /// under it, 12.5).
    case family(title: String, enabled: Bool)
    /// A sub-agent: its name, and "<model> · <tools>", where the model is
    /// "the model of the chat" when empty and the tools are "all tools"
    /// when empty, else "1 tool" or "<n> tools".
    case subagent(id: String, name: String, detail: String)
}

/// The edit form of one sub-agent.
public struct SubAgentForm: Equatable, Sendable {
    public var isNew: Bool
    public var subagentID: String
    public var organizationID: String
    public var name = ""
    /// "claude" or "opencode".
    public var family = "claude"
    public var description = ""
    public var prompt = ""
    public var model = ""
    /// The tools, one name per line as typed. Empty: all.
    public var toolsText = ""
    /// The prompt is known: true for a new sub-agent, and after
    /// `read_subagent` gave it. While false, the prompt field is not
    /// enabled, shows "Reading the prompt…", and "Save" is not enabled.
    public var promptLoaded: Bool

    /// A new sub-agent with a new ID (`PitwallID.make()`).
    public init(organizationID: String) {
        self.isNew = true
        self.subagentID = PitwallID.make()
        self.organizationID = organizationID
        self.promptLoaded = true
    }

    /// The form of a sub-agent of the stream (or of `read_subagent`).
    /// `promptLoaded` is true only when `subagent.prompt` is not empty.
    public init(subagent: PWSubAgent) {
        self.isNew = false
        self.subagentID = subagent.subagentID
        self.organizationID = subagent.organizationID
        self.name = subagent.name
        self.family = subagent.family
        self.description = subagent.description_p
        self.prompt = subagent.prompt
        self.model = subagent.model
        self.toolsText = subagent.tools.joined(separator: "\n")
        self.promptLoaded = !subagent.prompt.isEmpty
    }

    /// The names of `toolsText`: each line with its spaces at both ends
    /// cut, the empty lines left out.
    public var tools: [String] {
        toolsText
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// The rules of 12.1 that the form breaks, one text each; empty when it
    /// may be saved. The texts:
    /// - "The name is 1 to <SUBAGENT_NAME_MAX> characters of a-z, 0-9 and
    ///   -, the first a letter." · "<name> is a built-in agent of Claude."
    ///   (`claude`, `explore`, `general-purpose`, `plan`,
    ///   `statusline-setup`, `web-fetch`)
    /// - "Codex is not supported yet." for the family `codex`, and "The
    ///   family is claude or opencode." for any other
    /// - "The description is 1 to <SUBAGENT_DESCRIPTION_MAX_BYTES> bytes,
    ///   with no control character but the line end."
    /// - "The prompt is 1 to <SUBAGENT_PROMPT_MAX_BYTES> bytes." (also
    ///   while `promptLoaded` is false)
    /// - "Not a model name: <model>." (13.2 rule 3: 1 to
    ///   <SUBAGENT_MODEL_MAX_BYTES> bytes, no space, no control character,
    ///   not starting with -) · for `opencode`: "An OpenCode model is
    ///   <provider>/<model>."
    /// - "More than <SUBAGENT_TOOLS_MAX> tools." · "<tool> is not a tool of
    ///   OpenCode." (the list of 10.3) · "<tool> is not a tool name." for
    ///   `claude` (A-Z, a-z, 0-9 and _)
    public func validate() -> [String] {
        var problems: [String] = []
        if !Self.isName(name) {
            problems.append("The name is 1 to \(Limits.subagentNameMax) characters of a-z, 0-9 and -, the first a letter.")
        } else if Self.builtInNames.contains(name) {
            problems.append("\(name) is a built-in agent of Claude.")
        }
        switch family {
        case "claude", "opencode": break
        case "codex": problems.append("Codex is not supported yet.")
        default: problems.append("The family is claude or opencode.")
        }
        if !Self.isDescription(description) {
            problems.append("The description is 1 to \(Limits.subagentDescriptionMaxBytes) bytes, with no control character but the line end.")
        }
        // An unread prompt counts as empty: the form must never save it.
        if !promptLoaded || prompt.isEmpty || prompt.utf8.count > Limits.subagentPromptMaxBytes {
            problems.append("The prompt is 1 to \(Limits.subagentPromptMaxBytes) bytes.")
        }
        if !model.isEmpty {
            if !Self.isModelName(model) {
                problems.append("Not a model name: \(model).")
            } else if family == "opencode", !model.contains("/") {
                problems.append("An OpenCode model is <provider>/<model>.")
            }
        }
        let names = tools
        if names.count > Limits.subagentToolsMax {
            problems.append("More than \(Limits.subagentToolsMax) tools.")
        }
        for tool in names {
            if family == "opencode" {
                if !Self.openCodeTools.contains(tool) { problems.append("\(tool) is not a tool of OpenCode.") }
            } else if !Self.isToolName(tool) {
                problems.append("\(tool) is not a tool name.")
            }
        }
        return problems
    }

    /// The sub-agent to send in `upsert_subagent`, with `tools` as above.
    /// Call it only when `validate()` is empty.
    public func subagent() -> PWSubAgent {
        var out = PWSubAgent()
        out.subagentID = subagentID
        out.organizationID = organizationID
        out.name = name
        out.family = family
        out.description_p = description
        out.prompt = prompt
        out.model = model
        out.tools = tools
        return out
    }

    private static let builtInNames: Set<String> = ["claude", "explore", "general-purpose", "plan", "statusline-setup", "web-fetch"]

    /// The built-in tools of OpenCode (10.3).
    private static let openCodeTools: Set<String> = ["bash", "read", "edit", "glob", "grep", "webfetch", "task", "todowrite", "websearch", "lsp", "skill"]

    private static func isName(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        guard let first = scalars.first, scalars.count <= Limits.subagentNameMax else { return false }
        guard ("a"..."z").contains(first) else { return false }
        return scalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
    }

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .control
    }

    private static func isDescription(_ text: String) -> Bool {
        let bytes = text.utf8.count
        guard bytes >= 1, bytes <= Limits.subagentDescriptionMaxBytes else { return false }
        return !text.unicodeScalars.contains { isControl($0) && $0 != "\n" }
    }

    /// 13.2 rule 3.
    private static func isModelName(_ text: String) -> Bool {
        let bytes = text.utf8.count
        guard bytes >= 1, bytes <= Limits.subagentModelMaxBytes, !text.hasPrefix("-") else { return false }
        return !text.unicodeScalars.contains { isControl($0) || $0.properties.isWhitespace }
    }

    private static func isToolName(_ text: String) -> Bool {
        !text.isEmpty
            && text.unicodeScalars.allSatisfy {
                ("A"..."Z").contains($0) || ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_"
            }
    }
}

/// What the sub-agents tab shows for one organization.
public struct SubAgentsModel: Equatable, Sendable {
    public var organizationID: String
    /// The sub-agents of the host (`ToolsStore.subagents`); only those of
    /// `organizationID` show.
    public var subagents: [PWSubAgent] = []
    /// The form over the list. `nil`: the list shows.
    public var form: SubAgentForm?
    /// The error of the last command. Empty: none.
    public var error = ""

    public init(organizationID: String) {
        self.organizationID = organizationID
    }

    /// `.family("Claude")` and its sub-agents by name, `.family("OpenCode")`
    /// and its sub-agents by name, then `.family("Codex: not supported
    /// yet", enabled: false)`. A family head shows also with no sub-agent.
    public var rows: [SubAgentsRow] {
        var out: [SubAgentsRow] = []
        for (family, title) in [("claude", "Claude"), ("opencode", "OpenCode")] {
            out.append(.family(title: title, enabled: true))
            let own = subagents.filter { $0.organizationID == organizationID && $0.family == family }
            for subagent in own.sorted(by: { $0.name < $1.name }) {
                let model = subagent.model.isEmpty ? "the model of the chat" : subagent.model
                let count = subagent.tools.count
                let tools = count == 0 ? "all tools" : count == 1 ? "1 tool" : "\(count) tools"
                out.append(.subagent(id: subagent.subagentID, name: subagent.name, detail: "\(model) · \(tools)"))
            }
        }
        out.append(.family(title: "Codex: not supported yet", enabled: false))
        return out
    }
}

/// What the owner did in the sub-agents tab.
public enum SubAgentsAction: Equatable, Sendable {
    /// "Add": the owner of the view opens a new form.
    case add
    /// A click on a sub-agent: the owner sends `read_subagent` and opens
    /// its form with the prompt.
    case read(subagentID: String)
    case upsert(PWSubAgent)
    /// "Remove" of the form of a sub-agent that exists.
    case remove(subagentID: String)
    case cancel
}

public enum SubAgentsID {
    public static let add = "subagents.add"
    public static let error = "subagents.error"
    public static func family(_ title: String) -> String { "subagents.family.\(title)" }
    public static func row(_ subagentID: String) -> String { "subagents.row.\(subagentID)" }
    public static let formName = "subagents.form.name"
    /// A pop-up with "Claude", "OpenCode", and "Codex: not supported yet"
    /// (not enabled). The `representedObject` of each item is the family.
    public static let formFamily = "subagents.form.family"
    public static let formDescription = "subagents.form.description"
    /// An `NSTextView`.
    public static let formPrompt = "subagents.form.prompt"
    /// A combo box: free text, with the hints `haiku`, `sonnet`, `opus`
    /// for Claude.
    public static let formModel = "subagents.form.model"
    /// An `NSTextView`: one name per line.
    public static let formTools = "subagents.form.tools"
    /// "Empty: all tools." under the tools.
    public static let formToolsHint = "subagents.form.toolsHint"
    public static let formProblems = "subagents.form.problems"
    public static let save = "subagents.form.save"
    public static let remove = "subagents.form.remove"
    public static let cancel = "subagents.form.cancel"
}

/// The sub-agents tab: the list, or the form of `model.form` over it.
///
/// The list is "dumb": "Add" sends `.add`, a click on a row sends `.read`.
/// The form keeps its own copy of `model.form` while it is open, as the
/// servers sheet does (a new model with a form of another `subagentID`
/// replaces it; with the same ID, a prompt that arrived is taken and the
/// rest that was typed stays). "Save" is enabled when `validate()` is empty
/// and sends `.upsert(form.subagent())`; "Remove" (only for one that
/// exists) sends `.remove`; "Cancel" sends `.cancel`.
public final class SubAgentsEditor: NSView, NSTextFieldDelegate, NSTextViewDelegate, NSComboBoxDelegate {
    public var model: SubAgentsModel {
        get { current }
        set { apply(newValue) }
    }

    public var onAction: (@MainActor (SubAgentsAction) -> Void)?

    private var current: SubAgentsModel
    /// The copy of `model.form` that the owner types into.
    private var form: SubAgentForm?

    // The list.
    private let listView = FlippedView()
    private let listTitle = shellLabel("Sub-agents", font: Theme.Font.ui(Theme.Sheet.titleSize, .semibold), color: Theme.Color.text)
    private let addButton = SubAgentsButton(title: "Add")
    private let rowsScroll = NSScrollView()
    private let rowsClip = FlippedView()
    private var rowViews: [NSView] = []

    // The form.
    private let formView = FlippedView()
    private let formTitle = shellLabel("Sub-agent", font: Theme.Font.ui(Theme.Sheet.titleSize, .semibold), color: Theme.Color.text)
    private let nameLabel = subAgentsLabel("Name")
    private let nameField = subAgentsField()
    private let familyLabel = subAgentsLabel("Family")
    private let familyPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let descriptionLabel = subAgentsLabel("Description")
    private let descriptionField = subAgentsField()
    private let promptLabel = subAgentsLabel("Prompt")
    private let promptScroll = NSTextView.scrollableTextView()
    private let modelLabel = subAgentsLabel("Model")
    private let modelCombo = NSComboBox(frame: .zero)
    private let toolsLabel = subAgentsLabel("Tools, one name on each line")
    private let toolsScroll = NSTextView.scrollableTextView()
    private let toolsHint = shellLabel("Empty: all tools.", font: Theme.Font.ui(Theme.Sheet.metaSize), color: Theme.Color.mute)
    private let problemsLabel = NSTextField(wrappingLabelWithString: "")
    private let saveButton = SubAgentsButton(title: "Save", kind: .main)
    private let removeButton = SubAgentsButton(title: "Remove", kind: .destroy)
    private let cancelButton = SubAgentsButton(title: "Cancel")

    /// The error of the last command, under the title in the list and above
    /// the buttons in the form.
    private let errorLabel = NSTextField(wrappingLabelWithString: "")

    private var promptView: NSTextView? { promptScroll.documentView as? NSTextView }
    private var toolsView: NSTextView? { toolsScroll.documentView as? NSTextView }

    public init(model: SubAgentsModel) {
        current = model
        super.init(frame: .zero)
        build()
        apply(model)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("SubAgentsEditor is made in code")
    }

    public override var isFlipped: Bool { true }

    public override func draw(_ dirtyRect: NSRect) {
        Theme.Color.surface.setFill()
        dirtyRect.fill()
    }

    // MARK: building

    private func id(_ value: String) -> NSUserInterfaceItemIdentifier { NSUserInterfaceItemIdentifier(value) }

    private func build() {
        addButton.identifier = id(SubAgentsID.add)
        addButton.onPress = { [weak self] in self?.onAction?(.add) }

        rowsScroll.drawsBackground = false
        rowsScroll.borderType = .noBorder
        rowsScroll.hasVerticalScroller = true
        rowsScroll.autohidesScrollers = true
        rowsScroll.documentView = rowsClip

        errorLabel.identifier = id(SubAgentsID.error)
        errorLabel.font = Theme.Font.ui(Theme.Sheet.problemSize)
        errorLabel.textColor = Theme.Color.del
        problemsLabel.identifier = id(SubAgentsID.formProblems)
        problemsLabel.font = Theme.Font.ui(Theme.Sheet.problemSize)
        problemsLabel.textColor = Theme.Color.del

        nameField.identifier = id(SubAgentsID.formName)
        descriptionField.identifier = id(SubAgentsID.formDescription)
        for field in [nameField, descriptionField] { field.delegate = self }

        familyPopup.identifier = id(SubAgentsID.formFamily)
        familyPopup.font = Theme.Font.ui(13)
        familyPopup.appearance = NSAppearance(named: .darkAqua)
        familyPopup.menu?.autoenablesItems = false
        for (family, title, enabled) in [("claude", "Claude", true), ("opencode", "OpenCode", true), ("codex", "Codex: not supported yet", false)] {
            let item = NSMenuItem(title: title, action: #selector(familyChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = family
            item.isEnabled = enabled
            familyPopup.menu?.addItem(item)
        }

        modelCombo.identifier = id(SubAgentsID.formModel)
        modelCombo.font = Theme.Font.ui(13)
        modelCombo.appearance = NSAppearance(named: .darkAqua)
        modelCombo.completes = false
        modelCombo.delegate = self

        styleArea(promptScroll, identifier: SubAgentsID.formPrompt)
        styleArea(toolsScroll, identifier: SubAgentsID.formTools)
        toolsHint.identifier = id(SubAgentsID.formToolsHint)

        saveButton.identifier = id(SubAgentsID.save)
        saveButton.onPress = { [weak self] in
            guard let self, let form = self.form, form.validate().isEmpty else { return }
            self.onAction?(.upsert(form.subagent()))
        }
        removeButton.identifier = id(SubAgentsID.remove)
        removeButton.onPress = { [weak self] in
            guard let self, let form = self.form, !form.isNew else { return }
            self.onAction?(.remove(subagentID: form.subagentID))
        }
        cancelButton.identifier = id(SubAgentsID.cancel)
        cancelButton.onPress = { [weak self] in self?.onAction?(.cancel) }

        for view in [listTitle, addButton, rowsScroll] { listView.addSubview(view) }
        for view in [formTitle, nameLabel, nameField, familyLabel, familyPopup, descriptionLabel, descriptionField,
                     promptLabel, promptScroll, modelLabel, modelCombo, toolsLabel, toolsScroll, toolsHint,
                     problemsLabel, saveButton, removeButton, cancelButton] {
            formView.addSubview(view)
        }
        addSubview(listView)
        addSubview(formView)
        // One error label for both modes; `layout()` puts it.
        addSubview(errorLabel)
    }

    private func styleArea(_ scroll: NSScrollView, identifier: String) {
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.wantsLayer = true
        scroll.layer?.backgroundColor = Theme.Color.raised.cgColor
        scroll.layer?.cornerRadius = Theme.Sheet.fieldRadius
        guard let view = scroll.documentView as? NSTextView else { return }
        view.identifier = id(identifier)
        view.drawsBackground = false
        view.font = Theme.Font.ui(13)
        view.textColor = Theme.Color.text
        view.insertionPointColor = Theme.Color.text
        view.textContainerInset = NSSize(width: Theme.Sheet.fieldPaddingX, height: 6)
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.delegate = self
    }

    // MARK: the model

    private func apply(_ new: SubAgentsModel) {
        current = new
        switch (new.form, form) {
        case (nil, _):
            form = nil
        case (let incoming?, var copy?) where incoming.subagentID == copy.subagentID:
            // The prompt that arrived is taken; what was typed stays.
            if incoming.promptLoaded, !copy.promptLoaded {
                copy.prompt = incoming.prompt
                copy.promptLoaded = true
                form = copy
                syncPrompt()
            }
        case (let incoming?, _):
            form = incoming
            syncAll()
        }
        errorLabel.stringValue = new.error
        rebuildRows()
        updateState()
    }

    private func rebuildRows() {
        for view in rowViews { view.removeFromSuperview() }
        rowViews = current.rows.map { row in
            switch row {
            case .family(let title, let enabled):
                let label = shellLabel(title, font: Theme.Font.ui(12, .semibold), color: enabled ? Theme.Color.soft : Theme.Color.mute)
                label.identifier = id(SubAgentsID.family(title))
                return label
            case .subagent(let subagentID, let name, let detail):
                let button = SubAgentsRowButton(name: name, detail: detail)
                button.identifier = id(SubAgentsID.row(subagentID))
                button.onPress = { [weak self] in self?.onAction?(.read(subagentID: subagentID)) }
                return button
            }
        }
        for view in rowViews { rowsClip.addSubview(view) }
        needsLayout = true
    }

    /// Puts every control of the form in line with the copy.
    private func syncAll() {
        guard let form else { return }
        nameField.stringValue = form.name
        descriptionField.stringValue = form.description
        modelCombo.stringValue = form.model
        toolsView?.string = form.toolsText
        syncPrompt()
    }

    private func syncPrompt() {
        guard let form, let view = promptView else { return }
        if form.promptLoaded {
            view.string = form.prompt
            view.textColor = Theme.Color.text
            view.isEditable = true
        } else {
            view.string = "Reading the prompt…"
            view.textColor = Theme.Color.mute
            view.isEditable = false
        }
    }

    /// What follows from the copy: the pop-up, the model hints, the problems
    /// and the buttons.
    private func updateState() {
        listView.isHidden = form != nil
        formView.isHidden = form == nil
        guard let form else {
            needsLayout = true
            return
        }
        let index = familyPopup.menu?.items.firstIndex { $0.representedObject as? String == form.family }
        if let index { familyPopup.selectItem(at: index) } else { familyPopup.select(nil) }

        let hints = form.family == "claude" ? ["haiku", "sonnet", "opus"] : []
        if modelCombo.numberOfItems != hints.count {
            modelCombo.removeAllItems()
            modelCombo.addItems(withObjectValues: hints)
        }

        let problems = form.validate()
        problemsLabel.stringValue = problems.joined(separator: "\n")
        problemsLabel.isHidden = problems.isEmpty
        saveButton.isEnabled = problems.isEmpty
        removeButton.isHidden = form.isNew
        formTitle.stringValue = form.isNew ? "New sub-agent" : "Sub-agent"
        needsLayout = true
    }

    // MARK: input

    @objc private func familyChosen(_ sender: NSMenuItem) {
        guard let family = sender.representedObject as? String else { return }
        form?.family = family
        updateState()
    }

    public func controlTextDidChange(_ notification: Notification) {
        guard form != nil, let field = notification.object as? NSTextField else { return }
        if field === nameField {
            form?.name = field.stringValue
        } else if field === descriptionField {
            form?.description = field.stringValue
        } else if field === modelCombo {
            form?.model = field.stringValue
        }
        updateState()
    }

    public func comboBoxSelectionDidChange(_ notification: Notification) {
        // The text of the box is not yet the choice at this point.
        guard form != nil, let choice = modelCombo.objectValueOfSelectedItem as? String else { return }
        form?.model = choice
        updateState()
    }

    public func textDidChange(_ notification: Notification) {
        guard form != nil, let view = notification.object as? NSTextView else { return }
        if view === promptView, form?.promptLoaded == true {
            form?.prompt = view.string
        } else if view === toolsView {
            form?.toolsText = view.string
        }
        updateState()
    }

    // MARK: layout

    private func wrappedHeight(_ label: NSTextField, width: CGFloat) -> CGFloat {
        guard !label.isHidden, !label.stringValue.isEmpty else { return 0 }
        let box = (label.stringValue as NSString).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin],
            attributes: [.font: label.font ?? Theme.Font.ui(13)]
        )
        return ceil(box.height)
    }

    public override func layout() {
        super.layout()
        listView.frame = bounds
        formView.frame = bounds
        let pad = Theme.Sheet.padding
        let width = max(0, bounds.width - pad * 2)
        let gap = Theme.Sheet.gap
        let errorHeight = wrappedHeight(errorLabel, width: width)
        errorLabel.isHidden = errorHeight == 0

        if form == nil {
            listTitle.frame = NSRect(x: pad, y: pad, width: max(0, width - 80), height: Theme.Sheet.titleHeight)
            let addWidth = addButton.fittedWidth
            addButton.frame = NSRect(x: bounds.width - pad - addWidth, y: pad - 4, width: addWidth, height: Theme.Sheet.buttonHeight)
            var y = pad + Theme.Sheet.titleHeight + Theme.Sheet.titleBottom
            errorLabel.frame = NSRect(x: pad, y: y, width: width, height: errorHeight)
            if errorHeight > 0 { y += errorHeight + gap }
            rowsScroll.frame = NSRect(x: pad, y: y, width: width, height: max(0, bounds.height - y - pad))
            var rowY: CGFloat = 0
            for view in rowViews {
                let isHead = view is NSTextField
                let height = isHead ? Theme.Sheet.rowHeight - 4 : Theme.Sheet.rowHeight
                if isHead, rowY > 0 { rowY += gap }
                view.frame = NSRect(x: 0, y: rowY, width: width, height: height)
                rowY += height
            }
            rowsClip.frame = NSRect(x: 0, y: 0, width: width, height: max(rowY, rowsScroll.contentSize.height))
            return
        }

        let label = Theme.Sheet.labelHeight
        let labelGap = Theme.Sheet.labelGap
        let field = Theme.Sheet.fieldHeight
        let toolsHeight: CGFloat = 72
        let problemsHeight = wrappedHeight(problemsLabel, width: width)
        let errorBlock = errorHeight > 0 ? errorHeight + gap : 0
        let problemsBlock = problemsHeight > 0 ? problemsHeight + gap : 0
        // Everything of the form but the prompt, from the top to the buttons.
        let fixed = pad + Theme.Sheet.titleHeight + Theme.Sheet.titleBottom
            + (label + labelGap + field + gap) * 4
            + label + labelGap + gap
            + label + labelGap + toolsHeight + 2 + Theme.Sheet.metaSize + gap
            + problemsBlock + errorBlock + Theme.Sheet.buttonHeight + pad
        let promptHeight = max(80, bounds.height - fixed)

        var y = pad
        formTitle.frame = NSRect(x: pad, y: y, width: width, height: Theme.Sheet.titleHeight)
        y += Theme.Sheet.titleHeight + Theme.Sheet.titleBottom
        func place(_ caption: NSView, _ control: NSView, height: CGFloat, width controlWidth: CGFloat? = nil) {
            caption.frame = NSRect(x: pad, y: y, width: width, height: label)
            y += label + labelGap
            control.frame = NSRect(x: pad, y: y, width: controlWidth ?? width, height: height)
            y += height + gap
        }
        place(nameLabel, nameField, height: field)
        place(familyLabel, familyPopup, height: field, width: 240)
        place(descriptionLabel, descriptionField, height: field)
        place(promptLabel, promptScroll, height: promptHeight)
        place(modelLabel, modelCombo, height: field, width: 320)
        place(toolsLabel, toolsScroll, height: toolsHeight)
        // The hint sits under the tools, in the gap that `place` left.
        toolsHint.frame = NSRect(x: pad, y: y - gap + 2, width: width, height: Theme.Sheet.metaSize + 4)
        y += Theme.Sheet.metaSize + 2
        problemsLabel.frame = NSRect(x: pad, y: y, width: width, height: problemsHeight)
        if problemsHeight > 0 { y += problemsHeight + gap }
        errorLabel.frame = NSRect(x: pad, y: y, width: width, height: errorHeight)
        if errorHeight > 0 { y += errorHeight + gap }

        var x = bounds.width - pad
        for button in [saveButton, cancelButton] {
            let buttonWidth = button.fittedWidth
            x -= buttonWidth
            button.frame = NSRect(x: x, y: y, width: buttonWidth, height: Theme.Sheet.buttonHeight)
            x -= Theme.Sheet.buttonGap
        }
        removeButton.frame = NSRect(x: pad, y: y, width: removeButton.fittedWidth, height: Theme.Sheet.buttonHeight)
    }
}

// MARK: pieces

@MainActor
private func subAgentsLabel(_ text: String) -> NSTextField {
    shellLabel(text, font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.soft)
}

/// A one-line field with the look of the sheets.
@MainActor
private func subAgentsField() -> NSTextField {
    let field = NSTextField(string: "")
    field.isBordered = false
    field.isBezeled = false
    field.drawsBackground = true
    field.backgroundColor = Theme.Color.raised
    field.textColor = Theme.Color.text
    field.font = Theme.Font.ui(13)
    field.focusRingType = .none
    field.lineBreakMode = .byTruncatingTail
    field.wantsLayer = true
    field.layer?.cornerRadius = Theme.Sheet.fieldRadius
    return field
}

/// A pill button. It reports a press through `onPress`; the owner sets
/// `isEnabled`.
@MainActor
private final class SubAgentsButton: NSButton {
    enum Kind { case plain, main, destroy }

    var onPress: (@MainActor () -> Void)?
    private let kind: Kind

    init(title: String, kind: Kind = .plain) {
        self.kind = kind
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        target = self
        action = #selector(fire)
        wantsLayer = true
        layer?.cornerRadius = Theme.Sheet.buttonRadius
        applyLook()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("this button is made in code")
    }

    override var isEnabled: Bool {
        didSet { applyLook() }
    }

    var fittedWidth: CGFloat {
        shellTextSize(title, font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium)).width + Theme.Sheet.buttonPaddingX * 2
    }

    private func applyLook() {
        let background: NSColor
        let color: NSColor
        switch (kind, isEnabled) {
        case (.main, true): (background, color) = (Theme.Color.text, Theme.Color.bg)
        case (.destroy, _): (background, color) = (Theme.Color.del, Theme.Color.bg)
        default: (background, color) = (Theme.Color.raised, isEnabled ? Theme.Color.text : Theme.Color.mute)
        }
        layer?.backgroundColor = background.cgColor
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium), .foregroundColor: color]
        )
    }

    @objc private func fire() {
        onPress?()
    }
}

/// A sub-agent of the list: a control, with its name at the left and its
/// detail at the right.
@MainActor
private final class SubAgentsRowButton: NSButton {
    var onPress: (@MainActor () -> Void)?
    private let nameLabel: NSTextField
    private let detailLabel: NSTextField

    init(name: String, detail: String) {
        nameLabel = shellLabel(name, font: Theme.Font.ui(13), color: Theme.Color.text)
        detailLabel = shellLabel(detail, font: Theme.Font.ui(Theme.Sheet.metaSize), color: Theme.Color.mute)
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        target = self
        action = #selector(fire)
        addSubview(nameLabel)
        addSubview(detailLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("this row is made in code")
    }

    override var isFlipped: Bool { true }

    /// The labels do not take the click: the whole row is the control.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func layout() {
        super.layout()
        let detailWidth = min(fittedSize(detailLabel).width, bounds.width / 2)
        let nameWidth = max(0, bounds.width - detailWidth - 12 - 16)
        let nameHeight = fittedSize(nameLabel).height
        let detailHeight = fittedSize(detailLabel).height
        nameLabel.frame = NSRect(x: 8, y: (bounds.height - nameHeight) / 2, width: nameWidth, height: nameHeight)
        detailLabel.frame = NSRect(x: bounds.width - detailWidth - 8, y: (bounds.height - detailHeight) / 2, width: detailWidth, height: detailHeight)
    }

    @objc private func fire() {
        onPress?()
    }
}
