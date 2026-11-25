import AppKit
import PitwallKit
import os

// Card A802. The sheet "Add a machine…" of the host menu (CONTRACTS-8.md
// 5.5): one field "SSH name", "Check" (the probe), the list of checks with
// the text and the command of each, a "Copy" button for each failing one,
// "Install" when the machine is ready, the steps live, and at the end the
// record and its token from the `credential` line (`Pairing.addMachine`),
// then the hint to log in to Claude there. The tool runs through
// `MachineTool` (card A808); its lines are `MachineLine` (card A801).
//
// Every text of a line comes from the tool and is shown as text, never as
// Markdown or a link. The token never reaches the model, a view or a log:
// only `Pairing.addMachine` gets it.

/// One check of the probe as the sheet shows it (4.4, 4.5).
public struct AddMachineRow: Equatable, Sendable, Identifiable {
    /// The name of the check.
    public var id: String
    public var ok: Bool
    public var required: Bool
    /// The `text` of the check, or its `value` when the text is empty.
    public var text: String
    /// The one command, or empty.
    public var command: String
    /// A failing check with a command has "Copy".
    public var showsCopy: Bool

    public init(id: String, ok: Bool, required: Bool, text: String, command: String, showsCopy: Bool) {
        self.id = id
        self.ok = ok
        self.required = required
        self.text = text
        self.command = command
        self.showsCopy = showsCopy
    }
}

/// What the sheet shows. The controller makes it; the view only draws it.
public struct AddMachineModel: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// The owner types the SSH name.
        case editing
        /// The probe runs.
        case checking
        /// The probe ended: `end` says whether the machine is ready.
        case checked
        /// The install runs: `steps` grow.
        case installing
        /// The install ended and the record is there (`record`).
        case installed
        /// The tool failed: `error` says why.
        case failed
    }

    public var sshName = ""
    public var phase = Phase.editing
    /// The check lines of the last probe, in the order of the tool.
    public var checks: [MachineCheck] = []
    /// The end line of the last probe.
    public var end: MachineEnd?
    /// The step lines of the install: one entry for each step name, its
    /// last state.
    public var steps: [MachineStep] = []
    /// The record of this machine when the app has one already (the same
    /// address, `Pairing.machineRecord`): the install is an update (5.5).
    public var existing: HostRecord?
    /// The record that the install added, or the one it updated.
    public var record: HostRecord?
    /// Why the tool failed, for people. Empty: it did not.
    public var error = ""

    public init() {}

    /// Folds one line of the tool into the model: a check is added (a
    /// second probe starts the list again: `checking` clears it), an end
    /// is kept, a step replaces the entry of its name or is added. A
    /// `credential` changes nothing here: the controller hands it to
    /// `Pairing.addMachine`.
    public mutating func apply(_ line: MachineLine) {
        switch line {
        case .check(let check):
            if let index = checks.firstIndex(where: { $0.name == check.name }) {
                checks[index] = check
            } else {
                checks.append(check)
            }
        case .end(let line):
            end = line
        case .step(let step):
            if let index = steps.firstIndex(where: { $0.name == step.name }) {
                steps[index] = step
            } else {
                steps.append(step)
            }
        case .credential:
            break
        }
    }

    /// One row for each check, in order (`AddMachineRow`).
    public var rows: [AddMachineRow] {
        checks.map { check in
            AddMachineRow(
                id: check.name, ok: check.ok, required: check.required,
                text: check.text.isEmpty ? check.value : check.text, command: check.command,
                showsCopy: !check.ok && !check.command.isEmpty)
        }
    }

    /// "Check" is on: an SSH name that is not empty after trimming spaces,
    /// and no run of the tool (`checking`, `installing`).
    public var canCheck: Bool {
        !trimmedName.isEmpty && nameProblem.isEmpty && phase != .checking && phase != .installing
    }

    /// "Install" is on only after a probe whose `end` is `ready`, while
    /// nothing runs, and before an install ended (5.5: "Install" when
    /// ready).
    public var canInstall: Bool {
        // `failed` after a failed install is the second try of 5.1; a failed
        // probe has no `ready` end.
        (phase == .checked || phase == .failed) && end?.ready == true
    }

    /// The SSH name as the tool gets it.
    var trimmedName: String { sshName.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The rule of the tool for a name (4.1 rule 1), applied before "Check":
    /// 1 to 253 characters of `[A-Za-z0-9._@-]`, not starting with `-`. The
    /// text is the tool's own. Empty: the name is fine, or there is none yet.
    public var nameProblem: String {
        let name = trimmedName
        if name.isEmpty { return "" }
        let allowed = name.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || "._@-".unicodeScalars.contains(scalar))
        }
        if !allowed || name.hasPrefix("-") || name.count > Limits.sshNameMax { return "pitwall: not an SSH name" }
        return ""
    }

    /// The failing checks that the install needs, for the line above the
    /// list. When `ssh` failed, the others were not checked: it is the one.
    public var needsYou: [String] {
        if let ssh = checks.first(where: { $0.name == "ssh" }), !ssh.ok { return ["ssh"] }
        return checks.filter { !$0.ok && $0.required }.map(\.name)
    }

    /// "1 check needs you" or "<n> checks need you", with the names when
    /// there are four or fewer. Empty when no required check fails, and
    /// once an install began.
    public var checkSummary: String {
        let names = needsYou
        guard !names.isEmpty, steps.isEmpty else { return "" }
        let head = names.count == 1 ? "1 check needs you" : "\(names.count) checks need you"
        return names.count <= 4 ? "\(head): \(names.joined(separator: ", "))" : head
    }

    /// The command of "Install": `install --update` with no device name
    /// for a machine that has a record (`existing`), else `install
    /// --device-name <deviceName>` (5.5).
    public func installCommand(deviceName: String) -> MachineCommand {
        if existing != nil { return .install(sshName: trimmedName, update: true, deviceName: nil) }
        return .install(sshName: trimmedName, update: false, deviceName: deviceName)
    }

    /// After the install: "Log in to Claude in a terminal of <name>: run
    /// `claude` and follow its login." with the name of `record`. Empty
    /// before (5.5).
    public var loginHint: String {
        guard phase == .installed, let record else { return "" }
        return "Log in to Claude in a terminal of \(record.name): run `claude` and follow its login."
    }
}

