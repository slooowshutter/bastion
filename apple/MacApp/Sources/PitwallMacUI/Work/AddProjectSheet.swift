import AppKit
import PitwallKit

// Card A12. The sheet "Add a project", with its three ways and the folder
// picker of the host. CONTRACTS-2.md sections 3.1, 5.1 and 5.2,
// ARCHITECTURE.md section 22.1.

public enum AddProjectMode: String, Equatable, Sendable, CaseIterable {
    /// Open a folder of the host.
    case open
    /// Clone from GitHub.
    case clone
    /// A new project.
    case create

    /// "Open a folder", "Clone from GitHub", "New project".
    public var title: String {
        switch self {
        case .open: "Open a folder"
        case .clone: "Clone from GitHub"
        case .create: "New project"
        }
    }
}

/// One answer of `list_folder`, and what the owner picked in it.
public struct FolderPickerState: Equatable, Sendable {
    public var crumbs: [String] = []
    /// The folder that is listed. Empty before the first answer.
    public var folderToken = ""
    public var parentToken = ""
    public var entries: [PWFolderEntry] = []
    /// The entry that the owner clicked. `nil`: none.
    public var selectedToken: String?
    public var loading = false
    /// Why the last `list_folder` failed. `nil`: it worked.
    public var error: String?

    public init() {}

    /// Takes the answer of the host: the crumbs, the tokens and the entries
    /// of the list, no selection, not loading, no error.
    public mutating func show(_ list: PWFolderList) {
        crumbs = list.crumbs
        folderToken = list.folderToken
        parentToken = list.parentToken
        entries = list.entries
        selectedToken = nil
        loading = false
        error = nil
    }

    /// The path for people: "/" and the crumbs joined with "/". For the home
    /// folder of marc: "/Users/marc". Only shown, never sent.
    public var pathText: String {
        "/" + crumbs.joined(separator: "/")
    }
}

/// What the sheet asks the host to do when the owner confirms.
public enum AddProjectRequest: Equatable, Sendable {
    case open(folderToken: String, organizationID: String)
    case clone(gitLoginID: String, repo: String, organizationID: String)
    /// `gitLoginID` empty: no GitHub repository.
    case create(name: String, gitLoginID: String, isPrivate: Bool, organizationID: String)
}

/// Everything that the sheet shows.
public struct AddProjectModel: Equatable, Sendable {
    public var mode: AddProjectMode = .open
    public var organizations: [PWOrganization] = []
    public var organizationID = ""
    public var picker = FolderPickerState()
    public var logins: [PWGitLogin] = []
    /// The login for clone and create. Empty: none.
    public var loginID = ""
    /// Whose repositories are listed: empty for the user of the login, else
    /// a GitHub organization or user.
    public var repoOwner = ""
    public var repos: [PWRepo] = []
    public var repoFilter = ""
    /// "owner/name" of the repository that the owner clicked.
    public var selectedRepo: String?
    public var newName = ""
    public var isPrivate = true
    /// True while the host works on the request. The buttons are off.
    public var busy = false
    /// The error of the last request. `nil`: none.
    public var error: String?

    public init() {}

    /// The repositories whose "owner/name" holds the filter, without case.
    /// An empty filter: all of them.
    public var visibleRepos: [PWRepo] {
        guard !repoFilter.isEmpty else { return repos }
        return repos.filter { $0.nameWithOwner.range(of: repoFilter, options: .caseInsensitive) != nil }
    }

