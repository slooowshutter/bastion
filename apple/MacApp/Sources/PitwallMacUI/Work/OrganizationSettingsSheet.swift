import AppKit
import PitwallKit

// Card A15. The settings of an organization: its name, its GitHub login,
// its git identity, and the accounts of each agent in their order.
// CONTRACTS-2.md sections 3.1, 5.1 and 7, ARCHITECTURE.md section 19.

/// The organization as the owner edits it.
public struct OrganizationForm: Equatable, Sendable {
    public var organization: PWOrganization

    public init(organization: PWOrganization) {
        self.organization = organization
    }

    public enum Problem: Error, Equatable, Sendable {
        /// Empty after trimming, over 64 characters, a "/" or a control character.
        case name
        /// A control character in the git name or the git email.
        case gitIdentity
        /// An account with an empty name, or an agent that is not "claude",
        /// "codex" or "acp". `index` is its place in the list.
        case account(index: Int)
    }

    /// Moves the account at `from` to the place `to`. Places outside the
    /// list change nothing.
    public mutating func moveAccount(from: Int, to: Int) {
        let count = organization.accounts.count
        guard from >= 0, from < count, to >= 0, to < count, from != to else { return }
        let account = organization.accounts.remove(at: from)
        organization.accounts.insert(account, at: to)
    }

    /// Adds an account at the end, with a new ID (`PitwallID.make()`).
    public mutating func addAccount(agent: String, name: String) {
        var account = PWAgentAccount()
        account.accountID = PitwallID.make()
        account.agent = agent
        account.name = name
        organization.accounts.append(account)
    }

    public mutating func removeAccount(id: String) {
        organization.accounts.removeAll { $0.accountID == id }
    }

    /// The command for the host, with the name, the git name and the git
    /// email trimmed, or the first problem, in the order: name, git
    /// identity, accounts.
    public func update() -> Result<PWUpdateOrganization, Problem> {
        let name = organization.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name.count > 64 || name.contains("/") || OrganizationForm.hasControlCharacter(name) {
            return .failure(.name)
        }
        let gitName = organization.gitName.trimmingCharacters(in: .whitespacesAndNewlines)
        let gitEmail = organization.gitEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        if OrganizationForm.hasControlCharacter(gitName) || OrganizationForm.hasControlCharacter(gitEmail) {
            return .failure(.gitIdentity)
        }
        let agents = ["claude", "codex", "acp"]
        for (index, account) in organization.accounts.enumerated() {
            let accountName = account.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if accountName.isEmpty || !agents.contains(account.agent) {
                return .failure(.account(index: index))
            }
        }

        var clean = organization
        clean.name = name
        clean.gitName = gitName
        clean.gitEmail = gitEmail
        var command = PWUpdateOrganization()
        command.organization = clean
        return .success(command)
    }

    /// The line of a login in the menu: "<name> (<account>)" when it is
    /// logged in, "<name> (not logged in)" when it is not.
    public static func loginText(_ login: PWGitLogin) -> String {
        login.state == .loggedIn ? "\(login.name) (\(login.account))" : "\(login.name) (not logged in)"
    }

    /// True for a control character, which a name and a git identity refuse.
    static func hasControlCharacter(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f }
    }
}

public enum OrganizationSettingsAction: Equatable, Sendable {
    case change(OrganizationForm)
    case save(PWUpdateOrganization)
    /// "New login": the host makes one with this name and opens its terminal.
    case newLogin(name: String)
    /// "Check": ask the host again if the login works.
    case checkLogin(gitLoginID: String)
    case cancel
}

public enum OrganizationSettingsID {
    public static let name = "organization.name"
    public static let login = "organization.login"
    public static let newLoginName = "organization.newLoginName"
    public static let newLogin = "organization.newLogin"
    public static let checkLogin = "organization.checkLogin"
    public static let gitName = "organization.gitName"
    public static let gitEmail = "organization.gitEmail"
    public static func account(_ id: String) -> String { "organization.account.\(id)" }
    public static func accountUp(_ id: String) -> String { "organization.accountUp.\(id)" }
    public static func accountDown(_ id: String) -> String { "organization.accountDown.\(id)" }
    public static func accountRemove(_ id: String) -> String { "organization.accountRemove.\(id)" }
    public static let newAccountAgent = "organization.newAccountAgent"
    public static let newAccountName = "organization.newAccountName"
    public static let addAccount = "organization.addAccount"
    public static let problem = "organization.problem"
    public static let save = "organization.save"
    public static let cancel = "organization.cancel"
    /// Card A408: the tabs "General", "Tools" and "Sub-agents", and the
    /// body of the last two.
    public static let tabs = "organization.tabs"
    public static let toolsTab = "organization.toolsTab"
    public static let subAgentsTab = "organization.subAgentsTab"
}