/// What the owner did in the sheet. The view sends it and changes nothing.
public enum AddMachineAction: Equatable, Sendable {
    case typed(String)
    case check
    case install
    /// "Copy" of a row: its command.
    case copy(String)
    /// The button of the login hint: a terminal on the new host.
    case openTerminal
    case close
}

public enum AddMachineID {
    public static let intro = "addMachine.intro"
    public static let summary = "addMachine.summary"
    public static let heading = "addMachine.heading"
    public static let name = "addMachine.name"
    public static let check = "addMachine.check"
    public static let install = "addMachine.install"
    public static func row(_ check: String) -> String { "addMachine.row.\(check)" }
    public static func command(_ check: String) -> String { "addMachine.command.\(check)" }
    public static func copy(_ check: String) -> String { "addMachine.copy.\(check)" }
    public static func step(_ name: String) -> String { "addMachine.step.\(name)" }
    public static let problem = "addMachine.problem"
    public static let loginHint = "addMachine.loginHint"
    public static let openTerminal = "addMachine.openTerminal"
    public static let close = "addMachine.close"
    /// Card A926. The close button of the dialog's header, and the row of
    /// the machine that the probe found.
    public static let dismiss = "addMachine.dismiss"
    public static let found = "addMachine.found"
}

/// The sheet, card A926: a dialog over the dock window in the language of
/// the web's Settings window (`Theme.Dialog`). "Dumb": a click or a typed
/// character sends an action through `onAction`; the model decides. Every
/// button is an `NSControl` with its identifier of `AddMachineID`; "Check"
/// and "Install" are enabled as `canCheck` and `canInstall` say. The page
/// scrolls under the header when it is taller than the dialog. The view
/// lays out with no window.
///
/// **The layout**: the header with the title and its close button; the
/// page, `SettingsMetrics.pageInset` at its sides: what the sheet is for, the row
/// "SSH name" with its field and "Check" at the right (a name that the tool
/// refuses says so under the label), the machine that the probe found as a
/// row of the web's machines (its tile, its host name and system, its
/// address); under the heading "Checks" (with what needs the owner at its
/// right) the checks of the probe, or under "Steps" the steps of the
/// install, each with its mark, its name and the text of the tool, and a
/// failing one's command in the approval card's box with its "Copy"; the
/// problem; after an install the login hint with "Open terminal". At the
/// foot, at the right: "Close", then "Install", the main button.
@MainActor
public final class AddMachineSheet: NSView, NSTextFieldDelegate, DialogSizing {
    /// Its size, for the overlay of the window: the dialog is as high as
    /// what it shows (`fittingHeight`), at most this, the height of the
    /// web's Settings window (`min(780px, 100dvh - 96px)`, 1840).
    public static var size: NSSize {
        NSSize(width: 600, height: SettingsMetrics.height)
    }

    /// What the view shows. A new value never sends an action.
    public var model: AddMachineModel {
        didSet { refresh() }
    }

    public var onAction: ((AddMachineAction) -> Void)?

    private let header = DialogHeader(closeID: AddMachineID.dismiss)
    private let page = NSScrollView()
    private let document = FlippedView()
    private let introField = DialogText.wrapping(size: Theme.Dialog.textSize, color: Theme.Color.soft, line: Theme.Dialog.textLine)
    private let nameLabel = DialogText.label("SSH name", size: SettingsMetrics.labelFont, color: Theme.Color.text)
    private let foundField = DialogText.wrapping(size: SettingsMetrics.descriptionFont, color: Theme.Color.del, line: Theme.Dialog.detailLine)
    private let fieldBox = DialogField(mono: true, placeholder: "build-box")
    private var nameField: NSTextField { fieldBox.field }
    private let checkButton = DialogButton()
    private let machine = AddMachineFound()
    private let listHeading = DialogText.label("", size: SettingsMetrics.headingFont, weight: .medium, color: Theme.Color.text)
    private let summaryField = DialogText.label("", size: SettingsMetrics.noteFont, color: Theme.Color.amber)
    private let problemField = DialogText.wrapping(size: Theme.Dialog.textSize, color: Theme.Color.del, line: Theme.Dialog.textLine)
    private let hintField = DialogText.wrapping(size: SettingsMetrics.labelFont, color: Theme.Color.text, line: SettingsMetrics.labelLeading)
    private let terminalButton = DialogButton()
    private let installButton = DialogButton()
    private let closeButton = DialogButton()