    /// True for a name that a new project folder may have (CONTRACTS-2.md 3.1).
    public static func isValidFolderName(_ name: String) -> Bool {
        guard (1...64).contains(name.count) else { return false }
        guard name != "." && name != ".." else { return false }
        guard let first = name.first, first != ".", first != "-" else { return false }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        return name.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// What a click on the confirm button sends, or `nil` when the button is
    /// off. Never while `busy`.
    /// - `open`: the selected entry, or the listed folder itself when no
    ///   entry is selected. `nil` when that folder is a project already, or
    ///   when nothing is listed yet.
    /// - `clone`: needs a login that is logged in and a selected repository
    ///   that is not a project already.
    /// - `create`: needs a valid name. With a login, the login must be logged in.
    public var request: AddProjectRequest? {
        guard !busy else { return nil }
        switch mode {
        case .open:
            guard !picker.folderToken.isEmpty else { return nil }
            if let selected = picker.selectedToken {
                guard let entry = picker.entries.first(where: { $0.folderToken == selected }), !entry.isProject else {
                    return nil
                }
                return .open(folderToken: selected, organizationID: organizationID)
            }
            return .open(folderToken: picker.folderToken, organizationID: organizationID)
        case .clone:
            guard let login = logins.first(where: { $0.gitLoginID == loginID }), login.state == .loggedIn else {
                return nil
            }
            guard let repo = selectedRepo,
                let known = repos.first(where: { $0.nameWithOwner == repo }), !known.isProject
            else {
                return nil
            }
            return .clone(gitLoginID: loginID, repo: repo, organizationID: organizationID)
        case .create:
            guard AddProjectModel.isValidFolderName(newName) else { return nil }
            if !loginID.isEmpty {
                guard let login = logins.first(where: { $0.gitLoginID == loginID }), login.state == .loggedIn else {
                    return nil
                }
            }
            return .create(name: newName, gitLoginID: loginID, isPrivate: isPrivate, organizationID: organizationID)
        }
    }

    /// "Open", "Clone" or "Create".
    public var confirmTitle: String {
        switch mode {
        case .open: "Open"
        case .clone: "Clone"
        case .create: "Create"
        }
    }
}

/// What a click in the sheet asks for. The sheet changes nothing itself.
public enum AddProjectAction: Equatable, Sendable {
    case setMode(AddProjectMode)
    case setOrganization(String)
    /// Open this folder in the picker (a double click on an entry, a click
    /// on "up" with the parent token).
    case listFolder(token: String)
    case selectFolder(token: String?)
    case setLogin(String)
    /// The owner field of the clone part, when the owner presses Return in it.
    case setRepoOwner(String)
    case setRepoFilter(String)
    case selectRepo(String?)
    case setNewName(String)
    case setPrivate(Bool)
    case confirm(AddProjectRequest)
    case cancel
}

/// The identifiers of the views of the sheet, for tests.
public enum AddProjectID {
    public static func mode(_ mode: AddProjectMode) -> String { "add.mode.\(mode.rawValue)" }
    public static let organization = "add.organization"
    public static let path = "add.path"
    public static let up = "add.up"
    public static func folder(_ token: String) -> String { "add.folder.\(token)" }
    public static let login = "add.login"
    public static let repoOwner = "add.repoOwner"
    public static let repoFilter = "add.repoFilter"
    public static func repo(_ nameWithOwner: String) -> String { "add.repo.\(nameWithOwner)" }
    public static let newName = "add.newName"
    public static let isPrivate = "add.private"
    public static let error = "add.error"
    public static let confirm = "add.confirm"
    public static let cancel = "add.cancel"
}

/// A button of the sheet: no border, a click reports itself, and a double
/// click reports itself as a second thing. It takes its colors and its fonts
/// from `Theme`.
@MainActor
private final class SheetButton: NSButton {
    var onClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
        wantsLayer = true
        focusRingType = .none
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SheetButton is made in code")
    }

    override var isFlipped: Bool { true }

    /// A subview never takes the click: the button does.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    func setLabel(_ text: String, font: NSFont, color: NSColor) {
        title = text
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byTruncatingTail
        attributedTitle = NSAttributedString(
            string: text,
            attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
        )
    }

    @objc private func fire() {
        onClick?()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        super.mouseDown(with: event)
    }
}

@MainActor
public final class AddProjectSheet: NSView {
    /// The size of the sheet.
    public static let size = NSSize(width: 640, height: 520)

    private let pad: CGFloat = 20
    private let gap: CGFloat = 8
    private let modeHeight: CGFloat = 28
    private let rowHeight: CGFloat = 28
    private let rowStride: CGFloat = 30
    private let fieldHeight: CGFloat = 22

    private struct FolderRow {
        let entry: PWFolderEntry
        let button: SheetButton
        let accent: NSTextField?
    }

    private var storedModel: AddProjectModel

