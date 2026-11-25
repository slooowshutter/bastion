import AppKit
import PitwallKit

// Cards A36a and A36b. The account of a chat: the confirmation of a
// change by hand (A36a), and the line of a chat that waits at a limit
// (A36b). Card A949: the setting "Change account at a limit" is a row of
// the Settings window's Account page (`AccountPage.swift`). The words are
// `ChatAccounts` (PitwallKit). The account picker itself is a pill of the
// composer (`ComposerView`, "The account picker"). Every size, font and
// color is in `Theme.Sheet`, `Theme.Chat` and `Theme.Color`.
// CONTRACTS-6.md section 9, ARCHITECTURE.md section 8.

// MARK: - Card A36a: the confirmation

public struct AccountChangeModel: Equatable, Sendable {
    /// The account of the chat now, and the one that the owner picked.
    public var from = ""
    public var to = ""
    /// `update_chat` is on its way.
    public var isChanging = false
    /// Why the host refused. Empty: it did not.
    public var error = ""

    public init() {}
}

public enum AccountChangeAction: Equatable, Sendable {
    /// "Continue on account <to>": `update_chat` with `account` = the name.
    case confirm(account: String)
    case cancel
}

public enum AccountChangeID {
    public static let heading = "account.heading"
    public static let text = "account.text"
    /// The line of a cost, by its place in `ChatAccounts.costs`.
    public static func cost(_ index: Int) -> String { "account.cost.\(index)" }
    public static let problem = "account.problem"
    public static let confirm = "account.confirm"
    public static let cancel = "account.cancel"
}

/// The confirmation of a change of account: a view of
/// `AccountChangeSheet.size`, on `surface`, "dumb", with
/// `Theme.Sheet.padding` around. From the top:
/// 1. The heading (`AccountChangeID.heading`): "Change the account of this
///    chat?", as the title of a sheet. Then `titleBottom`.
/// 2. The text (`AccountChangeID.text`):
///    `ChatAccounts.confirmText(from:to:)`, in `Theme.Font.ui(textSize)`,
///    `body`, the line height `textLineHeight`, on as many lines as it needs.
/// 3. `gap`, the line "What it costs:" in `Theme.Font.ui(textSize,
///    .semibold)`, `text`, `labelHeight` high, then `labelGap` and one
///    label for each text of `ChatAccounts.costs`, in order
///    (`AccountChangeID.cost(index)`), `labelGap` apart: "• " and the
///    text, in `Theme.Font.ui(textSize)`, `soft`, the line height
///    `textLineHeight`, on as many lines as it needs.
/// 4. When `error` is not empty: `gap`, and the problem
///    (`AccountChangeID.problem`) in `Theme.Font.ui(problemSize)`, `del`,
///    cut with "…".
/// 5. At the bottom right: the main button (`AccountChangeID.confirm`)
///    with the title "Continue on account <to>", and `buttonGap` to its
///    left "Cancel" (`AccountChangeID.cancel`). While `isChanging` the
///    main button reads "Changing…" and is not enabled. They send
///    `.confirm(account: to)` and `.cancel`.
@MainActor
public final class AccountChangeSheet: NSView {
    public static let size = NSSize(width: 480, height: 340)

    public var model: AccountChangeModel {
        get { storedModel }
        set {
            storedModel = newValue
            render()
        }
    }

    public var onAction: (@MainActor (AccountChangeAction) -> Void)?

    private var storedModel: AccountChangeModel

    private let headingLabel = NSTextField(labelWithString: "")
    private let textLabel = NSTextField(wrappingLabelWithString: "")
    private let costsHeading = NSTextField(labelWithString: "What it costs:")
    private let problemLabel = NSTextField(labelWithString: "")
    private let confirmButton: NSButton
    private let cancelButton: NSButton
    private let costLabels = ChatAccounts.costs.indices.map { _ in NSTextField(wrappingLabelWithString: "") }