    private var rowViews: [AddMachineListRow] = []
    private var shownList: [AddMachineListRow.Content] = []
    /// The height of the page's content, from the last layout.
    private var contentHeight: CGFloat = 0
    /// Where the line over the buttons is, while the page scrolls under it.
    private var footLine: CGFloat?

    /// What the sheet is for, under the heading.
    public static let intro =
        "Bastion installs its engine on a Mac or Linux machine that you reach with ssh <name> and a key, on your tailnet as your own user. Check changes nothing there."

    public init(model: AddMachineModel) {
        self.model = model
        super.init(frame: NSRect(origin: .zero, size: AddMachineSheet.size))
        build()
        refresh()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("this view is made in code")
    }

    public override var isFlipped: Bool { true }

    public override func draw(_ dirtyRect: NSRect) {
        DialogGround.draw(bounds, footLine: footLine)
    }

    // MARK: Building

    private func build() {
        header.titleField.stringValue = "Add a machine"
        header.titleField.identifier = NSUserInterfaceItemIdentifier(AddMachineID.heading)
        header.closeButton.onPress = { [weak self] in self?.onAction?(.close) }

        nameField.identifier = NSUserInterfaceItemIdentifier(AddMachineID.name)
        nameField.delegate = self
        nameField.setAccessibilityLabel("SSH name")
        introField.identifier = NSUserInterfaceItemIdentifier(AddMachineID.intro)
        introField.set(AddMachineSheet.intro)
        summaryField.identifier = NSUserInterfaceItemIdentifier(AddMachineID.summary)
        summaryField.alignment = .right

        checkButton.identifier = NSUserInterfaceItemIdentifier(AddMachineID.check)
        checkButton.onPress = { [weak self] in self?.onAction?(.check) }
        installButton.identifier = NSUserInterfaceItemIdentifier(AddMachineID.install)
        installButton.onPress = { [weak self] in self?.onAction?(.install) }
        closeButton.identifier = NSUserInterfaceItemIdentifier(AddMachineID.close)
        closeButton.onPress = { [weak self] in self?.onAction?(.close) }
        terminalButton.identifier = NSUserInterfaceItemIdentifier(AddMachineID.openTerminal)
        terminalButton.onPress = { [weak self] in self?.onAction?(.openTerminal) }
        problemField.identifier = NSUserInterfaceItemIdentifier(AddMachineID.problem)
        hintField.identifier = NSUserInterfaceItemIdentifier(AddMachineID.loginHint)

        page.drawsBackground = false
        page.borderType = .noBorder
        page.hasVerticalScroller = true
        page.scrollerStyle = .overlay
        page.autohidesScrollers = true
        page.documentView = document
        for view in [introField, nameLabel, foundField, fieldBox, checkButton, machine, listHeading, summaryField, problemField, hintField, terminalButton] {
            document.addSubview(view)
        }
        for view in [header, page, installButton, closeButton] {
            addSubview(view)
        }
    }

    // MARK: Drawing from the model

    private func refresh() {
        if nameField.stringValue != model.sshName { nameField.stringValue = model.sshName }
        let running = model.phase == .checking || model.phase == .installing
        nameField.isEditable = !running

        checkButton.show(title: model.phase == .checking ? "Checking…" : "Check", style: .normal, enabled: model.canCheck)
        let installed = model.phase == .installed
        installButton.isHidden = installed
        installButton.show(title: model.phase == .installing ? "Installing…" : "Install", style: .main, enabled: model.canInstall)
        closeButton.show(title: "Close", style: installed ? .main : .normal, enabled: true)

        let nameProblem = model.nameProblem
        foundField.set(nameProblem)
        foundField.isHidden = nameProblem.isEmpty
        machine.show(model.end, existing: model.existing)
        machine.isHidden = !nameProblem.isEmpty || model.end == nil

        summaryField.stringValue = model.checkSummary
        summaryField.isHidden = model.checkSummary.isEmpty
        problemField.set(model.error)
        problemField.isHidden = model.error.isEmpty
        hintField.attributedStringValue = AddMachineSheet.hint(model.loginHint)
        hintField.isHidden = model.loginHint.isEmpty
        terminalButton.isHidden = model.loginHint.isEmpty
        terminalButton.show(title: "Open terminal", style: .normal, enabled: true)

        let content = listContent()
        if content != shownList {
            shownList = content
            rebuildRows()
        }
        listHeading.stringValue = model.steps.isEmpty ? "Checks" : "Steps"
        listHeading.isHidden = content.isEmpty
        needsLayout = true
        // The overlay sizes the dialog from what it shows.
        superview?.needsLayout = true
    }

