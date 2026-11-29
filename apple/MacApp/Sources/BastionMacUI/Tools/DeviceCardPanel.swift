import AppKit
import BastionKit

// Card A406. The card of a device request on this Mac (CONTRACTS-4.md 14.4
// rules 7 and 8): a panel above the other windows, also when the app is not
// in front, that never takes the keyboard. Its texts are host data: shown,
// never run. Every color, size and font comes from `Theme`.

public enum DeviceCardID {
    /// The host dot and the short name of the host.
    public static let host = "device.host"
    public static let chat = "device.chat"
    public static let workspace = "device.workspace"
    public static let agent = "device.agent"
    /// The whole command, escaped (`DeviceCard.shownCommand`), in a
    /// monospace font in a scroll view: never cut.
    public static let command = "device.command"
    /// "<n> bytes · <m> lines".
    public static let size = "device.size"
    public static let folder = "device.folder"
    /// "Time limit: <n> seconds".
    public static let timeLimit = "device.timeLimit"
    /// "The output goes to the agent."
    public static let output = "device.output"
    /// "The list is full." when the card offers no "Always" for that reason.
    public static let listFull = "device.listFull"
    public static let runOnce = "device.runOnce"
    public static let always = "device.always"
    public static let deny = "device.deny"
}

/// The panel of one card. The wiring (card A408) shows it with
/// `orderFrontRegardless()`, and posts a notification when the app is not
/// in front.
///
/// - It cannot become the key window (`canBecomeKey` false) nor the main
///   window; it floats above the other windows (`level` `.floating`) on
///   every space, and it stays when the app is not active
///   (`hidesOnDeactivate` false).
/// - It has no default button and no key equivalent: Return, Enter, Space
///   and Escape do nothing (`performKeyEquivalent` and `keyDown` send no
///   decision).
/// - Its content, from the top: the host (`DeviceCardID.host`: a dot in
///   the color of `hostColorHex` and `hostShortName`), the chat title, the
///   workspace, the agent, the command (`DeviceCardID.command`), its size,
///   the folder ("Home folder" when `cwd` is empty), the time limit, and
///   "The output goes to the agent.". Then the buttons: "Run once"
///   (`DeviceCardID.runOnce`), "Always for this exact command"
///   (`DeviceCardID.always`, only when `card.offersAlways`), "Deny"
///   (`DeviceCardID.deny`); with `card.listFull`, the line "The list is
///   full." in place of "Always".
/// - "Run once" and "Always" are not enabled for the first
///   `Limits.deviceCardArm` after the panel is made; then they are. "Deny"
///   is enabled at once.
/// - A click sends `.runOnce`, `.always` or `.deny` through `onDecision`,
///   once; the panel then sends nothing more (the wiring closes it).
public final class DeviceCardPanel: NSPanel {
    public let card: DeviceCard

    public var onDecision: (@MainActor (BNDeviceDecision) -> Void)?

    private let runOnceButton = CardButton(title: "Run once", id: DeviceCardID.runOnce)
    private let alwaysButton = CardButton(title: "Always for this exact command", id: DeviceCardID.always)
    private let denyButton = CardButton(title: "Deny", id: DeviceCardID.deny)
    /// True after the first click: the panel sends one decision only.
    private var decided = false
    private var armTimer: Timer?

    public init(card: DeviceCard) {
        self.card = card
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Theme.Metric.drawerWidth, height: Theme.Metric.drawerWidth),
            styleMask: [.titled, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false)
        title = "Run a command on this Mac?"
        isReleasedWhenClosed = false
        level = .floating
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isFloatingPanel = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = Theme.Color.surface