    private var modeButtons: [(AddProjectMode, SheetButton)] = []
    private var organizationPopup: NSPopUpButton?
    private var loginPopup: NSPopUpButton?
    private var loginIDs: [String] = []
    private var pathLabel: NSTextField?
    private var upButton: SheetButton?
    private var scrollView: NSScrollView?
    private var documentView: NSView?
    private var folderRows: [FolderRow] = []
    private var repoRows: [(PWRepo, SheetButton)] = []
    private var repoOwnerField: NSTextField?
    private var repoFilterField: NSTextField?
    private var newNameField: NSTextField?
    private var privateCheckbox: NSButton?
    private var errorLabel: NSTextField?
    private var confirmButton: SheetButton?
    private var cancelButton: SheetButton?

    /// What the sheet shows. Setting it draws the sheet again.
    public var model: AddProjectModel {
        get { storedModel }
        set {
            storedModel = newValue
            rebuild()
            needsLayout = true
        }
    }

    public var onAction: ((AddProjectAction) -> Void)?

    public init(model: AddProjectModel) {
        storedModel = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.surface.cgColor
        appearance = NSAppearance(named: .darkAqua)
        rebuild()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("this view is made in code")
    }

    public override var isFlipped: Bool { true }

    // MARK: - Build

    private func send(_ action: AddProjectAction) {
        onAction?(action)
    }

    private func rebuild() {
        for child in subviews {
            child.removeFromSuperview()
        }
        modeButtons = []
        organizationPopup = nil
        loginPopup = nil
        loginIDs = []
        pathLabel = nil
        upButton = nil
        scrollView = nil
        documentView = nil
        folderRows = []
        repoRows = []
        repoOwnerField = nil
        repoFilterField = nil
        newNameField = nil
        privateCheckbox = nil
        errorLabel = nil
        confirmButton = nil
        cancelButton = nil

        buildModes()
        buildOrganization()
        switch storedModel.mode {
        case .open: buildOpen()
        case .clone: buildClone()
        case .create: buildCreate()
        }
        buildError()
        buildFooter()

        needsLayout = true
        needsDisplay = true
    }

    private func buildModes() {
        for mode in AddProjectMode.allCases {
            let button = SheetButton(frame: .zero)
            button.identifier = NSUserInterfaceItemIdentifier(AddProjectID.mode(mode))
            let selected = storedModel.mode == mode
            button.setLabel(mode.title, font: Theme.Font.ui(13, .medium), color: selected ? Theme.Color.text : Theme.Color.mute)
            button.layer?.cornerRadius = 6
            button.layer?.backgroundColor = selected ? Theme.Color.raised.cgColor : nil
            button.onClick = { [weak self] in self?.send(.setMode(mode)) }
            addSubview(button)
            modeButtons.append((mode, button))
        }
    }

    private func buildOrganization() {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.identifier = NSUserInterfaceItemIdentifier(AddProjectID.organization)
        popup.font = Theme.Font.ui(13)
        popup.removeAllItems()
        for organization in storedModel.organizations {
            popup.addItem(withTitle: organization.name)
        }
        if let index = storedModel.organizations.firstIndex(where: { $0.organizationID == storedModel.organizationID }) {
            popup.selectItem(at: index)
        } else if !storedModel.organizations.isEmpty {
            popup.selectItem(at: 0)
        }
        popup.target = self
        popup.action = #selector(organizationChanged(_:))
        addSubview(popup)
        organizationPopup = popup
    }

    private func buildLoginPopup() {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.identifier = NSUserInterfaceItemIdentifier(AddProjectID.login)
        popup.font = Theme.Font.ui(13)
        popup.removeAllItems()
        popup.addItem(withTitle: "No login")
        loginIDs = [""]
        for login in storedModel.logins {
            let line = login.account.isEmpty ? login.name : "\(login.name) (\(login.account))"
            popup.addItem(withTitle: line)
            loginIDs.append(login.gitLoginID)
        }
        if let index = loginIDs.firstIndex(of: storedModel.loginID) {
            popup.selectItem(at: index)
        } else {
            popup.selectItem(at: 0)
        }
        popup.target = self
        popup.action = #selector(loginChanged(_:))
        addSubview(popup)
        loginPopup = popup
    }