    /// The login hint (5.5). The command that it names, `claude`, is the
    /// app's own words: it is set in the code face, as the web sets code.
    /// The rest, with the name of the machine, is shown as it is.
    private static func hint(_ text: String) -> NSAttributedString {
        let font = DialogText.font(SettingsMetrics.labelFont)
        let plain = DialogText.attributed(text, font: font, color: Theme.Color.text, line: SettingsMetrics.labelLeading)
        let tail = ": run `claude` and follow its login."
        guard text.hasSuffix(tail) else { return plain }
        let line = NSMutableAttributedString(attributedString: plain)
        let range = NSRange(location: (text as NSString).length - (tail as NSString).length, length: (tail as NSString).length)
        line.replaceCharacters(in: range, with: DialogText.attributed(": run ", font: font, color: Theme.Color.text, line: SettingsMetrics.labelLeading))
        line.append(DialogText.attributed("claude", font: Theme.Font.mono(Theme.Dialog.codeSize), color: Theme.Color.text, line: SettingsMetrics.labelLeading))
        line.append(DialogText.attributed(" and follow its login.", font: font, color: Theme.Color.text, line: SettingsMetrics.labelLeading))
        return line
    }

    private func listContent() -> [AddMachineListRow.Content] {
        if !model.steps.isEmpty { return model.steps.map { .step($0) } }
        // SSH failed: the other rows were not checked, not failed.
        let sshFailed = model.checks.contains { $0.name == "ssh" && !$0.ok }
        return model.rows.map { .check($0, skipped: sshFailed && $0.id != "ssh" && !$0.ok) }
    }

    private func rebuildRows() {
        for row in rowViews { row.removeFromSuperview() }
        rowViews = shownList.map { content in
            let row = AddMachineListRow(content: content) { [weak self] command in self?.onAction?(.copy(command)) }
            document.addSubview(row)
            return row
        }
    }

    // MARK: Layout

