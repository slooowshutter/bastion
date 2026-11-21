import AppKit
import PitwallKit

// Card A407. The views of part 4 in a chat (CONTRACTS-4.md 9 rules 2 and 3,
// 11.5, 11.6): the row of a nested run in the calling chat, and the three
// buttons of an engine question. The wiring (card A408) puts them into the
// chat view (`ChatBlockViews.swift`). Every color, size and font comes from
// `Theme`.

public enum NestedRunID {
    /// The row of a nested run, by the nested chat ID: a button whose title
    /// is `NestedRunRow.text`.
    public static func row(_ chatID: String) -> String { "nested.row.\(chatID)" }
    /// The server name of an engine question, above its buttons.
    public static func server(_ requestID: String) -> String { "nested.server.\(requestID)" }
    /// The buttons of an engine question, by its request ID.
    public static func allowOnce(_ requestID: String) -> String { "nested.allowOnce.\(requestID)" }
    public static func always(_ requestID: String) -> String { "nested.always.\(requestID)" }
    public static func deny(_ requestID: String) -> String { "nested.deny.\(requestID)" }
}

/// A button with no border whose title is drawn as it was set.
@MainActor
private final class NestedButton: NSButton {
    var onClick: (@MainActor () -> Void)?

    init(id: String) {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(id)
        isBordered = false
        bezelStyle = .regularSquare
        imagePosition = .noImage
        setButtonType(.momentaryChange)
        focusRingType = .none
        target = self
        action = #selector(fire)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("NestedButton is made in code") }

    @objc private func fire() { onClick?() }
}

/// The row of a `nested_run` in the calling chat: "<agent> · <model> —
/// <title>" (`NestedRunRow.text`) in `soft`, with a mark of a link. A click
/// sends the nested chat ID through `onOpen`.
public final class NestedRunRowView: NSView {
    public var row: NestedRunRow {
        didSet { apply() }
    }

    public var onOpen: (@MainActor (String) -> Void)?

    private let button = NestedButton(id: "")

    public init(row: NestedRunRow) {
        self.row = row
        super.init(frame: .zero)
        button.imagePosition = .imageTrailing
        button.alignment = .left
        button.lineBreakMode = .byTruncatingTail
        button.image = NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Theme.Chat.approvalDetailSize, weight: .regular))
        button.contentTintColor = Theme.Color.soft
        addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),
            button.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            button.heightAnchor.constraint(equalToConstant: Theme.Chat.approvalDetailHeight),
        ])
        apply()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("NestedRunRowView is made in code")
    }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: Theme.Chat.approvalDetailHeight)
    }

    private func apply() {
        button.identifier = NSUserInterfaceItemIdentifier(NestedRunID.row(row.chatID))
        button.attributedTitle = NSAttributedString(
            string: row.text,
            attributes: [.font: Theme.Font.ui(Theme.Chat.approvalDetailSize), .foregroundColor: Theme.Color.soft]
        )
        // The click sends the chat ID that the row has now, not the one of the start.
        button.onClick = { [weak self] in
            guard let self else { return }
            onOpen?(row.chatID)
        }
        button.toolTip = row.text
    }
}

/// The head and the buttons of an approval card whose `server` is set (an
/// engine question): the server name (`NestedRunID.server`), then one
/// button for each option of `request.options` that it
/// knows, in this order: "Allow once" (`ALLOW_ONCE`), "Always"
/// (`ALLOW_ALWAYS`), "Deny" (`DENY`). A click sends that option through
/// `onAnswer`. A request with an empty `server` (a question of the agent)
/// shows no server name and no "Always", whatever its options. Card A925:
/// a button that would pass `width` starts a new row at the left,
/// `approvalButtonGap` under the row before, as the buttons of part 5 do.
public final class EngineQuestionButtons: NSView {
    public var request: PWApprovalRequested {
        didSet { apply() }
    }

    public var onAnswer: (@MainActor (PWApprovalOption) -> Void)?

    /// Card A925. The width of the card inside its padding: the buttons
    /// that do not fit in it go on to a next row. Unbounded: one row.
    var width = CGFloat.greatestFiniteMagnitude {
        didSet { if width != oldValue { apply() } }
    }

    private let serverLabel = NSTextField(labelWithString: "")
    private let head = NSStackView()
    private let column = NSStackView()
    /// The rows of the buttons shown, from the top.
    private var rows: [NSStackView] = []
    private var buttons: [PWApprovalOption: NestedButton] = [:]
    /// The width of each button, as `makeButton` gives it.
    private var widths: [PWApprovalOption: CGFloat] = [:]
    private static let order: [PWApprovalOption] = [.allowOnce, .allowAlways, .deny]