        let content = NSView()
        content.addSubview(stack())
        contentView = content
        if let stack = content.subviews.first {
            let inset = Theme.Sheet.padding
            NSLayoutConstraint.activate([
                content.widthAnchor.constraint(equalToConstant: Theme.Metric.drawerWidth),
                stack.topAnchor.constraint(equalTo: content.topAnchor, constant: inset),
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: inset),
                stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -inset),
                stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -inset),
            ])
        }
        content.layoutSubtreeIfNeeded()
        setContentSize(content.fittingSize)

        // "Run once" and "Always" wait `DEVICE_CARD_ARM`, so a card that
        // shows under the cursor or the typing of the owner is not pressed
        // by mistake (14.4 rule 8). "Deny" is safe at once.
        runOnceButton.isEnabled = false
        alwaysButton.isEnabled = false
        for button in [runOnceButton, alwaysButton, denyButton] { button.onPress = { [weak self] in self?.pressed($0) } }
        let timer = Timer(timeInterval: Limits.deviceCardArm, target: self, selector: #selector(arm), userInfo: nil, repeats: false)
        RunLoop.main.add(timer, forMode: .common)
        armTimer = timer
    }

    /// Real in P4.0 (14.4 rule 8): the card never takes the keyboard.
    override public var canBecomeKey: Bool { false }

    override public var canBecomeMain: Bool { false }

    // No key does anything: Return, Enter, Space and Escape send no decision.
    override public func performKeyEquivalent(with event: NSEvent) -> Bool { true }

    override public func keyDown(with event: NSEvent) {}

    override public func cancelOperation(_ sender: Any?) {}

    override public func close() {
        armTimer?.invalidate()
        armTimer = nil
        super.close()
    }

    @objc private func arm() {
        armTimer = nil
        runOnceButton.isEnabled = true
        alwaysButton.isEnabled = true
    }

    private func pressed(_ button: CardButton) {
        guard !decided, button.isEnabled else { return }
        let decision: BNDeviceDecision
        switch button {
        case runOnceButton: decision = .runOnce
        case alwaysButton: decision = .always
        default: decision = .deny
        }
        decided = true
        onDecision?(decision)
    }

    /// The content, from the top (see the doc comment of the class).
    private func stack() -> NSStackView {
        let request = card.request
        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.backgroundColor = (NSColor(hexString: card.hostColorHex) ?? Theme.Color.mute).cgColor
        dot.layer?.cornerRadius = Theme.Metric.railDot / 2
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: Theme.Metric.railDot),
            dot.heightAnchor.constraint(equalToConstant: Theme.Metric.railDot),
        ])
        let host = NSStackView(views: [dot, label(card.hostShortName, size: Theme.Sheet.titleSize, weight: .semibold, color: Theme.Color.text)])
        host.orientation = .horizontal
        host.spacing = Theme.Sheet.labelGap * 2
        host.identifier = NSUserInterfaceItemIdentifier(DeviceCardID.host)

        var views: [NSView] = [
            host,
            label("Chat: " + DeviceRequests.escaped(request.chatTitle), id: DeviceCardID.chat),
            label("Workspace: " + DeviceRequests.escaped(request.workspaceName), id: DeviceCardID.workspace),
            label("Agent: " + DeviceRequests.escaped(request.agentName), id: DeviceCardID.agent),
            commandView(),
            label(
                "\(card.byteCount) \(card.byteCount == 1 ? "byte" : "bytes") · \(card.lineCount) \(card.lineCount == 1 ? "line" : "lines")",
                id: DeviceCardID.size, size: Theme.Sheet.metaSize, color: Theme.Color.mute),
            label(request.cwd.isEmpty ? "Home folder" : DeviceRequests.escaped(request.cwd), id: DeviceCardID.folder, mono: true),
            label("Time limit: \(request.timeoutS) seconds", id: DeviceCardID.timeLimit),
            label("The output goes to the agent.", id: DeviceCardID.output, color: Theme.Color.amber),
        ]
        var buttons: [NSView] = [runOnceButton]
        if card.offersAlways {
            buttons.append(alwaysButton)
        } else if card.listFull {
            buttons.append(label("The list is full.", id: DeviceCardID.listFull, color: Theme.Color.mute))
        }
        buttons.append(denyButton)
        let row = NSStackView(views: buttons)
        row.orientation = .horizontal
        row.spacing = Theme.Sheet.buttonGap
        views.append(row)

        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Theme.Sheet.gap
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    /// The whole command in a monospace font, in a scroll view: never cut.
    private func commandView() -> NSView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        scroll.backgroundColor = Theme.Color.raised
        scroll.borderType = .noBorder
        let width = Theme.Metric.drawerWidth - 2 * Theme.Sheet.padding
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: Theme.Sheet.textLineHeight))
        text.identifier = NSUserInterfaceItemIdentifier(DeviceCardID.command)
        text.isEditable = false
        text.isSelectable = false
        text.drawsBackground = false
        text.font = Theme.Font.mono(Theme.Sheet.textSize)
        text.textColor = Theme.Color.text
        text.textContainerInset = NSSize(width: Theme.Sheet.fieldPaddingX, height: Theme.Sheet.fieldPaddingX)
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.string = card.shownCommand
        scroll.documentView = text
        // Short commands show whole; long ones scroll inside a few lines.
        let shownLines = CGFloat(min(max(card.lineCount, 2), 10))
        NSLayoutConstraint.activate([
            scroll.widthAnchor.constraint(equalToConstant: width),
            scroll.heightAnchor.constraint(equalToConstant: shownLines * Theme.Sheet.textLineHeight + 2 * Theme.Sheet.fieldPaddingX),
        ])
        return scroll
    }

    private func label(
        _ string: String, id: String? = nil, size: CGFloat = Theme.Sheet.textSize, weight: NSFont.Weight = .regular, color: NSColor = Theme.Color.body,
        mono: Bool = false
    ) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: string)
        field.font = mono ? Theme.Font.mono(size, weight) : Theme.Font.ui(size, weight)
        field.textColor = color
        field.preferredMaxLayoutWidth = Theme.Metric.drawerWidth - 2 * Theme.Sheet.padding
        if let id { field.identifier = NSUserInterfaceItemIdentifier(id) }
        return field
    }
}

/// A button of the card. No key equivalent, and a click works on a panel
/// that is not key (the card never is).
@MainActor
private final class CardButton: NSButton {
    var onPress: (@MainActor (CardButton) -> Void)?
    private let label: String

    init(title: String, id: String) {
        label = title
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(id)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        keyEquivalent = ""
        wantsLayer = true
        layer?.cornerRadius = Theme.Sheet.buttonRadius
        layer?.backgroundColor = Theme.Color.raised.cgColor
        target = self
        action = #selector(fire)
        self.title = title
        paint()
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Theme.Sheet.buttonHeight),
            widthAnchor.constraint(equalToConstant: ceil(attributedTitle.size().width) + 2 * Theme.Sheet.buttonPaddingX),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("CardButton is made in code")
    }

    override var isEnabled: Bool {
        didSet { paint() }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func fire() {
        onPress?(self)
    }

    private func paint() {
        attributedTitle = NSAttributedString(
            string: label,
            attributes: [.font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium), .foregroundColor: isEnabled ? Theme.Color.text : Theme.Color.mute])
    }
}