    private func buildOpen() {
        let path = shellLabel(storedModel.picker.pathText, font: Theme.Font.mono(13), color: Theme.Color.text)
        path.identifier = NSUserInterfaceItemIdentifier(AddProjectID.path)
        addSubview(path)
        pathLabel = path

        let up = SheetButton(frame: .zero)
        up.identifier = NSUserInterfaceItemIdentifier(AddProjectID.up)
        up.setLabel("Up", font: Theme.Font.ui(13), color: Theme.Color.text)
        up.isEnabled = !storedModel.picker.parentToken.isEmpty
        up.layer?.cornerRadius = 6
        up.layer?.backgroundColor = Theme.Color.raised.cgColor
        up.onClick = { [weak self] in
            guard let self else { return }
            self.send(.listFolder(token: self.storedModel.picker.parentToken))
        }
        addSubview(up)
        upButton = up

        let scroll = makeScroll()
        addSubview(scroll)
        scrollView = scroll
        guard let doc = scroll.documentView else { return }
        documentView = doc

        for entry in storedModel.picker.entries {
            let row = SheetButton(frame: .zero)
            row.identifier = NSUserInterfaceItemIdentifier(AddProjectID.folder(entry.folderToken))
            let selected = storedModel.picker.selectedToken == entry.folderToken
            row.alignment = .left
            row.setLabel(entry.name, font: Theme.Font.ui(13), color: entry.isProject ? Theme.Color.mute : Theme.Color.body)
            row.layer?.cornerRadius = 4
            row.layer?.backgroundColor = selected ? Theme.Color.hover.cgColor : nil
            row.onClick = { [weak self] in self?.send(.selectFolder(token: entry.folderToken)) }
            row.onDoubleClick = { [weak self] in self?.send(.listFolder(token: entry.folderToken)) }
            doc.addSubview(row)

            var accent: NSTextField?
            if entry.isProject {
                let added = shellLabel("added", font: Theme.Font.ui(12), color: Theme.Color.soft)
                doc.addSubview(added)
                accent = added
            }
            folderRows.append(FolderRow(entry: entry, button: row, accent: accent))
        }
    }

    private func caption(_ text: String, y: CGFloat) -> NSTextField {
        let label = shellLabel(text, font: Theme.Font.ui(12), color: Theme.Color.soft)
        label.frame = NSRect(x: pad, y: y, width: 170, height: 18)
        addSubview(label)
        return label
    }

    private func buildClone() {
        buildLoginPopup()
        _ = caption("Login", y: contentTop + 3)

        let ownerField = inputField(AddProjectID.repoOwner, placeholder: "Owner (empty: your own)")
        ownerField.stringValue = storedModel.repoOwner
        ownerField.target = self
        ownerField.action = #selector(repoOwnerChanged(_:))
        addSubview(ownerField)
        repoOwnerField = ownerField
        _ = caption("Owner (empty: your own)", y: contentTop + 37)

        let filterField = inputField(AddProjectID.repoFilter, placeholder: "Filter")
        filterField.stringValue = storedModel.repoFilter
        filterField.target = self
        filterField.action = #selector(repoFilterChanged(_:))
        addSubview(filterField)
        repoFilterField = filterField
        _ = caption("Filter", y: contentTop + 73)

        let scroll = makeScroll()
        addSubview(scroll)
        scrollView = scroll
        guard let doc = scroll.documentView else { return }
        documentView = doc

        for repo in storedModel.visibleRepos {
            let row = SheetButton(frame: .zero)
            row.identifier = NSUserInterfaceItemIdentifier(AddProjectID.repo(repo.nameWithOwner))
            let selected = storedModel.selectedRepo == repo.nameWithOwner
            row.alignment = .left
            row.setLabel(repo.nameWithOwner, font: Theme.Font.ui(13), color: repo.isProject ? Theme.Color.mute : Theme.Color.body)
            row.layer?.cornerRadius = 4
            row.layer?.backgroundColor = selected ? Theme.Color.hover.cgColor : nil
            row.onClick = { [weak self] in self?.send(.selectRepo(repo.nameWithOwner)) }
            doc.addSubview(row)
            repoRows.append((repo, row))
        }
    }