/// The numbers of the sheet, and its only font and color choices.
@MainActor
private enum SheetMetric {
    static let pad: CGFloat = 24
    static let fieldHeight: CGFloat = 28
    static let labelHeight: CGFloat = 16
    static let labelGap: CGFloat = 4
    static let headingGap: CGFloat = 6
    static let headingAbove: CGFloat = 16
    static let headingHeight: CGFloat = 16
    static let rowHeight: CGFloat = 32
    static let radius: CGFloat = 8
    static let buttonHeight: CGFloat = 28
    static let buttonPad: CGFloat = 14
    static let sideButton: CGFloat = 24
    static let sideButtonGap: CGFloat = 4
    static let agentColumn: CGFloat = 64
    static let fieldPadX: CGFloat = 10
}

/// A label above a value.
@MainActor
private func sheetLabel(_ text: String, color: NSColor = Theme.Color.soft) -> NSTextField {
    shellLabel(text, font: Theme.Font.ui(13), color: color)
}

/// A section heading.
@MainActor
private func sheetHeading(_ text: String) -> NSTextField {
    shellLabel(text, font: Theme.Font.ui(13, .semibold), color: Theme.Color.text)
}

/// A button of the sheet: a dark pill, a 13 point medium title, and a padding
/// of `SheetMetric.buttonPad` left and right of it. It reports a press through
/// `onPress` and never changes `isEnabled` itself: the owner sets it.
@MainActor
private final class SheetButton: NSButton {
    var onPress: (@MainActor () -> Void)?

    private let glyph: Bool

    init(title: String = "", symbol: String? = nil) {
        glyph = symbol != nil
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        target = self
        action = #selector(fire)
        wantsLayer = true
        layer?.cornerRadius = glyph ? 4 : SheetMetric.radius
        if let symbol {
            let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
            image?.isTemplate = true
            imagePosition = .imageOnly
            imageScaling = .scaleProportionallyDown
            contentTintColor = Theme.Color.soft
        } else {
            self.title = title
            layer?.backgroundColor = Theme.Color.raised.cgColor
            applyTitle()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("this button is made in code")
    }

    override var isEnabled: Bool {
        didSet { applyTitle() }
    }

    private func applyTitle() {
        guard !glyph else { return }
        let color = isEnabled ? Theme.Color.text : Theme.Color.mute
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: Theme.Font.ui(13, .medium), .foregroundColor: color]
        )
    }

    @objc private func fire() {
        onPress?()
    }
}

/// The width that a button of `title` needs: the title plus its padding.
@MainActor
private func sheetButtonWidth(_ title: String) -> CGFloat {
    shellTextSize(title, font: Theme.Font.ui(13, .medium)).width + SheetMetric.buttonPad * 2
}

/// Single-line text, centered in the height of a dark rounded box. The
/// identifier stays on the field, and the box is what draws the background.
@MainActor
private final class FieldBox: NSView {
    let field: NSTextField

    init(field: NSTextField) {
        self.field = field
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.raised.cgColor
        layer?.cornerRadius = SheetMetric.radius
        addSubview(field)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("this box is made in code")
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let natural = field.intrinsicContentSize.height
        let height = natural > 0 ? natural : SheetMetric.labelHeight
        let width = max(0, bounds.width - SheetMetric.fieldPadX * 2)
        field.frame = NSRect(x: SheetMetric.fieldPadX, y: (bounds.height - height) / 2, width: width, height: height)
    }
}

/// A field of the form: dark, with the text of `Theme`.
@MainActor
private func sheetField() -> NSTextField {
    let field = NSTextField(string: "")
    field.isBordered = false
    field.isBezeled = false
    field.drawsBackground = false
    field.textColor = Theme.Color.text
    field.font = Theme.Font.ui(13)
    field.focusRingType = .none
    field.lineBreakMode = .byTruncatingTail
    return field
}

