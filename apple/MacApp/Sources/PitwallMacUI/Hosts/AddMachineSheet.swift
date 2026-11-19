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

    /// The longest SSH name (CONTRACTS-8.md 4.1 rule 1, `SSH_NAME_MAX`).
    private static let sshNameMax = 253

    /// The rule of the tool for a name (4.1 rule 1), applied before "Check":
    /// 1 to 253 characters of `[A-Za-z0-9._@-]`, not starting with `-`. The
    /// text is the tool's own. Empty: the name is fine, or there is none yet.
    public var nameProblem: String {
        let name = trimmedName
        if name.isEmpty { return "" }
        let allowed = name.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || "._@-".unicodeScalars.contains(scalar))
        }
        if !allowed || name.hasPrefix("-") || name.count > Self.sshNameMax { return "pitwall: not an SSH name" }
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
}

/// The sheet: a view of `AddMachineSheet.size`, in the look of the other
/// sheets (`Theme.Sheet`, `Theme.Color`). "Dumb": a click or a typed
/// character sends an action through `onAction`; the model decides. Every
/// button is an `NSControl` with its identifier of `AddMachineID`; "Check"
/// and "Install" are enabled as `canCheck` and `canInstall` say. The list
/// of checks scrolls inside the sheet. The view lays out with no window.
///
/// **The layout**, with `Theme.Sheet.padding` around, from the top: the
/// heading; the label "SSH name" with the field and "Check" at its right;
/// one line of what the probe found (`MachineEnd`: host name, system,
/// address); the list on `raised` (the checks of the probe, or, once an
/// install began, its steps), as high as its rows up to the room that is
/// left; the problem (`error`); after an install the login hint with its
/// button; at the bottom right "Install" and "Close".
@MainActor
public final class AddMachineSheet: NSView, NSTextFieldDelegate {
    /// Its size, for the overlay of the window.
    public static var size: NSSize {
        NSSize(width: 600, height: 560)
    }

    /// What the view shows. A new value never sends an action.
    public var model: AddMachineModel {
        didSet { refresh() }
    }

    public var onAction: ((AddMachineAction) -> Void)?

    private let headingField = shellLabel("Add a machine", font: Theme.Font.ui(Theme.Sheet.titleSize, .semibold), color: Theme.Color.text)
    private let introField = AddMachineSheet.wrapping(font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.body)
    private let summaryField = AddMachineSheet.wrapping(font: Theme.Font.ui(Theme.Sheet.textSize, .semibold), color: Theme.Color.amber)
    private let nameLabel = shellLabel("SSH name", font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.soft)
    private let fieldBox = FlippedView()
    private let nameField = NSTextField()
    private let checkButton = AddMachineButton()
    private let foundField = shellLabel("", font: Theme.Font.ui(Theme.Sheet.metaSize), color: Theme.Color.mute)
    private let listBox = FlippedView()
    private let listScroll = NSScrollView()
    private let listDocument = FlippedView()
    private let problemField = AddMachineSheet.wrapping(font: Theme.Font.ui(Theme.Sheet.problemSize), color: Theme.Color.del)
    private let hintField = AddMachineSheet.wrapping(font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.body)
    private let terminalButton = AddMachineButton()
    private let installButton = AddMachineButton()
    private let closeButton = AddMachineButton()

    private var rowViews: [AddMachineListRow] = []
    private var separators: [NSView] = []
    private var shownList: [AddMachineListRow.Content] = []
    private var contentBottom: CGFloat = 0