    public init(model: AccountChangeModel) {
        storedModel = model
        confirmButton = Self.makeButton()
        cancelButton = Self.makeButton()
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.surface.cgColor

        headingLabel.identifier = NSUserInterfaceItemIdentifier(AccountChangeID.heading)
        textLabel.identifier = NSUserInterfaceItemIdentifier(AccountChangeID.text)
        problemLabel.identifier = NSUserInterfaceItemIdentifier(AccountChangeID.problem)
        confirmButton.identifier = NSUserInterfaceItemIdentifier(AccountChangeID.confirm)
        cancelButton.identifier = NSUserInterfaceItemIdentifier(AccountChangeID.cancel)
        for (index, label) in costLabels.enumerated() {
            label.identifier = NSUserInterfaceItemIdentifier(AccountChangeID.cost(index))
        }

        textLabel.font = Theme.Font.ui(Theme.Sheet.textSize)
        for label in costLabels { label.font = Theme.Font.ui(Theme.Sheet.textSize) }

        headingLabel.font = Theme.Font.ui(Theme.Sheet.titleSize, .semibold)
        headingLabel.textColor = Theme.Color.text
        headingLabel.maximumNumberOfLines = 1
        headingLabel.lineBreakMode = .byTruncatingTail

        costsHeading.font = Theme.Font.ui(Theme.Sheet.textSize, .semibold)
        costsHeading.textColor = Theme.Color.text
        costsHeading.maximumNumberOfLines = 1
        costsHeading.lineBreakMode = .byTruncatingTail

        problemLabel.font = Theme.Font.ui(Theme.Sheet.problemSize)
        problemLabel.textColor = Theme.Color.del
        problemLabel.maximumNumberOfLines = 1
        problemLabel.lineBreakMode = .byTruncatingTail

        confirmButton.target = self
        confirmButton.action = #selector(confirmPressed)
        cancelButton.target = self
        cancelButton.action = #selector(cancelPressed)

        addSubview(headingLabel)
        addSubview(textLabel)
        addSubview(costsHeading)
        for label in costLabels { addSubview(label) }
        addSubview(problemLabel)
        addSubview(confirmButton)
        addSubview(cancelButton)

        render()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("AccountChangeSheet is made in code")
    }

    public override var isFlipped: Bool { true }

    // MARK: - The model into the views

    private func render() {
        headingLabel.stringValue = "Change the account of this chat?"
        Self.put(ChatAccounts.confirmText(from: storedModel.from, to: storedModel.to), into: textLabel, color: Theme.Color.body)
        for (index, label) in costLabels.enumerated() {
            Self.put("• \(ChatAccounts.costs[index])", into: label, color: Theme.Color.soft)
        }
        Self.put(storedModel.error, into: problemLabel, color: Theme.Color.del)
        problemLabel.isHidden = storedModel.error.isEmpty

        let title = storedModel.isChanging ? "Changing…" : "Continue on account \(storedModel.to)"
        Self.style(confirmButton, title: title, main: true, enabled: !storedModel.isChanging)
        Self.style(cancelButton, title: "Cancel", main: false, enabled: true)
        needsLayout = true
    }

    private static func put(_ text: String, into label: NSTextField, color: NSColor) {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = Theme.Sheet.textLineHeight
        style.maximumLineHeight = Theme.Sheet.textLineHeight
        label.attributedStringValue = NSAttributedString(
            string: text,
            attributes: [.font: label.font ?? Theme.Font.ui(Theme.Sheet.textSize), .foregroundColor: color, .paragraphStyle: style])
    }