    private func buildCreate() {
        let name = inputField(AddProjectID.newName, placeholder: "my-app")
        name.stringValue = storedModel.newName
        name.target = self
        name.action = #selector(newNameChanged(_:))
        addSubview(name)
        newNameField = name
        _ = caption("Name", y: contentTop + 3)

        buildLoginPopup()
        _ = caption("GitHub login", y: contentTop + 41)

        let checkbox = NSButton(checkboxWithTitle: "Private repository", target: self, action: #selector(privateChanged(_:)))
        checkbox.identifier = NSUserInterfaceItemIdentifier(AddProjectID.isPrivate)
        checkbox.font = Theme.Font.ui(13)
        checkbox.state = storedModel.isPrivate ? .on : .off
        addSubview(checkbox)
        privateCheckbox = checkbox
    }

    private func buildError() {
        let text = storedModel.error ?? storedModel.picker.error
        let label = shellLabel(text ?? "", font: Theme.Font.ui(12), color: Theme.Color.del)
        label.identifier = NSUserInterfaceItemIdentifier(AddProjectID.error)
        label.isHidden = text == nil
        addSubview(label)
        errorLabel = label
    }

    private func buildFooter() {
        let cancel = SheetButton(frame: .zero)
        cancel.identifier = NSUserInterfaceItemIdentifier(AddProjectID.cancel)
        cancel.setLabel("Cancel", font: Theme.Font.ui(13), color: Theme.Color.body)
        cancel.layer?.cornerRadius = 6
        cancel.layer?.backgroundColor = Theme.Color.raised.cgColor
        cancel.onClick = { [weak self] in self?.send(.cancel) }
        addSubview(cancel)
        cancelButton = cancel

        let confirm = SheetButton(frame: .zero)
        confirm.identifier = NSUserInterfaceItemIdentifier(AddProjectID.confirm)
        let enabled = storedModel.request != nil
        confirm.isEnabled = enabled
        confirm.setLabel(
            storedModel.confirmTitle,
            font: Theme.Font.ui(13, .semibold),
            color: enabled ? Theme.Color.text : Theme.Color.mute
        )
        confirm.layer?.cornerRadius = 6
        confirm.layer?.backgroundColor = Theme.Color.raised.cgColor
        confirm.onClick = { [weak self] in
            guard let self, let request = self.storedModel.request else { return }
            self.send(.confirm(request))
        }
        addSubview(confirm)
        confirmButton = confirm
    }

    private func makeScroll() -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = Theme.Color.surface
        scroll.borderType = .noBorder
        let doc = FlippedView()
        doc.wantsLayer = true
        doc.layer?.backgroundColor = Theme.Color.surface.cgColor
        scroll.documentView = doc
        return scroll
    }

    private func inputField(_ id: String, placeholder: String) -> NSTextField {
        let field = NSTextField(string: "")
        field.identifier = NSUserInterfaceItemIdentifier(id)
        field.font = Theme.Font.ui(13)
        field.textColor = Theme.Color.text
        field.backgroundColor = Theme.Color.raised
        field.drawsBackground = true
        field.isBordered = false
        field.focusRingType = .none
        field.placeholderString = placeholder
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        return field
    }

    // MARK: - Actions

    @objc private func organizationChanged(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem
        guard storedModel.organizations.indices.contains(index) else { return }
        send(.setOrganization(storedModel.organizations[index].organizationID))
    }

    @objc private func loginChanged(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem
        guard loginIDs.indices.contains(index) else { return }
        send(.setLogin(loginIDs[index]))
    }

    @objc private func repoOwnerChanged(_ sender: NSTextField) {
        send(.setRepoOwner(sender.stringValue))
    }

    @objc private func repoFilterChanged(_ sender: NSTextField) {
        send(.setRepoFilter(sender.stringValue))
    }

    @objc private func newNameChanged(_ sender: NSTextField) {
        send(.setNewName(sender.stringValue))
    }

    @objc private func privateChanged(_ sender: NSButton) {
        send(.setPrivate(!storedModel.isPrivate))
    }

    // MARK: - Layout

    private var contentTop: CGFloat { pad + modeHeight + 12 + 26 + 16 }

    public override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height

        var x = pad
        for (_, button) in modeButtons {
            let buttonWidth = shellTextSize(button.title, font: Theme.Font.ui(13, .medium)).width + 24
            button.frame = NSRect(x: x, y: pad, width: buttonWidth, height: modeHeight)
            x += buttonWidth + gap
        }
        organizationPopup?.frame = NSRect(x: pad, y: pad + modeHeight + 12, width: 240, height: 26)