    /// What the sheet is for, under the heading.
    public static let intro =
        "Pitwall installs its engine on a Mac or Linux machine that you reach with ssh <name> and a key, on your tailnet as your own user. Check changes nothing there."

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
        Theme.Color.surface.setFill()
        dirtyRect.fill()
    }

    // MARK: Building

    private func build() {
        headingField.identifier = NSUserInterfaceItemIdentifier(AddMachineID.heading)
        headingField.lineBreakMode = .byTruncatingMiddle

        fieldBox.wantsLayer = true
        fieldBox.layer?.backgroundColor = Theme.Color.raised.cgColor
        fieldBox.layer?.cornerRadius = Theme.Sheet.fieldRadius
        nameField.identifier = NSUserInterfaceItemIdentifier(AddMachineID.name)
        nameField.font = Theme.Font.ui(Theme.Sheet.textSize)
        nameField.textColor = Theme.Color.text
        nameField.drawsBackground = false
        nameField.isBordered = false
        nameField.isBezeled = false
        nameField.focusRingType = .none
        nameField.isEditable = true
        nameField.isSelectable = true
        nameField.lineBreakMode = .byClipping
        nameField.cell?.isScrollable = true
        nameField.cell?.usesSingleLineMode = true
        nameField.delegate = self
        nameField.placeholderAttributedString = NSAttributedString(
            string: "build-box", attributes: [.font: Theme.Font.ui(Theme.Sheet.textSize), .foregroundColor: Theme.Color.mute])
        nameField.setAccessibilityLabel("SSH name")
        introField.identifier = NSUserInterfaceItemIdentifier(AddMachineID.intro)
        introField.stringValue = AddMachineSheet.intro
        summaryField.identifier = NSUserInterfaceItemIdentifier(AddMachineID.summary)
        fieldBox.addSubview(nameField)

        checkButton.identifier = NSUserInterfaceItemIdentifier(AddMachineID.check)
        checkButton.onPress = { [weak self] in self?.onAction?(.check) }
        installButton.identifier = NSUserInterfaceItemIdentifier(AddMachineID.install)
        installButton.onPress = { [weak self] in self?.onAction?(.install) }
        closeButton.identifier = NSUserInterfaceItemIdentifier(AddMachineID.close)
        closeButton.onPress = { [weak self] in self?.onAction?(.close) }
        terminalButton.identifier = NSUserInterfaceItemIdentifier(AddMachineID.openTerminal)
        terminalButton.onPress = { [weak self] in self?.onAction?(.openTerminal) }

        foundField.lineBreakMode = .byTruncatingTail
        problemField.identifier = NSUserInterfaceItemIdentifier(AddMachineID.problem)
        hintField.identifier = NSUserInterfaceItemIdentifier(AddMachineID.loginHint)

        listBox.wantsLayer = true
        listBox.layer?.backgroundColor = Theme.Color.raised.cgColor
        listBox.layer?.cornerRadius = Theme.Sheet.fieldRadius
        listBox.layer?.masksToBounds = true
        listScroll.drawsBackground = false
        listScroll.borderType = .noBorder
        listScroll.hasVerticalScroller = true
        listScroll.scrollerStyle = .overlay
        listScroll.autohidesScrollers = true
        listScroll.documentView = listDocument
        listBox.addSubview(listScroll)

        for view in [headingField, introField, summaryField, nameLabel, fieldBox, checkButton, foundField, listBox, problemField, hintField, terminalButton, installButton, closeButton] {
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
        foundField.stringValue = nameProblem.isEmpty ? foundText() : nameProblem
        foundField.textColor = nameProblem.isEmpty ? Theme.Color.mute : Theme.Color.del
        foundField.isHidden = foundField.stringValue.isEmpty
        summaryField.stringValue = model.checkSummary
        summaryField.isHidden = model.checkSummary.isEmpty

        problemField.stringValue = model.error
        problemField.isHidden = model.error.isEmpty
        hintField.stringValue = model.loginHint
        hintField.isHidden = model.loginHint.isEmpty
        terminalButton.isHidden = model.loginHint.isEmpty
        terminalButton.show(title: "Open terminal", style: .normal, enabled: true)

        let content = listContent()
        if content != shownList {
            shownList = content
            rebuildRows()
        }
        listBox.isHidden = content.isEmpty
        needsLayout = true
    }

    /// What the probe found, as the tool says it: the host name, the system
    /// and the address.
    private func foundText() -> String {
        guard let end = model.end else { return "" }
        let system = [end.os, end.arch].filter { !$0.isEmpty }.joined(separator: " ")
        var parts = [end.hostName, system, end.address].filter { !$0.isEmpty }
        if let existing = model.existing { parts.append("already in Pitwall as \(existing.name)") }
        return parts.joined(separator: " · ")
    }

    private func listContent() -> [AddMachineListRow.Content] {
        if !model.steps.isEmpty { return model.steps.map { .step($0) } }
        // SSH failed: the other rows were not checked, not failed.
        let sshFailed = model.checks.contains { $0.name == "ssh" && !$0.ok }
        return model.rows.map { .check($0, skipped: sshFailed && $0.id != "ssh" && !$0.ok) }
    }

    private func rebuildRows() {
        for row in rowViews { row.removeFromSuperview() }
        for line in separators { line.removeFromSuperview() }
        rowViews = []
        separators = []
        for (index, content) in shownList.enumerated() {
            let row = AddMachineListRow(content: content) { [weak self] command in self?.onAction?(.copy(command)) }
            listDocument.addSubview(row)
            rowViews.append(row)
            if index < shownList.count - 1 {
                let line = shellLine()
                listDocument.addSubview(line)
                separators.append(line)
            }
        }
    }

    // MARK: Layout

    public override func layout() {
        super.layout()
        let pad = Theme.Sheet.padding
        let content = max(0, bounds.width - pad * 2)
        let gap = Theme.Sheet.gap

        var y = pad
        headingField.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.titleHeight)
        y += Theme.Sheet.titleHeight + Theme.Sheet.titleBottom

        let introHeight = AddMachineSheet.height(of: introField, width: content)
        introField.frame = NSRect(x: pad, y: y, width: content, height: introHeight)
        y += introHeight + gap

        nameLabel.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.labelHeight)
        y += Theme.Sheet.labelHeight + Theme.Sheet.labelGap
        // One width for both titles, so the field does not move.
        let checkWidth = max(AddMachineButton.width(of: "Check"), AddMachineButton.width(of: "Checking…"))
        checkButton.frame = NSRect(x: pad + content - checkWidth, y: y, width: checkWidth, height: Theme.Sheet.buttonHeight)
        fieldBox.frame = NSRect(x: pad, y: y, width: max(0, content - checkWidth - Theme.Sheet.buttonGap), height: Theme.Sheet.fieldHeight)
        let fieldHeight = fittedSize(nameField).height
        let inset = Theme.Sheet.fieldPaddingX
        nameField.frame = NSRect(
            x: inset, y: (fieldBox.frame.height - fieldHeight) / 2, width: max(0, fieldBox.frame.width - inset * 2), height: fieldHeight)
        y += Theme.Sheet.fieldHeight

        if !foundField.isHidden {
            y += Theme.Sheet.labelGap * 2
            foundField.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.labelHeight)
            y += Theme.Sheet.labelHeight
        } else {
            foundField.frame = .zero
        }
        if !summaryField.isHidden {
            y += Theme.Sheet.labelGap * 2
            let height = AddMachineSheet.height(of: summaryField, width: content)
            summaryField.frame = NSRect(x: pad, y: y, width: content, height: height)
            y += height
        } else {
            summaryField.frame = .zero
        }
        y += gap

        // Under the list, as far as the list ends: the problem, then the hint
        // with its button. The list leaves them their room.
        let buttonsY = bounds.height - pad - Theme.Sheet.buttonHeight
        let problemHeight = problemField.isHidden ? 0 : AddMachineSheet.height(of: problemField, width: content)
        let hintHeight = hintField.isHidden ? 0 : AddMachineSheet.height(of: hintField, width: content)
        let terminalGap = Theme.Sheet.labelGap * 2
        var below: [CGFloat] = []
        if problemHeight > 0 { below.append(problemHeight) }
        if hintHeight > 0 { below.append(hintHeight + terminalGap + Theme.Sheet.buttonHeight) }
        let reserved = below.reduce(0) { $0 + $1 + gap }

        let step: CGFloat = 1
        let heights = rowViews.map { $0.height(forWidth: content) }
        let documentHeight = heights.reduce(0, +) + step * CGFloat(max(0, heights.count - 1))
        let room = max(0, buttonsY - gap - reserved - y)
        let boxHeight = min(documentHeight, room)
        listBox.frame = NSRect(x: pad, y: y, width: content, height: boxHeight)
        listScroll.frame = listBox.bounds
        listDocument.frame = NSRect(x: 0, y: 0, width: content, height: documentHeight)
        var rowY: CGFloat = 0
        for (index, row) in rowViews.enumerated() {
            row.frame = NSRect(x: 0, y: rowY, width: content, height: heights[index])
            rowY += heights[index]
            if index < separators.count {
                separators[index].frame = NSRect(x: 0, y: rowY, width: content, height: step)
                rowY += step
            }
        }

        var next = listBox.isHidden ? y : y + boxHeight + gap
        if problemHeight > 0 {
            problemField.frame = NSRect(x: pad, y: next, width: content, height: problemHeight)
            next += problemHeight + gap
        } else {
            problemField.frame = .zero
        }
        if hintHeight > 0 {
            hintField.frame = NSRect(x: pad, y: next, width: content, height: hintHeight)
            terminalButton.frame = NSRect(
                x: pad, y: next + hintHeight + terminalGap, width: AddMachineButton.width(of: terminalButton.title),
                height: Theme.Sheet.buttonHeight)
        } else {
            hintField.frame = .zero
            terminalButton.frame = .zero
        }

        contentBottom = max(
            listBox.isHidden ? y : listBox.frame.maxY, problemHeight > 0 ? problemField.frame.maxY : 0,
            hintHeight > 0 ? terminalButton.frame.maxY : 0)

        // The main button at the right edge, "Close" to its left; alone, "Close" is the main one.
        let installWidth = max(AddMachineButton.width(of: "Install"), AddMachineButton.width(of: "Installing…"))
        let closeWidth = AddMachineButton.width(of: closeButton.title)
        if installButton.isHidden {
            closeButton.frame = NSRect(x: bounds.width - pad - closeWidth, y: buttonsY, width: closeWidth, height: Theme.Sheet.buttonHeight)
            installButton.frame = .zero
        } else {
            installButton.frame = NSRect(x: bounds.width - pad - installWidth, y: buttonsY, width: installWidth, height: Theme.Sheet.buttonHeight)
            closeButton.frame = NSRect(
                x: installButton.frame.minX - Theme.Sheet.buttonGap - closeWidth, y: buttonsY, width: closeWidth, height: Theme.Sheet.buttonHeight)
        }
    }

    /// The height that the sheet needs for what it shows now, at most
    /// `size.height`: a sheet at the start is short, a long list fills it.
    public func fittingHeight() -> CGFloat {
        let saved = frame
        frame = NSRect(origin: saved.origin, size: AddMachineSheet.size)
        layout()
        let fitting = min(AddMachineSheet.size.height, contentBottom + Theme.Sheet.gap + Theme.Sheet.buttonHeight + Theme.Sheet.padding)
        frame = saved
        needsLayout = true
        return fitting
    }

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

    // MARK: Small parts

    private static func wrapping(font: NSFont, color: NSColor) -> NSTextField {
        let field = shellLabel("", font: font, color: color)
        field.maximumNumberOfLines = 0
        field.lineBreakMode = .byWordWrapping
        field.usesSingleLineMode = false
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        return field
    }

    fileprivate static func height(of field: NSTextField, width: CGFloat) -> CGFloat {
        textHeight(field.stringValue, font: field.font ?? Theme.Font.ui(Theme.Sheet.textSize), width: width, mode: .byWordWrapping)
    }

    /// The height that `text` takes at `width`, in whole lines of at least
    /// `Theme.Sheet.textLineHeight`.
    fileprivate static func textHeight(_ text: String, font: NSFont, width: CGFloat, mode: NSLineBreakMode) -> CGFloat {
        guard width > 0, !text.isEmpty else { return Theme.Sheet.textLineHeight }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = mode
        let rect = (text as NSString).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font, .paragraphStyle: style])
        return max(Theme.Sheet.textLineHeight, ceil(rect.height))
    }
}