    public override func layout() {
        super.layout()
        header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: SettingsMetrics.header)
        let buttonsY = bounds.height - SettingsMetrics.pageInset - SettingsMetrics.buttonHeight
        let pageTop = SettingsMetrics.header
        let pageBottom = buttonsY - Theme.Dialog.footTop
        page.frame = NSRect(x: 0, y: pageTop, width: bounds.width, height: max(0, pageBottom - pageTop))
        contentHeight = layoutPage(width: bounds.width)
        document.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(contentHeight, page.frame.height))
        let overflows = contentHeight > page.frame.height + 0.5
        let line = overflows ? pageBottom : nil
        if line != footLine {
            footLine = line
            needsDisplay = true
        }

        // The main button at the right edge, "Close" to its left; alone, "Close" is the main one.
        let inset = SettingsMetrics.pageInset
        let height = SettingsMetrics.buttonHeight
        let installWidth = max(DialogButton.width(of: "Install", style: .main), DialogButton.width(of: "Installing…", style: .main))
        let closeWidth = DialogButton.width(of: "Close", style: closeButton.style)
        if installButton.isHidden {
            closeButton.frame = NSRect(x: bounds.width - inset - closeWidth, y: buttonsY, width: closeWidth, height: height)
            installButton.frame = .zero
        } else {
            installButton.frame = NSRect(x: bounds.width - inset - installWidth, y: buttonsY, width: installWidth, height: height)
            closeButton.frame = NSRect(x: installButton.frame.minX - SettingsMetrics.buttonSpacing - closeWidth, y: buttonsY, width: closeWidth, height: height)
        }
    }

    /// Lays the page out for the dialog's `width`; answers its height.
    private func layoutPage(width: CGFloat) -> CGFloat {
        let inset = SettingsMetrics.pageInset
        let content = max(0, width - 2 * inset)
        var y = SettingsMetrics.pageTop

        let introHeight = introField.height(forWidth: content)
        introField.frame = NSRect(x: inset, y: y, width: content, height: introHeight)
        y += introHeight + SettingsMetrics.headingBottom

        // The row "SSH name" (`SettingRow`): the label at the left, the
        // field and "Check" at the right, a refused name under the label.
        let checkWidth = max(DialogButton.width(of: "Check"), DialogButton.width(of: "Checking…"))
        let controls = Theme.Dialog.fieldWidth + SettingsMetrics.buttonSpacing + checkWidth
        let column = max(0, content - controls - SettingsMetrics.rowSpacing)
        var rowHeight = max(Theme.Dialog.fieldHeight, SettingsMetrics.labelLeading)
        let problemHeight = foundField.isHidden ? 0 : foundField.height(forWidth: column)
        if problemHeight > 0 { rowHeight = max(rowHeight, SettingsMetrics.labelLeading + SettingsMetrics.descriptionGap + problemHeight) }
        y += SettingsMetrics.rowPadding
        let labelTop = problemHeight > 0 ? y + ((rowHeight - SettingsMetrics.labelLeading - SettingsMetrics.descriptionGap - problemHeight) / 2).rounded() : y + ((rowHeight - SettingsMetrics.labelLeading) / 2).rounded()
        let label = fittedSize(nameLabel)
        nameLabel.frame = NSRect(x: inset, y: labelTop + ((SettingsMetrics.labelLeading - label.height) / 2).rounded(), width: column, height: label.height)
        foundField.frame = problemHeight > 0 ? NSRect(x: inset, y: labelTop + SettingsMetrics.labelLeading + SettingsMetrics.descriptionGap, width: column, height: problemHeight) : .zero
        let controlsX = inset + content - controls
        let middle = y + rowHeight / 2
        fieldBox.frame = NSRect(x: controlsX, y: (middle - Theme.Dialog.fieldHeight / 2).rounded(), width: Theme.Dialog.fieldWidth, height: Theme.Dialog.fieldHeight)
        checkButton.frame = NSRect(
            x: inset + content - checkWidth, y: (middle - SettingsMetrics.buttonHeight / 2).rounded(), width: checkWidth, height: SettingsMetrics.buttonHeight)
        y += rowHeight + SettingsMetrics.rowPadding

        if !machine.isHidden {
            let height = machine.height
            machine.frame = NSRect(x: inset, y: y, width: content, height: height)
            y += height
        } else {
            machine.frame = .zero
        }

        if !listHeading.isHidden {
            y += SettingsMetrics.headingTop - SettingsMetrics.rowPadding
            let heading = fittedSize(listHeading)
            listHeading.frame = NSRect(x: inset, y: y, width: heading.width, height: Theme.Dialog.headingLine)
            if !summaryField.isHidden {
                let aside = fittedSize(summaryField)
                let left = listHeading.frame.maxX + 12
                summaryField.frame = NSRect(
                    x: left, y: y + ((Theme.Dialog.headingLine - aside.height) / 2).rounded() + 1, width: max(0, inset + content - left),
                    height: aside.height)
            } else {
                summaryField.frame = .zero
            }
            y += Theme.Dialog.headingLine + SettingsMetrics.headingBottom
            for row in rowViews {
                let height = row.height(forWidth: content)
                row.frame = NSRect(x: inset, y: y, width: content, height: height)
                y += height
            }
        } else {
            listHeading.frame = .zero
            summaryField.frame = .zero
            for row in rowViews { row.frame = .zero }
        }

        if !problemField.isHidden {
            y += SettingsMetrics.rowPadding
            let height = problemField.height(forWidth: content)
            problemField.frame = NSRect(x: inset, y: y, width: content, height: height)
            y += height
        } else {
            problemField.frame = .zero
        }
        if !hintField.isHidden {
            // A row: the hint at the left, "Open terminal" at the right.
            y += SettingsMetrics.headingTop - SettingsMetrics.rowPadding
            let buttonWidth = DialogButton.width(of: terminalButton.title)
            let text = max(0, content - buttonWidth - SettingsMetrics.rowSpacing)
            let height = DialogText.height(hintField.attributedStringValue, width: text, line: SettingsMetrics.labelLeading)
            let rowHeight = max(height, SettingsMetrics.buttonHeight)
            hintField.frame = NSRect(x: inset, y: y + ((rowHeight - height) / 2).rounded(), width: text, height: height)
            terminalButton.frame = NSRect(
                x: inset + content - buttonWidth, y: y + ((rowHeight - SettingsMetrics.buttonHeight) / 2).rounded(), width: buttonWidth,
                height: SettingsMetrics.buttonHeight)
            y += rowHeight
        } else {
            hintField.frame = .zero
            terminalButton.frame = .zero
        }
        return y + SettingsMetrics.rowPadding
    }

    /// The height that the sheet needs for what it shows now, at most
    /// `size.height`: a sheet at the start is short, a long list fills it.
    public func fittingHeight() -> CGFloat {
        let content = layoutPage(width: AddMachineSheet.size.width)
        needsLayout = true
        return min(AddMachineSheet.size.height, SettingsMetrics.header + content + DialogGround.foot)
    }

    var dialogHeight: CGFloat { fittingHeight() }

    // MARK: The field

    public func controlTextDidChange(_ notification: Notification) {
        guard (notification.object as? NSTextField) === nameField else { return }
        onAction?(.typed(nameField.stringValue))
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === nameField, commandSelector == #selector(NSResponder.insertNewline(_:)) else { return false }
        if model.canCheck { onAction?(.check) }
        return true
    }
}

