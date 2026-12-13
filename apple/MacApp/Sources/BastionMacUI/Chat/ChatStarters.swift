import AppKit
import BastionKit

enum ChatStarter: String, CaseIterable {
    case review, tests, explain

    var label: String {
        switch self {
        case .review: "Review the changes"
        case .tests: "Run the tests"
        case .explain: "Explain this branch"
        }
    }

    var symbol: String {
        switch self {
        case .review: "doc.text.magnifyingglass"
        case .tests: "flask"
        case .explain: "book"
        }
    }

    var prompt: String {
        switch self {
        case .review: "Review the diff before I open the PR. Only real bugs."
        case .tests: "Run the tests and tell me what fails."
        case .explain: "Explain what this branch changes, in a few lines."
        }
    }

    /// The host record can know about the first turn before its stream reaches the pane.
    static func empty(_ record: BNChat, in chat: ShownChat) -> Bool {
        record.chatID == chat.chatID && record.workspaceID == chat.workspaceID
            && record.parentChatID.isEmpty && record.nativeSessionID.isEmpty
            && (record.state == .idle || record.state == .exited)
            && record.pendingApprovals == 0 && record.queued == 0 && record.lastSeq == 0 && !record.hasRetry
    }
}

final class ChatStarterButton: ShellButton {
    enum Metrics {
        static let top: CGFloat = 20
        static let height: CGFloat = 36
        static let side: CGFloat = 8
        static let gap: CGFloat = 10
        static let symbol: CGFloat = 17
        static let size: CGFloat = 14.5
        static let radius: CGFloat = 6
    }

    let starter: ChatStarter
    private let icon = NSImageView()
    private let nameField: NSTextField
    private var pointed = false

    init(_ starter: ChatStarter, choose: @escaping @MainActor (ChatStarter) -> Void) {
        self.starter = starter
        nameField = shellLabel(starter.label, font: Theme.Font.ui(Metrics.size), color: Theme.Color.soft)
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("chat.starter.\(starter.rawValue)")
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(starter.label)
        setAccessibilityHelp("Fills the composer with “\(starter.prompt)”")
        toolTip = starter.prompt
        focusRingType = .exterior
        layer?.cornerRadius = Metrics.radius
        icon.image = NSImage(systemSymbolName: starter.symbol, accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: Metrics.symbol, weight: .regular)
        addSubview(icon)
        addSubview(nameField)
        applyColors()
        onClick = { [weak self] in
            guard let self, self.window != nil, !self.isHiddenOrHasHiddenAncestor else { return }
            choose(starter)
        }
    }

    var minimumHeight: CGFloat { max(Metrics.symbol, fittedSize(nameField).height) }
    var idealWidth: CGFloat { 2 * Metrics.side + Metrics.symbol + Metrics.gap + fittedSize(nameField).width }

    override func layout() {
        super.layout()
        icon.frame = NSRect(x: Metrics.side, y: (bounds.height - Metrics.symbol) / 2, width: Metrics.symbol, height: Metrics.symbol)
        let x = icon.frame.maxX + Metrics.gap
        let height = fittedSize(nameField).height
        nameField.frame = NSRect(x: x, y: (bounds.height - height) / 2, width: max(0, bounds.width - x - Metrics.side), height: height)
    }

    func applyColors() {
        layer?.backgroundColor = pointed ? Theme.Color.hoverWash.cgColor : nil
        nameField.textColor = pointed ? Theme.Color.text : Theme.Color.soft
        icon.contentTintColor = nameField.textColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        pointed = true
        applyColors()
    }

    override func mouseExited(with event: NSEvent) {
        pointed = false
        applyColors()
    }
}