/// One row of the list: a check of the probe or a step of the install.
/// Icon, name, the text of the tool (wrapped, never cut), and for a failing
/// one with a command: the command in a box and "Copy".
@MainActor
private final class AddMachineListRow: FlippedView {
    enum Content: Equatable {
        case check(AddMachineRow, skipped: Bool)
        case step(MachineStep)
    }

    private enum Metric {
        static let iconSize: CGFloat = 16
        static let nameWidth: CGFloat = 88
        static let gap: CGFloat = 10
        static let paddingY: CGFloat = 8
        /// A row of one line: the line is centered in `Theme.Sheet.rowHeight`.
        static let singleLineTop: CGFloat = 6
        static let commandPadding: CGFloat = 8
        static let commandGap: CGFloat = 6
        static let copyWidth: CGFloat = 56
    }

    private let icon = NSImageView()
    private let nameField: NSTextField
    private let textField: NSTextField
    private let commandBox = FlippedView()
    private let commandField: NSTextField
    private let copyButton: AddMachineButton?
    private let command: String

    init(content: Content, copy: @escaping @MainActor (String) -> Void) {
        let name: String
        let text: String
        let state: IconState
        let identifier: String
        let copyID: String
        let commandID: String
        let ok: Bool
        switch content {
        case .check(let row, let skipped):
            name = row.id
            text = row.text
            command = row.command
            ok = row.ok
            state = skipped ? .skipped : (row.ok ? .ok : (row.required ? .fail : .warn))
            identifier = AddMachineID.row(row.id)
            copyID = AddMachineID.copy(row.id)
            commandID = AddMachineID.command(row.id)
            copyButton = row.showsCopy ? AddMachineButton() : nil
        case .step(let step):
            name = step.name
            text = step.text
            command = step.state == .fail ? step.command : ""
            ok = step.state == .ok
            state = step.state == .ok ? .ok : (step.state == .fail ? .fail : .run)
            identifier = AddMachineID.step(step.name)
            copyID = AddMachineID.copy(step.name)
            commandID = AddMachineID.command(step.name)
            copyButton = command.isEmpty ? nil : AddMachineButton()
        }
        nameField = shellLabel(name, font: Theme.Font.mono(12.5), color: Theme.Color.text)
        textField = AddMachineListRow.wrapping(text, font: Theme.Font.ui(Theme.Sheet.textSize), color: ok ? Theme.Color.soft : Theme.Color.body)
        commandField = AddMachineListRow.wrapping(command, font: Theme.Font.mono(Theme.Sheet.agentCommandSize), color: Theme.Color.text)
        commandField.lineBreakMode = .byWordWrapping
        super.init(frame: .zero)
        self.identifier = NSUserInterfaceItemIdentifier(identifier)

        let config = NSImage.SymbolConfiguration(pointSize: Metric.iconSize - 2, weight: .medium)
        icon.image = NSImage(systemSymbolName: state.symbol, accessibilityDescription: state.words)?.withSymbolConfiguration(config)
        icon.contentTintColor = state.color
        icon.setAccessibilityLabel("\(name): \(state.words)")
        icon.imageScaling = .scaleProportionallyDown
        nameField.lineBreakMode = .byTruncatingTail
        commandField.identifier = NSUserInterfaceItemIdentifier(commandID)
        commandBox.wantsLayer = true
        commandBox.layer?.backgroundColor = Theme.Color.surface.cgColor
        commandBox.layer?.cornerRadius = 6
        commandBox.addSubview(commandField)
        for view in [icon, nameField, textField] { addSubview(view) }
        if !command.isEmpty { addSubview(commandBox) }
        if let copyButton {
            copyButton.identifier = NSUserInterfaceItemIdentifier(copyID)
            copyButton.small = true
            copyButton.setAccessibilityLabel("Copy the command of \(name)")
            copyButton.show(title: "Copy", style: .normal, enabled: true)
            let value = command
            copyButton.onPress = { copy(value) }
            addSubview(copyButton)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AddMachineListRow is made in code")
    }

    private enum IconState {
        case ok, fail, warn, run, skipped

        var symbol: String {
            switch self {
            case .ok: "checkmark.circle.fill"
            case .fail: "xmark.circle.fill"
            case .warn: "exclamationmark.triangle.fill"
            case .run: "circle.dotted"
            case .skipped: "minus.circle"
            }
        }

        var words: String {
            switch self {
            case .ok: "Passed"
            case .fail: "Failed"
            case .warn: "Optional, not found"
            case .run: "Running"
            case .skipped: "Not checked"
            }
        }

        var color: NSColor {
            switch self {
            case .ok: Theme.Color.add
            case .fail: Theme.Color.del
            case .warn: Theme.Color.amber
            case .run: Theme.Color.blue
            case .skipped: Theme.Color.mute
            }
        }
    }

    /// The text column: from after the name to before "Copy".
    private func textWidth(_ width: CGFloat) -> CGFloat {
        let left = Theme.Sheet.fieldPaddingX + Metric.iconSize + Metric.gap + Metric.nameWidth + Metric.gap
        let right = Theme.Sheet.fieldPaddingX + (copyButton == nil ? 0 : Metric.copyWidth + Metric.gap)
        return max(0, width - left - right)
    }

    private func commandBoxHeight(_ width: CGFloat) -> CGFloat {
        let inner = max(0, width - Metric.commandPadding * 2)
        let text = AddMachineSheet.textHeight(command, font: Theme.Font.mono(Theme.Sheet.agentCommandSize), width: inner, mode: .byWordWrapping)
        return text + 4
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        let column = textWidth(width)
        var inner = textField.stringValue.isEmpty ? Theme.Sheet.textLineHeight : AddMachineSheet.height(of: textField, width: column)
        if !command.isEmpty { inner += Metric.commandGap + commandBoxHeight(column) }
        return max(Theme.Sheet.rowHeight, inner + top(forInner: inner) * 2)
    }

    private func top(forInner inner: CGFloat) -> CGFloat {
        inner <= Theme.Sheet.textLineHeight ? Metric.singleLineTop : Metric.paddingY
    }

    override func layout() {
        super.layout()
        let padX = Theme.Sheet.fieldPaddingX
        let line = Theme.Sheet.textLineHeight
        let column = textWidth(bounds.width)
        let textHeight = textField.stringValue.isEmpty ? line : AddMachineSheet.height(of: textField, width: column)
        let pad = top(forInner: command.isEmpty ? textHeight : .infinity)
        icon.frame = NSRect(x: padX, y: pad + (line - Metric.iconSize) / 2, width: Metric.iconSize, height: Metric.iconSize)
        let nameHeight = fittedSize(nameField).height
        let nameX = padX + Metric.iconSize + Metric.gap
        nameField.frame = NSRect(x: nameX, y: pad + (line - nameHeight) / 2, width: Metric.nameWidth, height: nameHeight)
        let textX = nameX + Metric.nameWidth + Metric.gap
        var y = pad
        textField.frame = NSRect(x: textX, y: y, width: column, height: textHeight)
        y += textHeight
        if !command.isEmpty {
            y += Metric.commandGap
            let boxHeight = commandBoxHeight(column)
            commandBox.frame = NSRect(x: textX, y: y, width: column, height: boxHeight)
            commandField.frame = NSRect(
                x: Metric.commandPadding, y: 2, width: max(0, column - Metric.commandPadding * 2), height: boxHeight - 4)
        }
        if let copyButton {
            let h = Theme.Sheet.agentRowButtonHeight
            let centre = command.isEmpty ? pad + line / 2 : commandBox.frame.midY
            copyButton.frame = NSRect(x: bounds.width - padX - Metric.copyWidth, y: centre - h / 2, width: Metric.copyWidth, height: h)
        }
    }

    private static func wrapping(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let field = shellLabel(text, font: font, color: color)
        field.maximumNumberOfLines = 0
        field.lineBreakMode = .byWordWrapping
        field.usesSingleLineMode = false
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        return field
    }
}

/// A button of the sheet, as the other sheets draw theirs: the main button
/// has `text` behind and its word in `bg`; else `raised` behind and `text`
/// (`mute` when off). `small` is the "Copy" of a row: 12, a line around it.
/// It reports a press through `onPress` and never changes `isEnabled`
/// itself.
@MainActor
private final class AddMachineButton: NSButton {
    enum Style { case main, normal }