/// The machine that the probe found, as a row of the web's machines
/// (`MachinesSection`, 1550): its tile, its host name with its system after
/// it, and under them its address and the record it has in Pitwall. The
/// words are those of the tool and of the record, shown as text.
@MainActor
private final class AddMachineFound: FlippedView {
    private let tile = DialogTile(.server)
    private let nameField = DialogText.label("", size: SettingsMetrics.labelFont, color: Theme.Color.text)
    private let systemField = DialogText.label("", size: SettingsMetrics.descriptionFont, color: Theme.Color.soft)
    private let detailField = DialogText.label("", size: SettingsMetrics.descriptionFont, color: Theme.Color.soft)

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(AddMachineID.found)
        for view in [tile, nameField, systemField, detailField] { addSubview(view) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AddMachineFound is made in code")
    }

    /// `py-3` around the tile.
    var height: CGFloat { Theme.Dialog.tile + 2 * SettingsMetrics.rowPadding }

    /// What the probe found (`MachineEnd`): the host name, the system and
    /// the address, and the name of the record of the same address.
    func show(_ end: MachineEnd?, existing: HostRecord?) {
        guard let end else { return }
        let system = [end.os, end.arch].filter { !$0.isEmpty }.joined(separator: " ")
        tile.glyph = end.os == "macos" || end.os == "darwin" ? .laptop : .server
        nameField.stringValue = end.hostName.isEmpty ? end.address : end.hostName
        systemField.stringValue = system
        var detail = end.hostName.isEmpty ? [] : [end.address]
        if let existing { detail.append("already in Bastion as \(existing.name)") }
        detailField.stringValue = detail.filter { !$0.isEmpty }.joined(separator: " · ")
        setAccessibilityElement(true)
        setAccessibilityLabel([nameField.stringValue, system, detailField.stringValue].filter { !$0.isEmpty }.joined(separator: ", "))
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let side = Theme.Dialog.tile
        tile.frame = NSRect(x: 0, y: ((bounds.height - side) / 2).rounded(), width: side, height: side)
        let left = side + Theme.Dialog.tileGap
        let lines = SettingsMetrics.labelLeading + (detailField.stringValue.isEmpty ? 0 : Theme.Dialog.detailLine)
        var y = ((bounds.height - lines) / 2).rounded()
        let name = fittedSize(nameField)
        let system = fittedSize(systemField)
        let nameWidth = min(name.width, max(0, bounds.width - left - system.width - Theme.Dialog.modelGap))
        nameField.frame = NSRect(x: left, y: y + ((SettingsMetrics.labelLeading - name.height) / 2).rounded(), width: nameWidth, height: name.height)
        systemField.frame = NSRect(
            x: nameField.frame.maxX + Theme.Dialog.modelGap, y: nameField.frame.maxY - system.height - 1, width: min(system.width, max(0, bounds.width - nameField.frame.maxX - Theme.Dialog.modelGap)),
            height: system.height)
        y += SettingsMetrics.labelLeading
        let detail = fittedSize(detailField)
        detailField.frame = NSRect(x: left, y: y + ((Theme.Dialog.detailLine - detail.height) / 2).rounded(), width: max(0, bounds.width - left), height: detail.height)
    }
}

/// One row of the list: a check of the probe or a step of the install, as
/// a row of the web's settings with no control: its mark, its name in the
/// code face, the text of the tool (wrapped, never cut), and for a failing
/// one with a command the command in the approval card's box with "Copy".
@MainActor
private final class AddMachineListRow: FlippedView {
    enum Content: Equatable {
        case check(AddMachineRow, skipped: Bool)
        case step(MachineStep)
    }

    private let icon: DialogMark
    private let nameField: NSTextField
    private let textField: DialogParagraph
    private let box: DialogCommandBox?