    @discardableResult
    private static func style(_ button: NSButton, title: String, main: Bool, enabled: Bool) -> CGFloat {
        let titleColor: NSColor
        let background: NSColor
        if main {
            titleColor = enabled ? Theme.Color.bg : Theme.Color.mute
            background = enabled ? Theme.Color.text : Theme.Color.raised
        } else {
            titleColor = enabled ? Theme.Color.text : Theme.Color.mute
            background = Theme.Color.raised
        }
        button.isEnabled = enabled
        button.attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium), .foregroundColor: titleColor])
        button.layer?.backgroundColor = background.cgColor
        return ceil(button.attributedTitle.size().width) + 2 * Theme.Sheet.buttonPaddingX
    }

    private static func makeButton() -> NSButton {
        let button = NSButton(title: "", target: nil, action: nil)
        button.isBordered = false
        button.wantsLayer = true
        button.focusRingType = .none
        button.layer?.cornerRadius = Theme.Sheet.buttonRadius
        return button
    }

    // MARK: - Layout

    public override func layout() {
        super.layout()
        let pad = Theme.Sheet.padding
        let width = bounds.width - 2 * pad

        var y = pad
        headingLabel.frame = NSRect(x: pad, y: y, width: width, height: Theme.Sheet.titleHeight)
        y += Theme.Sheet.titleHeight + Theme.Sheet.titleBottom

        y = place(textLabel, at: y, x: pad, width: width, gap: Theme.Sheet.gap)
        costsHeading.frame = NSRect(x: pad, y: y, width: width, height: Theme.Sheet.labelHeight)
        y += Theme.Sheet.labelHeight + Theme.Sheet.labelGap
        for label in costLabels {
            y = place(label, at: y, x: pad, width: width, gap: Theme.Sheet.labelGap)
        }
        if !problemLabel.isHidden {
            y += Theme.Sheet.gap
            let height = ceil(problemLabel.fittingSize.height)
            problemLabel.frame = NSRect(x: pad, y: y, width: width, height: height)
        }

        let buttonHeight = Theme.Sheet.buttonHeight
        let buttonY = bounds.height - pad - buttonHeight
        let confirmWidth = Self.style(
            confirmButton,
            title: storedModel.isChanging ? "Changing…" : "Continue on account \(storedModel.to)",
            main: true,
            enabled: !storedModel.isChanging)
        confirmButton.frame = NSRect(x: bounds.width - pad - confirmWidth, y: buttonY, width: confirmWidth, height: buttonHeight)
        let cancelWidth = Self.style(cancelButton, title: "Cancel", main: false, enabled: true)
        cancelButton.frame = NSRect(
            x: confirmButton.frame.minX - Theme.Sheet.buttonGap - cancelWidth, y: buttonY, width: cancelWidth, height: buttonHeight)
    }

    private func place(_ label: NSTextField, at y: CGFloat, x: CGFloat, width: CGFloat, gap: CGFloat) -> CGFloat {
        let height = ceil(label.sizeThatFits(NSSize(width: width, height: .greatestFiniteMagnitude)).height)
        label.frame = NSRect(x: x, y: y, width: width, height: height)
        return y + height + gap
    }

    // MARK: - The actions

    @objc private func confirmPressed() {
        onAction?(.confirm(account: storedModel.to))
    }

    @objc private func cancelPressed() {
        onAction?(.cancel)
    }
}

// MARK: - Card A36b: a chat that waits at a limit

/// What the line of a chat in `LIMIT_WAIT` shows. Its owner (card A35)
/// makes it from the chat and its organization.
public struct LimitWaitModel: Equatable, Sendable {
    /// `ChatAccounts.limitText(...)`.
    public var text = ""
    /// `ChatAccounts.others(names, current:)`: one button for each.
    public var otherAccounts: [String] = []
    /// False: no button is enabled (the host is not connected, or a
    /// choice is on its way).
    public var isEnabled = true
    /// Card A945. Not empty: the workspace moves or moved (CONTRACTS-8.md
    /// 7.12), and each "Continue on" is off with this reason as its
    /// tooltip. "Wait" stays as `isEnabled` says: it only hides the line.
    public var continueOffReason = ""
    /// To-do 23: the switch "Automatically restart" (`LimitWaitID.goOn`): on when
    /// the chat goes on by itself after the reset (`ChatAccounts.goesOn`).
    public var goesOn = false
    /// The words beside it: `ChatAccounts.goOnText(...)`.
    public var goOnText = "Automatically restart"

    public init() {}
}

public enum LimitWaitAction: Equatable, Sendable {
    /// "Continue on account <x>": `update_chat` with that account, then
    /// `retry_chat` (CONTRACTS-6.md 9.2).
    case continueOn(account: String)
    /// "Wait": the owner of the view hides the line. Nothing starts by itself.
    case wait
    /// To-do 23: the switch "Automatically restart" was pressed: `update_chat`
    /// with `continue_at_reset` this value, for this chat.
    case goOn(Bool)
}

