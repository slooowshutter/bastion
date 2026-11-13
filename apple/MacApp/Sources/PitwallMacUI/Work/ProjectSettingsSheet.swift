import AppKit
import PitwallKit

// Card A14. The settings of a project. CONTRACTS-2.md sections 3.1 and 4:
// five of them live in `pitwall.json` of the project, three stay in the engine.

/// The numbers of the rules of CONTRACTS-2.md 3.1 that this card needs. They
/// are written once, here.
private enum NameLimits {
    /// A path of the three lists: at most this many UTF-8 bytes.
    static let pathBytes = 255
    /// A project name: at most this many characters after trimming.
    static let nameCharacters = 64
    /// A branch prefix: at most this many characters.
    static let branchPrefixCharacters = 32
}

/// The fields of the sheet, as the owner types them.
public struct ProjectSettingsForm: Equatable, Sendable {
    public var projectID: String
    public var name: String
    public var organizationID: String
    public var baseBranch: String
    /// One pattern for each line.
    public var copyList: String
    /// One folder for each line.
    public var sharedFolders: String
    /// A new text is a command that the owner did not approve yet: the tick
    /// goes away, and comes back only for the text that the host has approved.
    public var setupCommand: String {
        didSet {
            guard setupCommand != oldValue else { return }
            approveSetup = savedApproved && trimmedSetupCommand == saved.setupCommand
        }
    }
    /// The tick "Run this command by itself in new workspaces" (CONTRACTS-2.md
    /// section 12, item 22). True: the owner approves the setup command of
    /// this form. False on a save of the settings: the host takes a stored
    /// approval back.
    public var approveSetup: Bool
    /// One folder name for each line.
    public var rebuildable: String
    public var branchPrefix: String
    /// The five settings of the file as the host sent them. `update` leaves
    /// `settings` out of its command when the form still says the same, so
    /// that a new name alone never writes `pitwall.json`.
    public let saved: PWProjectSettings
    /// True when the host has approved `saved.setupCommand` already.
    private let savedApproved: Bool

    /// The form of a project as the host sent it. A list becomes its lines.
    /// `saved` is `project.settings`.
    public init(project: PWProject) {
        projectID = project.projectID
        name = project.name
        organizationID = project.organizationID
        baseBranch = project.settings.baseBranch
        copyList = project.settings.copyList.joined(separator: "\n")
        sharedFolders = project.settings.sharedFolders.joined(separator: "\n")
        setupCommand = project.settings.setupCommand
        rebuildable = project.settings.rebuildable.joined(separator: "\n")
        branchPrefix = project.branchPrefix
        saved = project.settings
        savedApproved = project.setupApproved
        approveSetup = project.setupApproved
    }

    private var trimmedSetupCommand: String {
        setupCommand.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public enum Problem: Error, Equatable, Sendable {
        /// The name is empty after trimming, or longer than 64 characters,
        /// or holds a "/" or a control character.
        case name
        case baseBranch
        /// A line that is not a path of CONTRACTS-2.md 3.1. `field` is
        /// "copyList", "sharedFolders" or "rebuildable", and `line` is the text.
        case path(field: String, line: String)
        case branchPrefix
    }

    /// True for a path that CONTRACTS-2.md 3.1 allows in the three lists.
    public static func isValidPath(_ path: String) -> Bool {
        guard !path.isEmpty, path.utf8.count <= NameLimits.pathBytes else { return false }
        guard !path.hasPrefix("/") else { return false }
        guard !Self.holdsControl(path) else { return false }
        for part in path.split(separator: "/", omittingEmptySubsequences: false) {
            if part.isEmpty || part == "." || part == ".." || part == ".git" { return false }
        }
        return true
    }

    /// The lines of a text field as a list: each line trimmed, empty lines
    /// dropped, the order kept, a line that is there twice kept one time.
    public static func lines(_ text: String) -> [String] {
        var out: [String] = []
        for piece in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || out.contains(line) { continue }
            out.append(line)
        }
        return out
    }