    init(content: Content, copy: @escaping @MainActor (String) -> Void) {
        let name: String
        let text: String
        let command: String
        let state: DialogMark.State
        let identifier: String
        let copyID: String
        let commandID: String
        var showsCopy = false
        switch content {
        case .check(let row, let skipped):
            name = row.id
            text = row.text
            command = row.command
            state = skipped ? .skipped : (row.ok ? .ok : (row.required ? .fail : .warn))
            identifier = AddMachineID.row(row.id)
            copyID = AddMachineID.copy(row.id)
            commandID = AddMachineID.command(row.id)
            showsCopy = row.showsCopy
        case .step(let step):
            name = step.name
            text = step.text
            command = step.state == .fail ? step.command : ""
            state = step.state == .ok ? .ok : (step.state == .fail ? .fail : .run)
            identifier = AddMachineID.step(step.name)
            copyID = AddMachineID.copy(step.name)
            commandID = AddMachineID.command(step.name)
            showsCopy = !command.isEmpty
        }
        // A check that passed or was not looked at is quiet; one that needs the owner reads in `text`.
        let quiet = state == .ok || state == .skipped || state == .run
        icon = DialogMark(state, name: name)
        nameField = DialogText.label(name, size: Theme.Dialog.codeSize, color: state == .skipped ? Theme.Color.soft : Theme.Color.text, mono: true)
        textField = DialogText.wrapping(size: Theme.Dialog.textSize, color: quiet ? Theme.Color.soft : Theme.Color.text, line: Theme.Dialog.textLine)
        textField.set(text)
        if command.isEmpty {
            box = nil
        } else {
            let box = DialogCommandBox(command: command, copy: showsCopy ? copy : nil)
            box.commandField.identifier = NSUserInterfaceItemIdentifier(commandID)
            box.copyButton?.identifier = NSUserInterfaceItemIdentifier(copyID)
            box.copyButton?.setAccessibilityLabel("Copy the command of \(name)")
            self.box = box
        }
        super.init(frame: .zero)
        self.identifier = NSUserInterfaceItemIdentifier(identifier)
        for view in [icon, nameField, textField] { addSubview(view) }
        if let box { addSubview(box) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AddMachineListRow is made in code")
    }

    private enum Metric {
        /// Ours: a row of the list is 32 high (the web's `h-8` rows) for one line.
        static let paddingY: CGFloat = 6
        /// Between the text and the box of its command.
        static let boxGap: CGFloat = 8
    }

    private var textX: CGFloat { Theme.Dialog.markSlot + Theme.Dialog.markGap + Theme.Dialog.nameWidth + Theme.Dialog.markGap }

    private func textHeight(_ width: CGFloat) -> CGFloat {
        textField.stringValue.isEmpty ? Theme.Dialog.textLine : textField.height(forWidth: max(0, width - textX))
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        var inner = textHeight(width)
        if let box { inner += Metric.boxGap + box.height(forWidth: max(0, width - textX)) }
        return inner + 2 * Metric.paddingY
    }

    override func layout() {
        super.layout()
        let line = Theme.Dialog.textLine
        let top = Metric.paddingY
        let slot = Theme.Dialog.markSlot
        icon.frame = NSRect(x: 0, y: top + ((line - slot) / 2).rounded(), width: slot, height: slot)
        let name = fittedSize(nameField)
        let nameX = slot + Theme.Dialog.markGap
        nameField.frame = NSRect(x: nameX, y: top + ((line - name.height) / 2).rounded(), width: Theme.Dialog.nameWidth, height: name.height)
        let column = max(0, bounds.width - textX)
        let height = textHeight(bounds.width)
        textField.frame = NSRect(x: textX, y: top, width: column, height: height)
        if let box {
            box.frame = NSRect(x: textX, y: top + height + Metric.boxGap, width: column, height: box.height(forWidth: column))
        }
    }
}

/// Runs the sheet: the tool, the lines, the record (5.5).
@MainActor
public final class AddMachineController {
    /// Starts one run of the tool and gives its lines (`MachineTool.run`).
    public typealias Run = @MainActor (MachineCommand) -> AsyncThrowingStream<MachineLine, any Error>

    public private(set) var model = AddMachineModel()
    /// Called after each change of `model`.
    public var changed: @MainActor () -> Void = {}
    /// A record that an install added or updated: the app connects to it
    /// (card A806).
    public var added: @MainActor (HostRecord) -> Void = { _ in }
    /// Opens a terminal on a host (the button of the login hint).
    public var openTerminal: @MainActor (HostRecord) -> Void = { _ in }
    /// Puts a command on the pasteboard ("Copy"). The default is the
    /// general pasteboard.
    public var copy: @MainActor (String) -> Void = { AddMachineController.copyToPasteboard($0) }

    private static let log = Logger(subsystem: "pitwall", category: "add-machine")

    private let hostsFile: URL
    private let tokens: any TokenStore
    private let deviceName: String
    private let run: Run
    /// The name that the last probe ran for, trimmed.
    private var probedName = ""

    /// `hostsFile` and `tokens`: where `Pairing.addMachine` writes.
    /// `deviceName`: the name of this Mac for `--device-name`. `run`: the
    /// tool (a test gives scripted lines).
    public init(hostsFile: URL, tokens: any TokenStore, deviceName: String, run: @escaping Run) {
        self.hostsFile = hostsFile
        self.tokens = tokens
        self.deviceName = deviceName
        self.run = run
    }

    /// The field: the model takes the text, and a probe of an earlier name
    /// is forgotten (`editing`).
    public func setName(_ name: String) {
        guard model.phase != .checking, model.phase != .installing else { return }
        model.sshName = name
        if model.phase != .editing, model.trimmedName != probedName {
            model.phase = .editing
            model.checks = []
            model.end = nil
            model.steps = []
            model.existing = nil
            model.record = nil
            model.error = ""
        }
        changed()
    }