/// A menu of the form, dark text.
@MainActor
private func sheetMenu() -> NSPopUpButton {
    let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    popup.isBordered = true
    popup.font = Theme.Font.ui(13)
    popup.appearance = NSAppearance(named: .darkAqua)
    return popup
}

@MainActor
public final class OrganizationSettingsSheet: NSView {
    public static let size = NSSize(width: 560, height: 620)

    public var form: OrganizationForm {
        didSet { refresh() }
    }

    /// The logins of the host, for the menu.
    public var logins: [PWGitLogin] {
        didSet { refresh() }
    }

    public var onAction: ((OrganizationSettingsAction) -> Void)?

    // Card A408. The tabs "Tools" (CONTRACTS-4.md 11.2: the rows for the
    // organization scope) and "Sub-agents" (11.7). They show once their
    // owner gives a model; the views give actions, the owner sends them.

    /// The rows of the "Tools" tab. `nil`: no such tab.
    public var toolsModel: ToolsDrawerModel? {
        didSet { refreshTabs() }
    }

    /// The "Sub-agents" tab. `nil`: no such tab.
    public var subAgentsModel: SubAgentsModel? {
        didSet { refreshTabs() }
    }

    public var onToolsAction: (@MainActor (ToolsDrawerAction) -> Void)?
    public var onSubAgentsAction: (@MainActor (SubAgentsAction) -> Void)?

    private let tabControl = NSSegmentedControl(labels: ["General", "Tools", "Sub-agents"], trackingMode: .selectOne, target: nil, action: nil)
    private var toolsView: ToolsDrawerView?
    private var subAgentsView: SubAgentsEditor?
    /// The views of the "General" tab, hidden while another tab shows.
    private var generalViews: [NSView] = []

    private let titleLabel = shellLabel("Organization settings", font: Theme.Font.ui(13, .semibold), color: Theme.Color.text)
    private let nameLabel = sheetLabel("Name")
    private let nameField = sheetField()
    private lazy var nameBox = FieldBox(field: nameField)

    private let githubHeading = sheetHeading("GitHub")
    private let loginPopup = sheetMenu()
    private let checkButton = SheetButton(title: "Check")
    private let newLoginNameField = sheetField()
    private lazy var newLoginBox = FieldBox(field: newLoginNameField)
    private let newLoginButton = SheetButton(title: "New login")

    private let commitsHeading = sheetHeading("Commits")
    private let gitNameLabel = sheetLabel("Git name")
    private let gitNameField = sheetField()
    private lazy var gitNameBox = FieldBox(field: gitNameField)
    private let gitEmailLabel = sheetLabel("Git email")
    private let gitEmailField = sheetField()
    private lazy var gitEmailBox = FieldBox(field: gitEmailField)

    private let accountsHeading = sheetHeading("Accounts, in the order of their use")
    /// Card A35: what a chat does at a limit of its account (card A36b).
    private let accountChangeView = AccountChangeSettingView(value: .automatic)
    private let accountsClip = FlippedView()
    private let accountsScroll = NSScrollView()
    private let agentPopup = sheetMenu()
    private let newAccountNameField = sheetField()
    private lazy var newAccountBox = FieldBox(field: newAccountNameField)
    private let addButton = SheetButton(title: "Add")
    private var accountRows: [AccountRowView] = []

    private let problemLabel = shellLabel("", font: Theme.Font.ui(13), color: Theme.Color.del)
    private let cancelButton = SheetButton(title: "Cancel")
    private let saveButton = SheetButton(title: "Save")