    /// The command for the host, or the first problem, in the order: name,
    /// base branch, copy list, shared folders, rebuildable, branch prefix.
    /// The base branch must not be empty and must hold no space and no
    /// control character. The setup command is trimmed. `settings` is set in
    /// the command (`hasSettings`) only when the five settings of the form
    /// differ from `saved`, or when the tick is not what the host has for
    /// this command. Whenever `settings` is set, `approveSetup` of the
    /// command is the tick as it stands (never set for an empty command):
    /// the host stores the approval for the text of the same request when
    /// it is true, and removes a stored approval when it is false
    /// (CONTRACTS-2.md section 6.1, step 7).
    public func update() -> Result<PWUpdateProject, Problem> {
        guard isValidName(name) else { return .failure(.name) }
        guard !baseBranch.isEmpty, !baseBranch.contains(" "), !Self.holdsControl(baseBranch) else {
            return .failure(.baseBranch)
        }

        let copyLines = Self.lines(copyList)
        if let bad = copyLines.first(where: { !Self.isValidPath($0) }) {
            return .failure(.path(field: "copyList", line: bad))
        }
        let sharedLines = Self.lines(sharedFolders)
        if let bad = sharedLines.first(where: { !Self.isValidPath($0) }) {
            return .failure(.path(field: "sharedFolders", line: bad))
        }
        let rebuildLines = Self.lines(rebuildable)
        if let bad = rebuildLines.first(where: { !Self.isValidPath($0) }) {
            return .failure(.path(field: "rebuildable", line: bad))
        }
        guard isValidBranchPrefix(branchPrefix) else { return .failure(.branchPrefix) }

        var command = PWUpdateProject()
        command.projectID = projectID
        command.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        command.organizationID = organizationID
        command.branchPrefix = branchPrefix

        let trimmedSetup = trimmedSetupCommand
        // An empty command has no tick: there is nothing to approve.
        let tick = approveSetup && !trimmedSetup.isEmpty
        let hostHasTick = savedApproved && !trimmedSetup.isEmpty && trimmedSetup == saved.setupCommand
        let settingsChanged = baseBranch != saved.baseBranch
            || copyLines != saved.copyList
            || sharedLines != saved.sharedFolders
            || trimmedSetup != saved.setupCommand
            || rebuildLines != saved.rebuildable
        if settingsChanged || tick != hostHasTick {
            var settings = PWProjectSettings()
            settings.baseBranch = baseBranch
            settings.copyList = copyLines
            settings.sharedFolders = sharedLines
            settings.setupCommand = trimmedSetup
            settings.rebuildable = rebuildLines
            command.settings = settings
            command.approveSetup = tick
        }
        return .success(command)
    }

    /// Where the settings came from, for the line under the title:
    /// - ENGINE: "No pitwall.json yet. Saving makes it."
    /// - FILE: "From pitwall.json."
    /// - FILE_CHANGED: "From pitwall.json, with changes that are not committed."
    /// - FILE_BROKEN: "pitwall.json cannot be read: <error>. Fix the file to change these settings."
    /// - anything else: an empty text.
    public static func sourceText(_ source: PWSettingsSource, error: String) -> String {
        switch source {
        case .engine: return "No pitwall.json yet. Saving makes it."
        case .file: return "From pitwall.json."
        case .fileChanged: return "From pitwall.json, with changes that are not committed."
        case .fileBroken: return "pitwall.json cannot be read: \(error). Fix the file to change these settings."
        default: return ""
        }
    }

