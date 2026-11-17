import AppKit
import PitwallKit

// Card A905. The sample window of Graphite Dock (v11): the workspace
// "Standings tie-break" of the fixture, each panel an empty tab with its
// title and a few lines of the fixture, until the real panels move in
// (docs/SWIFT-PORT.md step 4). Card A907: the chats are the real chat.

extension Fixture {
    /// The two terminals of the Terminal drawer of design 15 (`chatWindow`):
    /// their id, title and host.
    static let dockTerminals = [("t-tests", "tests", "home"), ("t-zsh", "zsh", "this")]

    /// The dock window of the fixture, in the theme in front of `style`: the
    /// workspaces, the chats of the workspace "Standings tie-break", Changes,
    /// Files, Checks and Search, and the two terminals with their host's name
    /// from `fixture.json`, in the default layout of `DockLayout.standard`.
    /// The chats are the real chat of design 15's sample (card A907), with
    /// "Tie-break rule" and its approval card in front. It reads and saves
    /// no layout until `keepLayout(in:)`.
    @MainActor
    public static func dockWindow(style: StyleModel) throws -> DockWindowController {
        let chips = try shellModel().hosts
        let hosts = Dictionary(chips.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let work = chatWorkState()
        let states = chatStates()
        let review = reviewSample()
        let workspace = work.workspaces.first { $0.workspaceID == chatWorkspaceID }
        func panel(_ id: String, _ title: String, aside: String? = nil, monospaced: Bool = false, lines: [String]) -> DockPanel {
            DockPanel(
                id: id, title: title, aside: aside, monospaced: monospaced,
                view: DockPlaceholderView(title: title, lines: lines, monospaced: monospaced, style: style))
        }

        let workspaces = panel(
            "workspaces", "Workspaces", lines: work.workspaces.filter { $0.state != .archived }.map(\.name))
        let records = work.chats.filter { $0.workspaceID == chatWorkspaceID }.sorted { ($0.createdMs, $0.chatID) < ($1.createdMs, $1.chatID) }
        let chatHost = DockChatHost(chats: records.map { ($0.chatID, $0.title) }, style: style)
        let chats = chatHost.panels
        let changes = panel(
            "changes", "Changes", aside: "\(review.diff.files.count)",
            lines: review.diff.files.map { file in
                let path = file.path.split(separator: "/")
                return "\(path.last ?? "")  \(path.dropLast().joined(separator: "/"))  +\(file.added) −\(file.removed)"
            })
        let files = panel("files", "Files", lines: review.listing.items.map(\.path))
        let pullRequest = review.git.pullRequest
        let checks = panel(
            "checks", "Checks", aside: "\(pullRequest.checksPassed)/\(pullRequest.checks.count)",
            lines: pullRequest.checks.map { "\($0.name)  \($0.state)" })
        let search = panel("search", "Search", lines: ["Search the files of \(workspace?.name ?? chatWorkspaceID)."])
        let terminals = dockTerminals.map { id, title, host in
            panel(
                "term:\(id)", title, aside: hosts[host], monospaced: true,
                lines: (terminalLines[id] ?? "").replacing(/\u{1B}\[[0-9;]*m/, with: "").components(separatedBy: "\r\n"))
        }

        let tools = [changes, files, checks, search]
        let layout = DockLayout.standard(left: [workspaces.id], middle: chats.map(\.id), right: tools.map(\.id), bottom: terminals.map(\.id))
        let window = DockWindowController(
            title: workspace?.name ?? chatWorkspaceID, branch: workspace?.branch ?? "", workspaceID: chatWorkspaceID,
            panels: [workspaces] + chats + tools + terminals, layout: layout, style: style)
        // Made after the window, whose theme is then in front: the chat's
        // views take its colors from the start.
        let chat = dockChat(on: chatHost, hosts: chips, work: work, states: states)
        window.chat = chat
        chatHost.join(window.dock, chat: chat)
        return window
    }

    /// The controller of the sample chats, joined as `chatWindow` joins it,
    /// with no host to send its commands to, and the dock as its window.
    @MainActor
    private static func dockChat(on host: DockChatHost, hosts chips: [HostChip], work: WorkState, states: [String: ChatState]) -> ChatController {
        let hosts = chips.map { WorkHost(chip: $0, work: $0.id == workHostID ? work : WorkState()) }
        let selection = work.workspaces.first { $0.workspaceID == chatWorkspaceID }.map { workspace in
            WorkSelection(hostID: workHostID, workspace: workspace, project: work.projects.first { $0.projectID == workspace.projectID })
        }
        let chat = ChatController(shell: host, defaults: nil)
        chat.selection = { selection }
        chat.hosts = { hosts }
        chat.sampleState = { states[$0] }
        chat.notice = { text in NSLog("Pitwall: %@", text) }
        chat.changed = { [weak chat] in
            chat?.follow()
            chat?.render()
        }
        // The times of the reference picture, on every Mac (as `chatWindow`).
        chat.now = { Date(timeIntervalSince1970: 1_794_493_380) }
        chat.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        chat.locale = Locale(identifier: "en_US_POSIX")
        chat.setAgentStatuses(AgentSamples.statuses, ofHost: workHostID)
        return chat
    }
}

/// The placeholder of a panel: its title and a few lines, in the theme in
/// front. A terminal shows only its lines, in the monospaced face.
@MainActor
final class DockPlaceholderView: NSView {
    private let title: String
    private let lines: [String]
    private let monospaced: Bool
    private let style: StyleModel

    init(title: String, lines: [String], monospaced: Bool, style: StyleModel) {
        self.title = title
        self.lines = lines
        self.monospaced = monospaced
        self.style = style
        super.init(frame: .zero)
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    @objc private func styleChanged(_ note: Notification) {
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let tokens = style.tokens
        let inset = DockMetrics.contentInset
        let room = bounds.insetBy(dx: inset, dy: inset)
        guard room.width > 0, room.height > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        room.clip()
        var y = room.minY
        if !monospaced {
            let heading = NSAttributedString(
                string: title, attributes: [.font: tokens.displayFont(DockMetrics.contentTitle), .foregroundColor: tokens.text.color()])
            heading.draw(at: CGPoint(x: room.minX, y: y))
            y += DockMetrics.contentLeading + DockMetrics.contentTitleGap
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let font = monospaced ? tokens.monoFont(DockMetrics.monoTabFont) : tokens.font(DockMetrics.contentText)
        let color = (monospaced ? tokens.text : tokens.soft).color()
        // A terminal shows its last lines, its prompt at the foot, as one scrolled to its end.
        let fits = max(0, Int((room.maxY - y) / DockMetrics.contentLeading))
        let shown = monospaced ? Array(lines.suffix(fits)) : lines
        for line in shown where y < room.maxY {
            NSAttributedString(string: line, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
                .draw(with: CGRect(x: room.minX, y: y, width: room.width, height: DockMetrics.contentLeading), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            y += DockMetrics.contentLeading
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}