        let confirmWidth = max(72, shellTextSize(storedModel.confirmTitle, font: Theme.Font.ui(13, .semibold)).width + 28)
        let cancelWidth = max(72, shellTextSize("Cancel", font: Theme.Font.ui(13)).width + 28)
        let buttonsY = height - pad - modeHeight
        confirmButton?.frame = NSRect(x: width - pad - confirmWidth, y: buttonsY, width: confirmWidth, height: modeHeight)
        cancelButton?.frame = NSRect(
            x: width - pad - confirmWidth - gap - cancelWidth, y: buttonsY, width: cancelWidth, height: modeHeight)

        let errorY = buttonsY - 8 - 16
        errorLabel?.frame = NSRect(x: pad, y: errorY, width: width - 2 * pad, height: 16)

        let contentBottom = errorY - 10
        switch storedModel.mode {
        case .open: layOutOpen(width: width, contentBottom: contentBottom)
        case .clone: layOutClone(width: width, contentBottom: contentBottom)
        case .create: layOutCreate(width: width)
        }
    }

    private func layOutOpen(width: CGFloat, contentBottom: CGFloat) {
        let upWidth = shellTextSize("Up", font: Theme.Font.ui(13)).width + 24
        pathLabel?.frame = NSRect(x: pad, y: contentTop, width: width - pad - upWidth - gap - pad, height: 18)
        upButton?.frame = NSRect(x: width - pad - upWidth, y: contentTop - 2, width: upWidth, height: 24)

        let listTop = contentTop + 26
        scrollView?.frame = NSRect(x: pad, y: listTop, width: width - 2 * pad, height: max(0, contentBottom - listTop))
        guard let scroll = scrollView, let doc = documentView else { return }
        let docWidth = scroll.contentSize.width > 0 ? scroll.contentSize.width : scroll.bounds.width
        let docHeight = max(scroll.contentSize.height, CGFloat(folderRows.count) * rowStride + 4)
        doc.frame = NSRect(x: 0, y: 0, width: docWidth, height: docHeight)
        var y: CGFloat = 0
        for row in folderRows {
            let accentWidth = row.accent == nil ? 0 : shellTextSize("added", font: Theme.Font.ui(12)).width + 12
            row.button.frame = NSRect(x: 0, y: y, width: max(0, docWidth - accentWidth), height: rowHeight)
            row.accent?.frame = NSRect(x: docWidth - accentWidth + 4, y: y + 6, width: accentWidth, height: 16)
            y += rowStride
        }
    }

    private func layOutClone(width: CGFloat, contentBottom: CGFloat) {
        let labelWidth: CGFloat = 170
        loginPopup?.frame = NSRect(x: pad + labelWidth + gap, y: contentTop - 1, width: 240, height: 24)

        let ownerLeft = pad + labelWidth + gap
        repoOwnerField?.frame = NSRect(x: ownerLeft, y: contentTop + 35, width: max(0, width - ownerLeft - pad), height: fieldHeight)
        repoFilterField?.frame = NSRect(x: ownerLeft, y: contentTop + 71, width: max(0, width - ownerLeft - pad), height: fieldHeight)

        let listTop = contentTop + 104
        scrollView?.frame = NSRect(x: pad, y: listTop, width: width - 2 * pad, height: max(0, contentBottom - listTop))
        guard let scroll = scrollView, let doc = documentView else { return }
        let docWidth = scroll.contentSize.width > 0 ? scroll.contentSize.width : scroll.bounds.width
        let docHeight = max(scroll.contentSize.height, CGFloat(repoRows.count) * rowStride + 4)
        doc.frame = NSRect(x: 0, y: 0, width: docWidth, height: docHeight)
        var y: CGFloat = 0
        for (_, row) in repoRows {
            row.frame = NSRect(x: 0, y: y, width: docWidth, height: rowHeight)
            y += rowStride
        }
    }

    private func layOutCreate(width: CGFloat) {
        let labelWidth: CGFloat = 170
        let fieldLeft = pad + labelWidth + gap
        newNameField?.frame = NSRect(x: fieldLeft, y: contentTop - 1, width: max(0, width - fieldLeft - pad), height: fieldHeight)
        loginPopup?.frame = NSRect(x: fieldLeft, y: contentTop + 39, width: 240, height: 24)
        privateCheckbox?.frame = NSRect(x: fieldLeft, y: contentTop + 75, width: 200, height: 20)
    }
}