    /// True for a name of CONTRACTS-2.md 3.1: 1 to 64 characters after
    /// trimming, no "/", no control character.
    private func isValidName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= NameLimits.nameCharacters else { return false }
        guard !trimmed.contains("/"), !Self.holdsControl(trimmed) else { return false }
        return true
    }

    /// True for a branch prefix of CONTRACTS-2.md 3.1: empty, or at most 32
    /// characters of the allowed set, with no "..", not starting with "-"
    /// or "/".
    private func isValidBranchPrefix(_ prefix: String) -> Bool {
        if prefix.isEmpty { return true }
        guard prefix.count <= NameLimits.branchPrefixCharacters else { return false }
        guard !prefix.hasPrefix("-"), !prefix.hasPrefix("/"), !prefix.contains("..") else { return false }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._/-")
        return prefix.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// True when the text holds a control character.
    private static func holdsControl(_ text: String) -> Bool {
        text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
}

public enum ProjectSettingsAction: Equatable, Sendable {
    /// The owner typed: the new form.
    case change(ProjectSettingsForm)
    case save(PWUpdateProject)
    case cancel
}

public enum ProjectSettingsID {
    public static let source = "project.source"
    public static let name = "project.name"
    public static let organization = "project.organization"
    public static let baseBranch = "project.baseBranch"
    public static let copyList = "project.copyList"
    public static let sharedFolders = "project.sharedFolders"
    public static let setupCommand = "project.setupCommand"
    public static let approveSetup = "project.approveSetup"
    public static let rebuildable = "project.rebuildable"
    public static let branchPrefix = "project.branchPrefix"
    public static let problem = "project.problem"
    public static let save = "project.save"
    public static let cancel = "project.cancel"
}

@MainActor
public final class ProjectSettingsSheet: NSView, NSTextViewDelegate {
    public static let size = NSSize(width: 560, height: 620)

    public var form: ProjectSettingsForm {
        didSet { render() }
    }

    /// Why the host refused the last save. `nil`: no error. It shows in the
    /// place of the problem while the form itself has none.
    public var hostError: String? {
        didSet { render() }
    }

    public var onAction: ((ProjectSettingsAction) -> Void)?

    private let organizations: [PWOrganization]
    private let sourceText: String

    private let titleField: NSTextField
    private let sourceField: NSTextField
    private let sharedHeading: NSTextField
    private let hostHeading: NSTextField

    private let baseBranchLabel: NSTextField
    private let baseBranchField: NSTextField
    private let copyListLabel: NSTextField
    private let copyListView: NSTextView
    private let sharedFoldersLabel: NSTextField
    private let sharedFoldersView: NSTextView
    private let setupCommandLabel: NSTextField
    private let setupCommandField: NSTextField
    private let approveSetupButton: NSButton
    private let rebuildableLabel: NSTextField
    private let rebuildableView: NSTextView

    private let nameLabel: NSTextField
    private let nameField: NSTextField
    private let organizationLabel: NSTextField
    private let organizationButton: NSPopUpButton
    private let branchPrefixLabel: NSTextField
    private let branchPrefixField: NSTextField

    private let problemField: NSTextField
    private let saveButton: NSButton
    private let cancelButton: NSButton

    /// True while `render` puts the form into the controls, so that no
    /// action goes out for what a person did not do.
    private var isRendering = false

    /// `sourceText` is the line of `ProjectSettingsForm.sourceText`.
    public init(form: ProjectSettingsForm, organizations: [PWOrganization], sourceText: String) {
        self.form = form
        self.organizations = organizations
        self.sourceText = sourceText

        titleField = Self.makeLabel("Project settings", size: Theme.Metric.headerTitleSize, weight: .semibold, color: Theme.Color.text)
        sourceField = Self.makeLabel("", size: Theme.Metric.headerMetaSize, color: Theme.Color.mute)
        sharedHeading = Self.makeLabel("In pitwall.json, shared with the repository", size: Theme.Metric.headerMetaSize, weight: .semibold, color: Theme.Color.soft)
        hostHeading = Self.makeLabel("Only on this host", size: Theme.Metric.headerMetaSize, weight: .semibold, color: Theme.Color.soft)

        baseBranchLabel = Self.makeLabel("Base branch", size: Theme.Metric.headerMetaSize, color: Theme.Color.soft)
        baseBranchField = Self.makeField(id: ProjectSettingsID.baseBranch)
        copyListLabel = Self.makeLabel("Files to copy", size: Theme.Metric.headerMetaSize, color: Theme.Color.soft)
        copyListView = Self.makeTextView(id: ProjectSettingsID.copyList)
        sharedFoldersLabel = Self.makeLabel("Shared folders", size: Theme.Metric.headerMetaSize, color: Theme.Color.soft)
        sharedFoldersView = Self.makeTextView(id: ProjectSettingsID.sharedFolders)
        setupCommandLabel = Self.makeLabel("Setup command", size: Theme.Metric.headerMetaSize, color: Theme.Color.soft)
        setupCommandField = Self.makeField(id: ProjectSettingsID.setupCommand)
        approveSetupButton = NSButton(checkboxWithTitle: "", target: nil, action: nil)
        rebuildableLabel = Self.makeLabel("Folders that can be built again", size: Theme.Metric.headerMetaSize, color: Theme.Color.soft)
        rebuildableView = Self.makeTextView(id: ProjectSettingsID.rebuildable)

        nameLabel = Self.makeLabel("Name", size: Theme.Metric.headerMetaSize, color: Theme.Color.soft)
        nameField = Self.makeField(id: ProjectSettingsID.name)
        organizationLabel = Self.makeLabel("Organization", size: Theme.Metric.headerMetaSize, color: Theme.Color.soft)
        organizationButton = NSPopUpButton(frame: .zero, pullsDown: false)
        branchPrefixLabel = Self.makeLabel("Branch prefix", size: Theme.Metric.headerMetaSize, color: Theme.Color.soft)
        branchPrefixField = Self.makeField(id: ProjectSettingsID.branchPrefix)

        problemField = Self.makeLabel("", size: Theme.Metric.headerMetaSize, color: Theme.Color.del)
        saveButton = Self.makeButton("Save", id: ProjectSettingsID.save)
        cancelButton = Self.makeButton("Cancel", id: ProjectSettingsID.cancel)

        super.init(frame: NSRect(origin: .zero, size: Self.size))

        sourceField.identifier = NSUserInterfaceItemIdentifier(ProjectSettingsID.source)
        problemField.identifier = NSUserInterfaceItemIdentifier(ProjectSettingsID.problem)

        for field in [baseBranchField, setupCommandField, nameField, branchPrefixField] {
            field.target = self
            field.action = #selector(fieldChanged(_:))
        }
        organizationButton.identifier = NSUserInterfaceItemIdentifier(ProjectSettingsID.organization)
        organizationButton.target = self
        organizationButton.action = #selector(organizationChanged(_:))
        organizationButton.font = Theme.Font.ui(Theme.Metric.headerTitleSize)
        for organization in organizations {
            organizationButton.addItem(withTitle: organization.name)
            organizationButton.lastItem?.representedObject = organization.organizationID
        }

        approveSetupButton.identifier = NSUserInterfaceItemIdentifier(ProjectSettingsID.approveSetup)
        approveSetupButton.appearance = NSAppearance(named: .darkAqua)
        approveSetupButton.attributedTitle = NSAttributedString(
            string: "Run this command by itself in new workspaces",
            attributes: [.font: Theme.Font.ui(Theme.Metric.headerMetaSize), .foregroundColor: Theme.Color.soft])
        approveSetupButton.target = self
        approveSetupButton.action = #selector(approveSetupChanged(_:))

        copyListView.delegate = self
        sharedFoldersView.delegate = self
        rebuildableView.delegate = self

        saveButton.target = self
        saveButton.action = #selector(savePressed)
        cancelButton.target = self
        cancelButton.action = #selector(cancelPressed)

        addSubview(titleField)
        addSubview(sourceField)
        addSubview(sharedHeading)
        addSubview(hostHeading)
        addSubview(baseBranchLabel)
        addSubview(baseBranchField)
        addSubview(copyListLabel)
        addSubview(copyListView)
        addSubview(sharedFoldersLabel)
        addSubview(sharedFoldersView)
        addSubview(setupCommandLabel)
        addSubview(setupCommandField)
        addSubview(approveSetupButton)
        addSubview(rebuildableLabel)
        addSubview(rebuildableView)
        addSubview(nameLabel)
        addSubview(nameField)
        addSubview(organizationLabel)
        addSubview(organizationButton)
        addSubview(branchPrefixLabel)
        addSubview(branchPrefixField)
        addSubview(problemField)
        addSubview(saveButton)
        addSubview(cancelButton)

        render()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("this view is made in code")
    }

    public override var isFlipped: Bool { true }

    /// The sheet draws on the surface color of the shell.
    public override func draw(_ dirtyRect: NSRect) {
        Theme.Color.surface.setFill()
        dirtyRect.fill()
    }

    // MARK: - The form into the controls

    private func render() {
        isRendering = true
        defer { isRendering = false }

        // A control that says the same already is left alone: a new value
        // would move the cursor of the owner to the end of his text.
        sourceField.stringValue = sourceText
        Self.put(form.baseBranch, into: baseBranchField)
        Self.put(form.copyList, into: copyListView)
        Self.put(form.sharedFolders, into: sharedFoldersView)
        Self.put(form.setupCommand, into: setupCommandField)
        Self.put(form.rebuildable, into: rebuildableView)
        // The tick is for a command that exists.
        approveSetupButton.isHidden = form.setupCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        approveSetupButton.state = form.approveSetup ? .on : .off

        Self.put(form.name, into: nameField)
        if let index = organizations.firstIndex(where: { $0.organizationID == form.organizationID }) {
            organizationButton.selectItem(at: index)
        }
        Self.put(form.branchPrefix, into: branchPrefixField)

        switch form.update() {
        case .success:
            problemField.stringValue = hostError ?? ""
            saveButton.isEnabled = true
        case .failure(let problem):
            problemField.stringValue = Self.problemText(problem)
            saveButton.isEnabled = false
        }
        needsLayout = true
    }

    private static func put(_ text: String, into field: NSTextField) {
        if field.stringValue != text { field.stringValue = text }
    }

    private static func put(_ text: String, into view: NSTextView) {
        if view.string != text { view.string = text }
    }

    private static func problemText(_ problem: ProjectSettingsForm.Problem) -> String {
        switch problem {
        case .name:
            return "The name must be 1 to 64 characters, with no “/”."
        case .baseBranch:
            return "The base branch must not be empty and must hold no space."
        case .path(let field, let line):
            return "\(fieldTitle(field)): “\(line)” is not a valid path."
        case .branchPrefix:
            return "The branch prefix is not valid."
        }
    }

    private static func fieldTitle(_ field: String) -> String {
        switch field {
        case "copyList": return "Files to copy"
        case "sharedFolders": return "Shared folders"
        case "rebuildable": return "Folders that can be built again"
        default: return field
        }
    }

    // MARK: - The actions of the controls

    @objc private func fieldChanged(_ sender: NSTextField) {
        guard !isRendering else { return }
        var next = form
        switch sender.identifier?.rawValue {
        case ProjectSettingsID.name: next.name = sender.stringValue
        case ProjectSettingsID.baseBranch: next.baseBranch = sender.stringValue
        case ProjectSettingsID.setupCommand: next.setupCommand = sender.stringValue
        case ProjectSettingsID.branchPrefix: next.branchPrefix = sender.stringValue
        default: return
        }
        onAction?(.change(next))
    }

    @objc private func organizationChanged(_ sender: NSPopUpButton) {
        guard !isRendering else { return }
        guard let id = sender.selectedItem?.representedObject as? String else { return }
        var next = form
        next.organizationID = id
        onAction?(.change(next))
    }

    @objc private func approveSetupChanged(_ sender: NSButton) {
        guard !isRendering else { return }
        var next = form
        next.approveSetup = sender.state == .on
        // The sheet never changes its own form: the tick shows the form
        // until the owner of the sheet gives the new one.
        sender.state = form.approveSetup ? .on : .off
        onAction?(.change(next))
    }

    @objc private func savePressed() {
        guard !isRendering else { return }
        // A field that the owner still types in ends its edit first, so its
        // text is in the form that is saved.
        if let editor = window?.firstResponder as? NSTextView, editor.isFieldEditor, editor.isDescendant(of: self) {
            window?.makeFirstResponder(nil)
        }
        if case .success(let command) = form.update() {
            onAction?(.save(command))
        }
    }

    @objc private func cancelPressed() {
        onAction?(.cancel)
    }

    public func textDidChange(_ notification: Notification) {
        guard !isRendering else { return }
        guard let view = notification.object as? NSTextView, let id = view.identifier?.rawValue else { return }
        var next = form
        switch id {
        case ProjectSettingsID.copyList: next.copyList = view.string
        case ProjectSettingsID.sharedFolders: next.sharedFolders = view.string
        case ProjectSettingsID.rebuildable: next.rebuildable = view.string
        default: return
        }
        onAction?(.change(next))
    }

    // MARK: - Layout

    public override func layout() {
        super.layout()
        let left: CGFloat = 24
        let width = bounds.width - 48
        let right = left + width
        var y: CGFloat = 18

        titleField.frame = NSRect(x: left, y: y, width: width, height: 18)
        y += 18 + 4
        sourceField.frame = NSRect(x: left, y: y, width: width, height: 15)
        y += 15 + 14
        sharedHeading.frame = NSRect(x: left, y: y, width: width, height: 15)
        y += 15 + 6

        stack(baseBranchLabel, baseBranchField, controlHeight: 20, at: left, width: width, y: &y)
        stack(copyListLabel, copyListView, controlHeight: 48, at: left, width: width, y: &y)
        stack(sharedFoldersLabel, sharedFoldersView, controlHeight: 34, at: left, width: width, y: &y)
        stack(setupCommandLabel, setupCommandField, controlHeight: 20, at: left, width: width, y: &y)
        if !approveSetupButton.isHidden {
            approveSetupButton.frame = NSRect(x: left, y: y - 1, width: width, height: 18)
            y += 18 + 6
        }
        stack(rebuildableLabel, rebuildableView, controlHeight: 34, at: left, width: width, y: &y)
        y += 6

        hostHeading.frame = NSRect(x: left, y: y, width: width, height: 15)
        y += 15 + 6
        stack(nameLabel, nameField, controlHeight: 20, at: left, width: width, y: &y)
        stack(organizationLabel, organizationButton, controlHeight: 22, at: left, width: width, y: &y)
        stack(branchPrefixLabel, branchPrefixField, controlHeight: 20, at: left, width: width, y: &y)
        y += 6

        problemField.frame = NSRect(x: left, y: y, width: width, height: 15)
        y += 15 + 6

        let buttonWidth: CGFloat = 80
        let buttonHeight: CGFloat = 22
        saveButton.frame = NSRect(x: right - buttonWidth, y: y, width: buttonWidth, height: buttonHeight)
        cancelButton.frame = NSRect(x: right - buttonWidth - 8 - buttonWidth, y: y, width: buttonWidth, height: buttonHeight)
    }

    private func stack(_ label: NSTextField, _ control: NSView, controlHeight: CGFloat, at x: CGFloat, width: CGFloat, y: inout CGFloat) {
        label.frame = NSRect(x: x, y: y, width: width, height: 15)
        y += 15 + 3
        control.frame = NSRect(x: x, y: y, width: width, height: controlHeight)
        y += controlHeight + 6
    }

    // MARK: - The controls

    private static func makeLabel(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor) -> NSTextField {
        shellLabel(text, font: Theme.Font.ui(size, weight), color: color)
    }

    private static func makeField(id: String) -> NSTextField {
        let field = NSTextField()
        field.identifier = NSUserInterfaceItemIdentifier(id)
        field.font = Theme.Font.ui(Theme.Metric.headerTitleSize)
        field.textColor = Theme.Color.body
        field.backgroundColor = Theme.Color.raised
        field.drawsBackground = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.isEditable = true
        field.isSelectable = true
        field.focusRingType = .none
        field.lineBreakMode = .byTruncatingTail
        return field
    }

    private static func makeTextView(id: String) -> NSTextView {
        let view = NSTextView(frame: .zero)
        view.identifier = NSUserInterfaceItemIdentifier(id)
        view.font = Theme.Font.ui(Theme.Metric.headerMetaSize)
        view.textColor = Theme.Color.body
        view.backgroundColor = Theme.Color.raised
        view.drawsBackground = true
        view.isRichText = false
        view.isEditable = true
        view.isSelectable = true
        view.allowsUndo = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.autoresizingMask = []
        view.textContainerInset = NSSize(width: 6, height: 5)
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.lineFragmentPadding = 0
        return view
    }

    private static func makeButton(_ title: String, id: String) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 6
        button.layer?.backgroundColor = Theme.Color.raised.cgColor
        button.attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: Theme.Font.ui(Theme.Metric.headerTitleSize, .medium), .foregroundColor: Theme.Color.text]
        )
        button.focusRingType = .none
        return button
    }
}