public enum LimitWaitID {
    public static let text = "limit.text"
    public static func continueOn(_ account: String) -> String { "limit.continue.\(account)" }
    public static let wait = "limit.wait"
    public static let goOn = "limit.goOn"
    public static let goOnLabel = "limit.goOnLabel"
}

/// The line of a chat that waits at a limit. Its owner puts it just above
/// the composer, as wide as the composer box. The view is "dumb".
///
/// A box as a row of the queue of the composer, but higher: `surface`
/// behind, corners of `Theme.Chat.queueRowRadius`, a border of 1 in
/// `Theme.Chat.approvalWaitingBorder`, `Theme.Chat.queueRowPaddingX` at
/// each side and 10 above and under. Inside, from the top:
/// 1. The text (`LimitWaitID.text`): `model.text` in
///    `Theme.Font.ui(Theme.Chat.noticeSize)`, `body`, with the line height
///    `Theme.Chat.noticeLineHeight`, on as many lines as it needs.
/// 2. 8, then a row of buttons, `Theme.Sheet.buttonGap` apart, from the
///    left, each `Theme.Sheet.buttonHeight` high as a button of a sheet:
///    one for each name of `otherAccounts`, in order
///    (`LimitWaitID.continueOn(name)`, the title "Continue on account
///    <name>"; the first one is a main button, `text` behind and its
///    title in `bg`), then "Wait" (`LimitWaitID.wait`). Buttons that do
///    not fit in the width go on to a next row, 6 under.
///
/// 3. To-do 23: at the right of the last row of buttons, `goOnText`
///    (`LimitWaitID.goOnLabel`, `mute`) and a switch (`LimitWaitID.goOn`)
///    that shows `goesOn`, centered on the buttons' height. When they do not
///    fit beside the buttons, they take a row of their own, 6 under.
///
/// They send `.continueOn(account:)`, `.wait` and `.goOn(_:)`. With
/// `isEnabled` false none is enabled.
@MainActor
public final class LimitWaitView: NSView {
    private var storedModel = LimitWaitModel()
    private let text = NSTextField(wrappingLabelWithString: "")
    private var buttons: [NSButton] = []
    private let goOnLabel = NSTextField(labelWithString: "Automatically restart")
    private let goOnSwitch = ProjectsSwitchButton()

    /// A new value never sends an action. The view calls
    /// `invalidateIntrinsicContentSize()` when `preferredHeight` changes.
    public var model: LimitWaitModel {
        get { storedModel }
        set {
            let was = preferredHeight
            storedModel = newValue
            rebuild()
            needsLayout = true
            if preferredHeight != was { invalidateIntrinsicContentSize() }
        }
    }

    public var onAction: (@MainActor (LimitWaitAction) -> Void)?

    public init(model: LimitWaitModel) {
        storedModel = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.surface.cgColor
        layer?.cornerRadius = Theme.Chat.queueRowRadius
        layer?.borderWidth = 1
        layer?.borderColor = Theme.Chat.approvalWaitingBorder.cgColor
        layer?.masksToBounds = true
        text.identifier = NSUserInterfaceItemIdentifier(LimitWaitID.text)
        text.textColor = Theme.Color.body
        text.maximumNumberOfLines = 0
        text.lineBreakMode = .byWordWrapping
        addSubview(text)
        goOnLabel.identifier = NSUserInterfaceItemIdentifier(LimitWaitID.goOnLabel)
        goOnLabel.font = Theme.Font.ui(Theme.Chat.noticeSize)
        addSubview(goOnLabel)
        goOnSwitch.identifier = NSUserInterfaceItemIdentifier(LimitWaitID.goOn)
        goOnSwitch.setAccessibilityLabel("Automatically restart after the reset")
        goOnSwitch.toolTip = "After the reset, this chat restarts by itself"
        goOnSwitch.target = self
        goOnSwitch.action = #selector(goOnPressed(_:))
        addSubview(goOnSwitch)
        rebuild()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("LimitWaitView is made in code")
    }