    /// "Check": `probe <sshName>`, its lines into the model as they come.
    /// When its `end` names the address of a record of the app
    /// (`Pairing.machineRecord` with the records of `hostsFile`), that
    /// record is `existing`, and the probe runs once more with `--update`,
    /// whose lines replace the first ones (4.1 rule 9: an update requires
    /// fewer checks). A status that is not 0 is not an error here: the
    /// checks say why the machine is not ready. A tool that does not start
    /// is `failed` with its cause.
    public func check() async {
        guard model.canCheck else { return }
        let name = model.trimmedName
        probedName = name
        model.phase = .checking
        model.checks = []
        model.end = nil
        model.steps = []
        model.existing = nil
        model.record = nil
        model.error = ""
        changed()

        var last = (failure: String?.none, status: Int32?.none)
        let first = await probe(.probe(sshName: name, update: false))
        if let failure = first.failure { return fail(failure) }
        last = first
        if let address = model.end?.address {
            let records: [HostRecord]
            do {
                records = try HostRecordFile(url: hostsFile).load()
            } catch {
                Self.log.error("the host list could not be read: \(String(describing: error), privacy: .public)")
                // No Install on a guess: the machine may have a record.
                model.end = nil
                return fail("The list of hosts could not be read.")
            }
            if let known = Pairing.machineRecord(address: address, in: records) {
                model.existing = known
                model.checks = []
                model.end = nil
                changed()
                let again = await probe(.probe(sshName: name, update: true))
                if let failure = again.failure { return fail(failure) }
                last = again
            }
        }
        // A probe with no `end` line did not run: a bad name for the tool, or a crash.
        if model.end == nil, model.checks.isEmpty {
            let status = last.status.map { " (status \($0))" } ?? ""
            return fail("\(name) gave no answer to the check\(status).")
        }
        model.phase = .checked
        changed()
    }

    /// "Install", only when `canInstall`: `installCommand(deviceName:)`,
    /// the steps into the model as they come. A `credential` line goes to
    /// `Pairing.addMachine` (the token first, then the record) and the
    /// record to `added`; an update has no credential and keeps the record
    /// as it is, which goes to `added` too. Then `installed`, with the
    /// login hint. A failed step, or a status that is not 0, is `failed`:
    /// the steps show which; what the earlier steps made stays, and a
    /// second install goes on from it (5.1).
    public func install() async {
        guard model.canInstall else { return }
        let command = model.installCommand(deviceName: deviceName)
        let update = model.existing != nil
        model.phase = .installing
        model.steps = []
        model.record = nil
        model.error = ""
        changed()

        // The credential comes from the machine: it is only good for the
        // address that the probe saw (and, for an update, its record's).
        let address = model.end?.address ?? ""
        var made: HostRecord?
        var failure: String?
        do {
            for try await line in run(command) {
                model.apply(line)
                // An update keeps its record and its token as they are.
                if case .credential(let credential) = line {
                    var known = address
                    if let existing = model.existing, case .webSocket(let url) = existing.endpoint { known = url.host ?? "" }
                    guard !address.isEmpty, credential.url.host == address, known == address else {
                        Self.log.error("a credential named another address than the probe")
                        failure = "The machine gave a credential for another address. Nothing was changed."
                        break
                    }
                    if !update {
                        // Card A976b: the token goes to the Keychain off the main thread; the host file is written here.
                        made = try await Pairing.addMachineInApp(credential, expectedAddress: address, hostsFile: hostsFile, tokens: tokens)
                    }
                }
                changed()
            }
        } catch let error as MachineToolError {
            failure = describe(error, step: model.steps.last { $0.state == .fail })
        } catch {
            Self.log.error("the install stopped: \(String(describing: error), privacy: .public)")
            failure = "The machine was installed, but Bastion could not save its record. Install again to retry."
        }
        if failure == nil, let step = model.steps.first(where: { $0.state == .fail }) {
            failure = "The install stopped at the step “\(step.name)”."
        }
        let record = update ? model.existing : made
        if failure == nil, record == nil { failure = "The tool gave no record of the machine." }
        if let failure { return fail(failure) }
        model.record = record
        model.phase = .installed
        changed()
        if let record { added(record) }
    }

    /// The actions of the view.
    public func send(_ action: AddMachineAction) {
        switch action {
        case .typed(let name): setName(name)
        case .check: Task { await check() }
        case .install: Task { await install() }
        case .copy(let command): copy(command)
        case .openTerminal:
            if let record = model.record { openTerminal(record) }
        case .close:
            // The window that shows the sheet closes it (card A806).
            break
        }
    }

    /// The general pasteboard, as text.
    public static func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    // MARK: Private

    /// Runs one probe into the model. Returns why the tool failed, or `nil`:
    /// a status that is not 0 is a probe that is not ready.
    private func probe(_ command: MachineCommand) async -> (failure: String?, status: Int32?) {
        do {
            for try await line in run(command) {
                model.apply(line)
                changed()
            }
        } catch let error as MachineToolError {
            if case .exited(let status) = error { return (nil, status) }
            return (describe(error, step: nil), nil)
        } catch {
            Self.log.error("the check stopped: \(String(describing: error), privacy: .public)")
            return ("The check could not finish.", nil)
        }
        return (nil, nil)
    }

    private func describe(_ error: MachineToolError, step: MachineStep?) -> String {
        switch error {
        case .cannotStart(let cause):
            Self.log.error("the tool did not start: \(cause, privacy: .public)")
            return "Bastion could not start its install tool. Install the app again."
        case .exited(let status):
            if let step { return "The install stopped at the step “\(step.name)”." }
            return "The install ended with status \(status)."
        }
    }

    private func fail(_ cause: String) {
        model.phase = .failed
        model.error = cause
        changed()
    }
}