    var onPress: (@MainActor () -> Void)?
    var small = false

    init() {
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
        fatalError("AddMachineButton is made in code")
    }

    override var isFlipped: Bool { true }

    static func width(of title: String) -> CGFloat {
        shellTextSize(title, font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium)).width + Theme.Sheet.buttonPaddingX * 2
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
        case .normal:
            background = small ? Theme.Color.hover : Theme.Color.raised
            foreground = enabled ? Theme.Color.text : Theme.Color.mute
        }
        layer?.backgroundColor = background.cgColor
        layer?.cornerRadius = small ? 6 : Theme.Sheet.buttonRadius
        layer?.borderWidth = small ? 1 : 0
        layer?.borderColor = Theme.Color.lineStrong.cgColor
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: Theme.Font.ui(small ? Theme.Sheet.agentCommandSize : Theme.Sheet.buttonSize, .medium),
                .foregroundColor: foreground,
            ])
    }

    @objc private func fire() {
        onPress?()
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
                        made = try Pairing.addMachine(credential, expectedAddress: address, hostsFile: hostsFile, tokens: tokens)
                    }
                }
                changed()
            }
        } catch let error as MachineToolError {
            failure = describe(error, step: model.steps.last { $0.state == .fail })
        } catch {
            Self.log.error("the install stopped: \(String(describing: error), privacy: .public)")
            failure = "The machine was installed, but Pitwall could not save its record. Install again to retry."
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
            return "Pitwall could not start its install tool. Install the app again."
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