    public init(form: OrganizationForm, logins: [PWGitLogin]) {
        self.form = form
        self.logins = logins
        super.init(frame: NSRect(origin: .zero, size: OrganizationSettingsSheet.size))
        build()
        wire()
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

    // MARK: building

    private func build() {
        titleLabel.identifier = NSUserInterfaceItemIdentifier("organization.title")
        nameField.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.name)
        loginPopup.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.login)
        newLoginNameField.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.newLoginName)
        checkButton.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.checkLogin)
        newLoginButton.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.newLogin)
        gitNameField.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.gitName)
        gitEmailField.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.gitEmail)
        agentPopup.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.newAccountAgent)
        newAccountNameField.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.newAccountName)
        addButton.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.addAccount)
        problemLabel.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.problem)
        saveButton.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.save)
        cancelButton.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.cancel)

        agentPopup.addItem(withTitle: "claude")
        agentPopup.addItem(withTitle: "codex")
        agentPopup.addItem(withTitle: "acp")

        accountsScroll.drawsBackground = false
        accountsScroll.borderType = .noBorder
        accountsScroll.hasVerticalScroller = true
        accountsScroll.hasHorizontalScroller = false
        accountsScroll.autohidesScrollers = true
        accountsScroll.documentView = accountsClip

        for view in [titleLabel, nameLabel, nameBox, githubHeading, loginPopup, checkButton,
                     newLoginBox, newLoginButton, commitsHeading, gitNameLabel, gitNameBox,
                     gitEmailLabel, gitEmailBox, accountsHeading, accountsScroll, agentPopup,
                     newAccountBox, addButton, problemLabel, cancelButton, saveButton] {
            addSubview(view)
        }
    }

    private func wire() {
        nameField.target = self
        nameField.action = #selector(nameChanged)
        gitNameField.target = self
        gitNameField.action = #selector(gitNameChanged)
        gitEmailField.target = self
        gitEmailField.action = #selector(gitEmailChanged)
        newLoginNameField.target = self
        newLoginNameField.action = #selector(newLoginNameChanged)
        newAccountNameField.target = self
        newAccountNameField.action = #selector(newAccountNameChanged)

        loginPopup.target = self
        loginPopup.action = #selector(loginChanged)
        agentPopup.target = self
        agentPopup.action = #selector(newAccountNameChanged)

        addSubview(accountChangeView)
        accountChangeView.onAction = { [weak self] action in
            guard let self, case .choose(let value) = action else { return }
            var changed = self.form
            changed.organization.accountChange = value.rawValue
            self.onAction?(.change(changed))
        }

        checkButton.onPress = { [weak self] in self?.checkPressed() }
        newLoginButton.onPress = { [weak self] in self?.newLoginPressed() }
        addButton.onPress = { [weak self] in self?.addPressed() }
        cancelButton.onPress = { [weak self] in self?.onAction?(.cancel) }
        saveButton.onPress = { [weak self] in self?.savePressed() }

        generalViews = subviews.filter { $0 !== titleLabel && $0 !== cancelButton && $0 !== saveButton }
        tabControl.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.tabs)
        tabControl.selectedSegment = 0
        tabControl.target = self
        tabControl.action = #selector(tabChanged)
        tabControl.isHidden = true
        addSubview(tabControl)
    }

    // MARK: the tabs (card A408)

    @objc private func tabChanged() {
        refreshTabs()
    }

    private func refreshTabs() {
        tabControl.isHidden = toolsModel == nil && subAgentsModel == nil
        tabControl.setEnabled(toolsModel != nil, forSegment: 1)
        tabControl.setEnabled(subAgentsModel != nil, forSegment: 2)
        var tab = tabControl.selectedSegment
        if (tab == 1 && toolsModel == nil) || (tab == 2 && subAgentsModel == nil) {
            tab = 0
            tabControl.selectedSegment = 0
        }
        if let model = toolsModel {
            if let toolsView {
                if toolsView.model != model { toolsView.model = model }
            } else {
                let view = ToolsDrawerView(model: model)
                view.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.toolsTab)
                view.onAction = { [weak self] action in self?.onToolsAction?(action) }
                addSubview(view)
                toolsView = view
            }
        }
        if let model = subAgentsModel {
            if let subAgentsView {
                if subAgentsView.model != model { subAgentsView.model = model }
            } else {
                let view = SubAgentsEditor(model: model)
                view.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.subAgentsTab)
                view.onAction = { [weak self] action in self?.onSubAgentsAction?(action) }
                addSubview(view)
                subAgentsView = view
            }
        }
        for view in generalViews { view.isHidden = tab != 0 }
        // The problem line hides itself when the form has none.
        if tab == 0 { problemLabel.isHidden = problemLabel.stringValue.isEmpty }
        toolsView?.isHidden = tab != 1
        subAgentsView?.isHidden = tab != 2
        needsLayout = true
    }

    // MARK: drawing from the model

    private func refresh() {
        let organization = form.organization
        nameField.stringValue = organization.name
        gitNameField.stringValue = organization.gitName
        gitEmailField.stringValue = organization.gitEmail

        loginPopup.removeAllItems()
        loginPopup.addItem(withTitle: "No login")
        for login in logins {
            loginPopup.addItem(withTitle: OrganizationForm.loginText(login))
        }
        if organization.gitLoginID.isEmpty {
            loginPopup.selectItem(at: 0)
        } else if let index = logins.firstIndex(where: { $0.gitLoginID == organization.gitLoginID }) {
            loginPopup.selectItem(at: index + 1)
        } else {
            loginPopup.selectItem(at: 0)
        }
        checkButton.isEnabled = !organization.gitLoginID.isEmpty
        let change = ChatAccounts.Change(field: organization.accountChange)
        if accountChangeView.value != change { accountChangeView.value = change }

        newLoginButton.isEnabled = !newLoginNameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        addButton.isEnabled = !newAccountNameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        for row in accountRows { row.removeFromSuperview() }
        accountRows = organization.accounts.enumerated().map { index, account in
            let row = AccountRowView(account: account)
            row.upButton.isEnabled = index > 0
            row.downButton.isEnabled = index < organization.accounts.count - 1
            row.upButton.onPress = { [weak self] in self?.moveAccount(id: account.accountID, by: -1) }
            row.downButton.onPress = { [weak self] in self?.moveAccount(id: account.accountID, by: 1) }
            row.removeButton.onPress = { [weak self] in self?.removeAccount(id: account.accountID) }
            accountsClip.addSubview(row)
            return row
        }

        switch form.update() {
        case .success:
            problemLabel.stringValue = ""
            problemLabel.isHidden = true
            saveButton.isEnabled = true
        case .failure(let problem):
            problemLabel.stringValue = OrganizationSettingsSheet.problemText(problem)
            problemLabel.isHidden = false
            saveButton.isEnabled = false
        }
        // Card A408: the problem of the form shows only on its own tab.
        if tabControl.selectedSegment > 0 { problemLabel.isHidden = true }

        needsLayout = true
    }

    // MARK: actions

    @objc private func nameChanged() {
        var changed = form
        changed.organization.name = nameField.stringValue
        onAction?(.change(changed))
    }

    @objc private func gitNameChanged() {
        var changed = form
        changed.organization.gitName = gitNameField.stringValue
        onAction?(.change(changed))
    }

    @objc private func gitEmailChanged() {
        var changed = form
        changed.organization.gitEmail = gitEmailField.stringValue
        onAction?(.change(changed))
    }

    @objc private func newLoginNameChanged() {
        newLoginButton.isEnabled = !newLoginNameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @objc private func newAccountNameChanged() {
        addButton.isEnabled = !newAccountNameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @objc private func loginChanged() {
        let index = loginPopup.indexOfSelectedItem
        var changed = form
        if index <= 0 {
            changed.organization.gitLoginID = ""
        } else if index - 1 < logins.count {
            changed.organization.gitLoginID = logins[index - 1].gitLoginID
        } else {
            return
        }
        onAction?(.change(changed))
    }

    private func checkPressed() {
        onAction?(.checkLogin(gitLoginID: form.organization.gitLoginID))
    }

    private func newLoginPressed() {
        let name = newLoginNameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        onAction?(.newLogin(name: name))
    }

    private func addPressed() {
        let name = newAccountNameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var changed = form
        changed.addAccount(agent: agentPopup.titleOfSelectedItem ?? "claude", name: name)
        onAction?(.change(changed))
    }

    private func moveAccount(id: String, by delta: Int) {
        guard let index = form.organization.accounts.firstIndex(where: { $0.accountID == id }) else { return }
        var changed = form
        changed.moveAccount(from: index, to: index + delta)
        onAction?(.change(changed))
    }

    private func removeAccount(id: String) {
        var changed = form
        changed.removeAccount(id: id)
        onAction?(.change(changed))
    }

    private func savePressed() {
        if case .success(let command) = form.update() {
            onAction?(.save(command))
        }
    }

    private static func problemText(_ problem: OrganizationForm.Problem) -> String {
        switch problem {
        case .name:
            return "The name must be 1 to 64 characters, with no \"/\"."
        case .gitIdentity:
            return "The git name or email holds a control character."
        case .account(let index):
            return "Account \(index + 1) needs a name and an agent of claude, codex or acp."
        }
    }

    // MARK: layout

    public override func layout() {
        super.layout()
        let pad = SheetMetric.pad
        let contentWidth = bounds.width - pad * 2
        var y: CGFloat = 16

        titleLabel.frame = NSRect(x: pad, y: y, width: contentWidth, height: SheetMetric.labelHeight)
        if !tabControl.isHidden {
            let size = tabControl.fittingSize
            tabControl.frame = NSRect(x: bounds.width - pad - size.width, y: y + (SheetMetric.labelHeight - size.height) / 2, width: size.width, height: size.height)
            titleLabel.frame.size.width = max(0, tabControl.frame.minX - pad - 8)
        }
        y += SheetMetric.labelHeight + 12
        // The body of the "Tools" and "Sub-agents" tabs: under the title, down
        // to the row of the buttons.
        let tabBody = NSRect(x: 0, y: y, width: bounds.width, height: max(0, bounds.height - 16 - SheetMetric.buttonHeight - 8 - y))
        toolsView?.frame = tabBody
        subAgentsView?.frame = tabBody

        nameLabel.frame = NSRect(x: pad, y: y, width: contentWidth, height: SheetMetric.labelHeight)
        y += SheetMetric.labelHeight + SheetMetric.labelGap
        nameBox.frame = NSRect(x: pad, y: y, width: contentWidth, height: SheetMetric.fieldHeight)
        y += SheetMetric.fieldHeight + SheetMetric.headingAbove

        githubHeading.frame = NSRect(x: pad, y: y, width: contentWidth, height: SheetMetric.headingHeight)
        y += SheetMetric.headingHeight + SheetMetric.headingGap

        let checkWidth = sheetButtonWidth("Check")
        let loginRowHeight = max(SheetMetric.fieldHeight, SheetMetric.buttonHeight)
        let loginGap: CGFloat = 8
        loginPopup.frame = NSRect(x: pad, y: y, width: contentWidth - checkWidth - loginGap, height: loginRowHeight)
        checkButton.frame = NSRect(x: bounds.width - pad - checkWidth, y: y, width: checkWidth, height: loginRowHeight)
        y += loginRowHeight + 8

        let newLoginWidth = sheetButtonWidth("New login")
        newLoginBox.frame = NSRect(x: pad, y: y, width: contentWidth - newLoginWidth - loginGap, height: SheetMetric.fieldHeight)
        newLoginButton.frame = NSRect(x: bounds.width - pad - newLoginWidth, y: y, width: newLoginWidth, height: SheetMetric.fieldHeight)
        y += SheetMetric.fieldHeight + SheetMetric.headingAbove

        commitsHeading.frame = NSRect(x: pad, y: y, width: contentWidth, height: SheetMetric.headingHeight)
        y += SheetMetric.headingHeight + SheetMetric.headingGap

        gitNameLabel.frame = NSRect(x: pad, y: y, width: contentWidth, height: SheetMetric.labelHeight)
        y += SheetMetric.labelHeight + SheetMetric.labelGap
        gitNameBox.frame = NSRect(x: pad, y: y, width: contentWidth, height: SheetMetric.fieldHeight)
        y += SheetMetric.fieldHeight + 12

        gitEmailLabel.frame = NSRect(x: pad, y: y, width: contentWidth, height: SheetMetric.labelHeight)
        y += SheetMetric.labelHeight + SheetMetric.labelGap
        gitEmailBox.frame = NSRect(x: pad, y: y, width: contentWidth, height: SheetMetric.fieldHeight)
        y += SheetMetric.fieldHeight + SheetMetric.headingAbove

        accountsHeading.frame = NSRect(x: pad, y: y, width: contentWidth, height: SheetMetric.headingHeight)
        y += SheetMetric.headingHeight + SheetMetric.headingGap

        accountChangeView.frame = NSRect(x: pad, y: y, width: contentWidth, height: AccountChangeSettingView.height)
        y += AccountChangeSettingView.height + 8

        let bottomInset: CGFloat = 16
        let buttonsY = bounds.height - bottomInset - SheetMetric.buttonHeight
        let problemY = buttonsY - 8 - SheetMetric.labelHeight
        let addRowY = problemY - 8 - SheetMetric.fieldHeight
        let listTop = y
        let listHeight = max(0, addRowY - 8 - listTop)

        accountsScroll.frame = NSRect(x: pad, y: listTop, width: contentWidth, height: listHeight)
        let listDocWidth = accountsScroll.contentSize.width
        let rowHeight = SheetMetric.rowHeight
        accountsClip.frame = NSRect(x: 0, y: 0, width: listDocWidth, height: CGFloat(accountRows.count) * rowHeight)
        for (index, row) in accountRows.enumerated() {
            row.frame = NSRect(x: 0, y: CGFloat(index) * rowHeight, width: listDocWidth, height: rowHeight)
        }

        let agentWidth: CGFloat = 96
        let addWidth = sheetButtonWidth("Add")
        let addGap: CGFloat = 8
        agentPopup.frame = NSRect(x: pad, y: addRowY, width: agentWidth, height: SheetMetric.fieldHeight)
        newAccountBox.frame = NSRect(
            x: pad + agentWidth + addGap,
            y: addRowY,
            width: contentWidth - agentWidth - addWidth - addGap * 2,
            height: SheetMetric.fieldHeight
        )
        addButton.frame = NSRect(x: bounds.width - pad - addWidth, y: addRowY, width: addWidth, height: SheetMetric.fieldHeight)

        problemLabel.frame = NSRect(x: pad, y: problemY, width: contentWidth, height: SheetMetric.labelHeight)

        let cancelWidth = sheetButtonWidth("Cancel")
        let saveWidth = sheetButtonWidth("Save")
        saveButton.frame = NSRect(x: bounds.width - pad - saveWidth, y: buttonsY, width: saveWidth, height: SheetMetric.buttonHeight)
        cancelButton.frame = NSRect(x: bounds.width - pad - saveWidth - 12 - cancelWidth, y: buttonsY, width: cancelWidth, height: SheetMetric.buttonHeight)
    }
}

/// One row of the accounts: the agent, the name, and the three buttons.
@MainActor
private final class AccountRowView: FlippedView {
    let upButton = SheetButton(symbol: "chevron.up")
    let downButton = SheetButton(symbol: "chevron.down")
    let removeButton = SheetButton(symbol: "xmark")

    private let agentField = shellLabel("", font: Theme.Font.ui(13), color: Theme.Color.soft)
    private let nameField = shellLabel("", font: Theme.Font.ui(13), color: Theme.Color.text)

    init(account: PWAgentAccount) {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.account(account.accountID))
        upButton.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.accountUp(account.accountID))
        downButton.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.accountDown(account.accountID))
        removeButton.identifier = NSUserInterfaceItemIdentifier(OrganizationSettingsID.accountRemove(account.accountID))
        agentField.stringValue = account.agent
        nameField.stringValue = account.name
        for view in [agentField, nameField, upButton, downButton, removeButton] {
            addSubview(view)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("this row is made in code")
    }

    override func layout() {
        super.layout()
        let side = SheetMetric.sideButton
        let gap = SheetMetric.sideButtonGap
        let centerY = (bounds.height - side) / 2
        removeButton.frame = NSRect(x: bounds.width - side, y: centerY, width: side, height: side)
        downButton.frame = NSRect(x: bounds.width - side * 2 - gap, y: centerY, width: side, height: side)
        upButton.frame = NSRect(x: bounds.width - side * 3 - gap * 2, y: centerY, width: side, height: side)
        let textHeight = SheetMetric.labelHeight
        let textY = (bounds.height - textHeight) / 2
        agentField.frame = NSRect(x: 0, y: textY, width: SheetMetric.agentColumn, height: textHeight)
        let nameWidth = bounds.width - SheetMetric.agentColumn - (side * 3 + gap * 2) - 8
        nameField.frame = NSRect(x: SheetMetric.agentColumn, y: textY, width: max(0, nameWidth), height: textHeight)
    }
}
