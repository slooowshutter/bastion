import AppKit
import PitwallKit

// Card A905. The sample window of Graphite Dock (v11): the workspace
// "Standings tie-break" of the fixture, each panel an empty tab with its
// title and a few lines of the fixture, until the real panels move in
// (docs/SWIFT-PORT.md step 4). Card A907: the chats are the real chat.
// Card A908: Changes, Files and Checks are the real review, and a file it
// opens is a tab with the chats. Card A910: Workspaces is the real list of
// workspaces, and the terminals are real terminals. Search waits.

extension Fixture {
    /// The two terminals of the Terminal drawer of design 15 (`chatWindow`):
    /// their id, title and host.
    static let dockTerminals = [("t-tests", "tests", "home"), ("t-zsh", "zsh", "this")]

    /// The dock window of the fixture, in the theme in front of `style`: the
    /// workspaces, the chats of the workspace "Standings tie-break", Changes,
    /// Files, Checks and Search, and the two terminals with their host's name
    /// from `fixture.json`, in the default layout of `DockLayout.standard`.
    /// The chats are the real chat of design 15's sample (card A907), with
    /// "Tie-break rule" and its approval card in front. Changes, Files and
    /// Checks are the real review of design 15's sample (card A908).
    /// Workspaces is the real list of design 15's eleven workspaces, with
    /// "Standings tie-break" selected, and each terminal is a real terminal
    /// with design 15's lines (card A910). It reads and saves no layout
    /// until `keepLayout(in:)`.
    @MainActor
    public static func dockWindow(style: StyleModel) throws -> DockWindowController {
        let chips = try shellModel().hosts
        let hosts = Dictionary(chips.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let sample = chatWorkState()
        let states = chatStates()
        let workspace = sample.workspaces.first { $0.workspaceID == chatWorkspaceID }

        let workShell = DockWorkShell()
        let records = sample.chats.filter { $0.workspaceID == chatWorkspaceID }.sorted { ($0.createdMs, $0.chatID) < ($1.createdMs, $1.chatID) }
        let chatHost = DockChatHost(chats: records.map { ($0.chatID, $0.title) }, style: style)
        let chats = chatHost.panels
        // Changes, Files and Checks; their counts come with the review's first render.
        let reviewHost = DockReviewHost(style: style)
        let search = DockPanel(
            id: "search", title: "Search",
            view: DockPlaceholderView(title: "Search", lines: ["Search the files of \(workspace?.name ?? chatWorkspaceID)."], style: style))
        let terminals = dockTerminals.map { id, title, host in
            DockPanel(
                id: "term:\(id)", title: title, aside: hosts[host], monospaced: true,
                view: DockTerminalView(feed: Data((terminalLines[id] ?? "").utf8), style: style))
        }

        let tools = reviewHost.panels + [search]
        let layout = DockLayout.standard(left: [workShell.panel.id], middle: chats.map(\.id), right: tools.map(\.id), bottom: terminals.map(\.id))
        let window = DockWindowController(
            title: workspace?.name ?? chatWorkspaceID, branch: workspace?.branch ?? "", workspaceID: chatWorkspaceID,
            panels: [workShell.panel] + chats + tools + terminals, layout: layout, style: style)
        // Made after the window, whose theme is then in front: the views of
        // the work, the chat and the review take its colors from the start.
        let workHosts = chips.map { WorkHost(chip: $0, work: $0.id == workHostID ? sample : WorkState()) }
        let work = WorkController(shell: workShell)
        work.hosts = { workHosts }
        work.notice = { text in NSLog("Pitwall: %@", text) }
        window.work = work
        window.workShell = workShell
        workShell.join(window.dock, root: window.root, work: work)
        work.show(workspaceID: chatWorkspaceID, onHost: workHostID)
        // The chats, the review and the terminals stay those of this workspace.
        let selection = workspace.map { workspace in
            WorkSelection(hostID: workHostID, workspace: workspace, project: sample.projects.first { $0.projectID == workspace.projectID })
        }
        let chat = dockChat(on: chatHost, hosts: workHosts, selection: selection, states: states)
        window.chat = chat
        chatHost.join(window.dock, chat: chat)
        let review = dockReview(on: reviewHost, hosts: workHosts, selection: selection, chat: chat, work: work)
        review.showWorkspaces = { [weak dock = window.dock] in dock?.change { $0.add(DockWorkShell.panelID) } }
        reviewHost.home = { [weak chatHost] in chatHost?.home }
        window.review = review
        window.reviewHost = reviewHost
        reviewHost.join(window.dock, root: window.root, review: review)
        return window
    }

    /// The controller of the sample chats, joined as `chatWindow` joins it,
    /// with no host to send its commands to, and the dock as its window.
    @MainActor
    private static func dockChat(on host: DockChatHost, hosts: [WorkHost], selection: WorkSelection?, states: [String: ChatState]) -> ChatController {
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

    /// The review of design 15's sample (card A908), joined to the chat and
    /// to the work as `chatWindow` joins them, with the dock as its window: a
    /// file that the chat or the review opens is a tab with the chats.
    @MainActor
    private static func dockReview(
        on host: DockReviewHost, hosts: [WorkHost], selection: WorkSelection?, chat: ChatController, work: WorkController
    ) -> ReviewController {
        let review = ReviewController(shell: host)
        review.sample = reviewSample()
        review.selection = { selection }
        review.hosts = { hosts }
        review.changed = { [weak review] in
            review?.follow()
            review?.render()
        }
        review.notice = { [weak chat] text in
            NSLog("Pitwall: %@", text)
            chat?.showNotice(text)
        }
        review.chatTitles = { [weak chat] in
            guard let chat, let selection else { return [] }
            return chat.chats(ofWorkspace: selection.workspace.workspaceID, onHost: selection.hostID)
                .sorted { ($0.createdMs, $0.chatID) > ($1.createdMs, $1.chatID) }.map(\.title)
        }
        review.sendPrompt = { [weak chat] text, selection in
            _ = await chat?.sendPrompt(text, inWorkspace: selection.workspace.workspaceID, onHost: selection.hostID)
        }
        review.openDrawer = { [weak host] kind in host?.show(kind) }
        review.retryWorkspace = { [weak work] workspaceID in work?.send(WorkspaceBarAction.retry(workspaceID: workspaceID)) }
        review.openOrganizationSettings = { [weak work] organizationID in
            work?.send(WorkspaceListAction.organizationSettings(organizationID: organizationID))
        }
        review.otherSheetIsOpen = { [weak chat, weak work] in chat?.hasSheet == true || work?.sheet != nil }
        chat.otherSheetIsOpen = { [weak review, weak work] in review?.hasSheet == true || work?.sheet != nil }
        chat.openFile = { [weak host] path in host?.open(path) }
        chat.showFolder = { [weak review] path in review?.showFolder(path) }
        chat.turnEdited = { [weak review] hostID, workspaceID in review?.turnEdited(hostID: hostID, workspaceID: workspaceID) }
        return review
    }
}

/// The placeholder of a panel (Search, until it has a view): its title and
/// a few lines, in the theme in front.
@MainActor
final class DockPlaceholderView: NSView {
    private let title: String
    private let lines: [String]
    private let style: StyleModel

    init(title: String, lines: [String], style: StyleModel) {
        self.title = title
        self.lines = lines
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
        let heading = NSAttributedString(
            string: title, attributes: [.font: tokens.displayFont(DockMetrics.contentTitle), .foregroundColor: tokens.text.color()])
        heading.draw(at: CGPoint(x: room.minX, y: y))
        y += DockMetrics.contentLeading + DockMetrics.contentTitleGap
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: tokens.font(DockMetrics.contentText), .foregroundColor: tokens.soft.color(), .paragraphStyle: paragraph,
        ]
        for line in lines where y < room.maxY {
            NSAttributedString(string: line, attributes: attributes)
                .draw(with: CGRect(x: room.minX, y: y, width: room.width, height: DockMetrics.contentLeading), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            y += DockMetrics.contentLeading
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}