    public override var isFlipped: Bool { true }

    /// The height of the box at the width that the view has: 2 for the
    /// border + 20 + the lines of the text times `noticeLineHeight` + 8 +
    /// the rows of buttons times `buttonHeight` + 6 between two rows.
    public var preferredHeight: CGFloat {
        let lines = CGFloat(textLines(for: textWidth))
        let rows = CGFloat(buttonRows(for: textWidth).count + (goOnOwnRow(for: textWidth) ? 1 : 0))
        return 2 + 10 + lines * Theme.Chat.noticeLineHeight + 8 + rows * Theme.Sheet.buttonHeight + max(0, rows - 1) * 6 + 10
    }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: preferredHeight)
    }

    public override func layout() {
        super.layout()
        let lines = CGFloat(textLines(for: textWidth))
        let textHeight = lines * Theme.Chat.noticeLineHeight
        text.frame = NSRect(x: border + Theme.Chat.queueRowPaddingX, y: 10, width: textWidth, height: textHeight)
        var y: CGFloat = 10 + textHeight + 8
        var lastY = y
        for row in buttonRows(for: textWidth) {
            var x = border + Theme.Chat.queueRowPaddingX
            for button in row {
                let width = buttonWidth(button)
                button.frame = NSRect(x: x, y: y, width: width, height: Theme.Sheet.buttonHeight)
                x += width + Theme.Sheet.buttonGap
            }
            lastY = y
            y += Theme.Sheet.buttonHeight + 6
        }
        // The switch, at the right of the last row of buttons, or of its own row.
        let rowY = goOnOwnRow(for: textWidth) ? y : lastY
        let right = border + Theme.Chat.queueRowPaddingX + textWidth
        let switchX = right - SettingsMetrics.switchWidth
        goOnSwitch.frame = NSRect(
            x: switchX, y: rowY + (Theme.Sheet.buttonHeight - SettingsMetrics.switchHeight) / 2,
            width: SettingsMetrics.switchWidth, height: SettingsMetrics.switchHeight)
        let labelWidth = goOnLabelWidth
        let labelHeight = ceil(goOnLabel.fittingSize.height)
        goOnLabel.frame = NSRect(
            x: switchX - goOnGap - labelWidth, y: rowY + (Theme.Sheet.buttonHeight - labelHeight) / 2, width: labelWidth, height: labelHeight)
    }

    /// Card A907. The colors of `Theme.Color` again, after a change of the
    /// theme: the box and its text, and the buttons, made again.
    func applyColors() {
        layer?.backgroundColor = Theme.Color.surface.cgColor
        text.textColor = Theme.Color.body
        rebuild()
        needsLayout = true
    }

    // MARK: - The pieces

    private let border: CGFloat = 1

    private var textWidth: CGFloat {
        max(0, bounds.width - 2 * (border + Theme.Chat.queueRowPaddingX))
    }

    private func rebuild() {
        for button in buttons { button.removeFromSuperview() }
        buttons.removeAll()
        let font = Theme.Font.ui(Theme.Chat.noticeSize)
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = Theme.Chat.noticeLineHeight
        style.maximumLineHeight = Theme.Chat.noticeLineHeight
        text.attributedStringValue = NSAttributedString(
            string: storedModel.text,
            attributes: [.font: font, .foregroundColor: Theme.Color.body, .paragraphStyle: style]
        )
        goOnLabel.stringValue = storedModel.goOnText
        goOnLabel.textColor = Theme.Color.mute
        goOnSwitch.isOn = storedModel.goesOn
        goOnSwitch.isEnabled = storedModel.isEnabled
        goOnSwitch.needsDisplay = true
        var entries = storedModel.otherAccounts.map { (LimitWaitID.continueOn($0), "Continue on account \($0)") }
        entries.append((LimitWaitID.wait, "Wait"))
        for (index, entry) in entries.enumerated() {
            let isContinue = entry.0 != LimitWaitID.wait
            let off = isContinue && !storedModel.continueOffReason.isEmpty
            let button = makeButton(
                id: entry.0, title: entry.1, main: index == 0 && !storedModel.otherAccounts.isEmpty, enabled: storedModel.isEnabled && !off)
            if off { button.toolTip = storedModel.continueOffReason }
            addSubview(button)
            buttons.append(button)
        }
    }

    private func makeButton(id: String, title: String, main: Bool, enabled: Bool) -> NSButton {
        let button = NSButton(frame: .zero)
        button.isBordered = false
        button.setButtonType(.momentaryChange)
        button.wantsLayer = true
        button.focusRingType = .none
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.isEnabled = enabled
        let background: NSColor
        let color: NSColor
        if main, enabled {
            background = Theme.Color.text
            color = Theme.Color.bg
        } else {
            background = Theme.Color.raised
            color = enabled ? Theme.Color.text : Theme.Color.mute
        }
        button.layer?.cornerRadius = Theme.Sheet.buttonRadius
        button.layer?.backgroundColor = background.cgColor
        let font = Theme.Font.ui(Theme.Sheet.buttonSize, .medium)
        button.title = title
        button.attributedTitle = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: color])
        button.target = self
        button.action = #selector(buttonPressed(_:))
        return button
    }

    private let goOnGap: CGFloat = 8

    /// A label needs its `fittingSize`: its `intrinsicContentSize` is some points too narrow.
    private var goOnLabelWidth: CGFloat { ceil(goOnLabel.fittingSize.width) }

    /// The label and the switch, side by side.
    private var goOnWidth: CGFloat { goOnLabelWidth + goOnGap + SettingsMetrics.switchWidth }

    /// True when the switch does not fit at the right of the last row of buttons.
    private func goOnOwnRow(for width: CGFloat) -> Bool {
        guard let last = buttonRows(for: width).last else { return false }
        let used = last.reduce(CGFloat(0)) { $0 + buttonWidth($1) } + CGFloat(last.count - 1) * Theme.Sheet.buttonGap
        return used + 2 * Theme.Sheet.buttonGap + goOnWidth > width
    }

    private func buttonWidth(_ button: NSButton) -> CGFloat {
        let font = Theme.Font.ui(Theme.Sheet.buttonSize, .medium)
        return ceil((button.title as NSString).size(withAttributes: [.font: font]).width) + 2 * Theme.Sheet.buttonPaddingX
    }

    /// The buttons of `otherAccounts` and "Wait", split in the rows that fit `width`.
    private func buttonRows(for width: CGFloat) -> [[NSButton]] {
        var rows: [[NSButton]] = []
        var row: [NSButton] = []
        var x: CGFloat = 0
        for button in buttons {
            let buttonWidth = buttonWidth(button)
            if !row.isEmpty, x + buttonWidth > width {
                rows.append(row)
                row = []
                x = 0
            }
            row.append(button)
            x += buttonWidth + Theme.Sheet.buttonGap
        }
        if !row.isEmpty { rows.append(row) }
        return rows
    }

    /// The number of lines that `model.text` takes at `width`.
    private func textLines(for width: CGFloat) -> Int {
        guard !storedModel.text.isEmpty, width > 0 else { return 1 }
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = Theme.Chat.noticeLineHeight
        style.maximumLineHeight = Theme.Chat.noticeLineHeight
        let attr = NSAttributedString(
            string: storedModel.text,
            attributes: [.font: Theme.Font.ui(Theme.Chat.noticeSize), .paragraphStyle: style]
        )
        let storage = NSTextStorage(attributedString: attr)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let height = layout.usedRect(for: container).height
        return max(1, Int((height / Theme.Chat.noticeLineHeight).rounded()))
    }

    @objc private func goOnPressed(_ sender: ProjectsSwitchButton) {
        onAction?(.goOn(!sender.isOn))
    }

    @objc private func buttonPressed(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        if id == LimitWaitID.wait {
            onAction?(.wait)
        } else if id.hasPrefix("limit.continue.") {
            onAction?(.continueOn(account: String(id.dropFirst("limit.continue.".count))))
        }
    }
}