    public init(request: PWApprovalRequested) {
        self.request = request
        super.init(frame: .zero)

        serverLabel.font = Theme.Font.ui(Theme.Chat.approvalTitleSize, .semibold)
        serverLabel.textColor = Theme.Color.text
        serverLabel.setContentHuggingPriority(.required, for: .horizontal)
        serverLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        head.orientation = .horizontal
        head.spacing = Theme.Chat.approvalTitleGap
        // The card above already shows the title of the tool once.
        head.addArrangedSubview(serverLabel)

        let specs: [(PWApprovalOption, String, (String) -> String)] = [
            (.allowOnce, "Allow once", NestedRunID.allowOnce),
            (.allowAlways, "Always", NestedRunID.always),
            (.deny, "Deny", NestedRunID.deny),
        ]
        for (option, title, id) in specs {
            buttons[option] = makeButton(option, title: title, id: id(request.requestID))
        }

        column.addArrangedSubview(head)
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = Theme.Chat.approvalButtonsTop
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.topAnchor.constraint(equalTo: topAnchor),
            column.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            head.trailingAnchor.constraint(lessThanOrEqualTo: column.trailingAnchor),
        ])
        apply()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("EngineQuestionButtons is made in code")
    }

    private func makeButton(_ option: PWApprovalOption, title: String, id: String) -> NestedButton {
        let button = NestedButton(id: id)
        let filled = option == .allowOnce
        let weight = filled ? Theme.Chat.approvalAllowWeight : Theme.Chat.approvalDenyWeight
        let padding = filled ? Theme.Chat.approvalAllowPaddingX : Theme.Chat.approvalDenyPaddingX
        let color = filled ? Theme.Color.bg : (option == .deny ? Theme.Color.soft : Theme.Color.text)
        let font = Theme.Font.ui(Theme.Chat.approvalButtonSize, weight)
        button.attributedTitle = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: color])
        button.wantsLayer = true
        button.layer?.cornerRadius = Theme.Chat.approvalButtonHeight / 2
        switch option {
        case .allowOnce:
            button.layer?.backgroundColor = Theme.Color.text.cgColor
        case .allowAlways:
            button.layer?.borderWidth = 1
            button.layer?.borderColor = Theme.Color.lineStrong.cgColor
        default:
            break
        }
        let width = ceil(button.attributedTitle.size().width) + 2 * padding
        widths[option] = width
        button.heightAnchor.constraint(equalToConstant: Theme.Chat.approvalButtonHeight).isActive = true
        button.widthAnchor.constraint(equalToConstant: width).isActive = true
        button.onClick = { [weak self] in self?.onAnswer?(option) }
        return button
    }

    private func apply() {
        let id = request.requestID
        let engine = !request.server.isEmpty
        serverLabel.identifier = NSUserInterfaceItemIdentifier(NestedRunID.server(id))
        // Card A969b: the name as the rest of the card, with its hidden characters marked.
        serverLabel.stringValue = ChatRows.mark(request.server)
        serverLabel.isHidden = !engine
        head.isHidden = !engine

        let ids: [PWApprovalOption: String] = [
            .allowOnce: NestedRunID.allowOnce(id), .allowAlways: NestedRunID.always(id), .deny: NestedRunID.deny(id),
        ]
        for (option, button) in buttons {
            button.identifier = NSUserInterfaceItemIdentifier(ids[option] ?? "")
            // "Always" is for an engine question only (CONTRACTS-4.md 9 rule 3).
            button.isHidden = !request.options.contains(option) || (option == .allowAlways && !engine)
        }
        placeButtons()
    }

    /// Card A925. The buttons shown, in rows that fit `width`.
    private func placeButtons() {
        var groups: [[NestedButton]] = []
        var x: CGFloat = 0
        for option in Self.order {
            guard let button = buttons[option], !button.isHidden else { continue }
            let buttonWidth = widths[option] ?? 0
            if groups.isEmpty || (x > 0 && x + buttonWidth > width) {
                groups.append([])
                x = 0
            }
            groups[groups.count - 1].append(button)
            x += buttonWidth + Theme.Chat.approvalButtonGap
        }
        for row in rows { row.removeFromSuperview() }
        rows = groups.map { group in
            let row = NSStackView(views: group)
            row.orientation = .horizontal
            row.spacing = Theme.Chat.approvalButtonGap
            row.alignment = .centerY
            return row
        }
        for row in rows {
            column.addArrangedSubview(row)
            column.setCustomSpacing(Theme.Chat.approvalButtonGap, after: row)
        }
    }
}
