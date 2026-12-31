import AppKit
import BastionKit
import class SwiftUI.NSHostingView

// Card A23 (lead). The views that join the chat views to the window: the
// pane of the middle (the list of card A19 over the composer of card A21,
// with a notice line between them), the chat tabs of card A22 with the
// field that renames one, and the question before a restore. Every size,
// font and color is in `Theme`.

/// The identifiers of the views that this card adds, for tests.
public enum ChatShellID {
    /// The pane of the middle: the list and the composer.
    public static let pane = "chatPane"
    /// The line with the last error of a chat command, above the composer.
    public static let notice = "chatPane.notice"
    /// The "x" of that line.
    public static let noticeClose = "chatPane.notice.close"
    /// Card A1704b. The button "Connect again" of the line of a machine that does not answer.
    public static let noticeConnectAgain = "chatPane.notice.connectAgain"
    /// The chat tabs with their rename field, in the center of the header.
    public static let header = "chatTabs"
    /// The field over a tab that renames its chat.
    public static let rename = "chatTabs.rename"
    /// The question before a restore, and its two buttons.
    public static let restoreText = "restore.text"
    public static let restoreCancel = "restore.cancel"
    public static let restoreConfirm = "restore.confirm"
    /// The head of a nested chat: "Started by <title of the parent>", a
    /// button that opens the parent (CONTRACTS-4.md 11.6).
    public static let parent = "chatPane.parent"
}

/// What the head of a nested chat names.
struct ParentLink: Equatable {
    /// The title of the parent. `nil`: the parent is not in the list.
    var title: String?
    /// The parent chat, for the link.
    var chatID: String
}

/// The head of a nested chat. A button with no border, so a test and
/// VoiceOver can click it; with no parent in the list it is not enabled.
@MainActor
private final class ParentLinkButton: NSButton {
    var onClick: (@MainActor () -> Void)?

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(ChatShellID.parent)
        isBordered = false
        bezelStyle = .regularSquare
        setButtonType(.momentaryChange)
        focusRingType = .none
        imagePosition = .imageTrailing
        alignment = .left
        lineBreakMode = .byTruncatingTail
        contentTintColor = Theme.Color.soft
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("ParentLinkButton is made in code") }

    @objc private func fire() { onClick?() }
}

/// Card A1704b (CONTRACTS-17.md 4.3 rule 3). The notice of a machine that
/// does not answer (`AppModel.warnWhenUnreachable`), whose line has the
/// button "Connect again": above the composer of the chat in front, or at
/// the top of the Workspaces list when no chat was in front.
struct UnansweredNotice: Equatable {
    /// The machine, as the item "Connect again" of its host chip's menu names it.
    var hostID: String
    /// "<machine> does not answer (<cause>). Check that Tailscale is connected on both Macs."
    var text: String
    /// A connection attempt to the machine runs: the button says
    /// "Connecting…" and takes no click ("Connect again" would do nothing
    /// then); it says "Connect again" again when the attempt ends.
    var connecting = false
}

/// Card A1704b. The button of an `UnansweredNotice`, as the second button
/// under a notice of the chat (`Theme.Chat.noticeButton…`): "Connect again"
/// in `text` on `raised`, on `hover` under the pointer; "Connecting…" in
/// `mute`, off.
@MainActor
final class ConnectAgainButton: ShellButton {
    static let title = "Connect again"
    static let connectingTitle = "Connecting…"
    private let titleFont = Theme.Font.ui(Theme.Chat.noticeButtonSize, .medium)
    private var pointed = false

    /// A connection attempt runs: "Connecting…", off.
    var connecting = false {
        didSet { if connecting != oldValue { applyColors() } }
    }

    init(id: String) {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(id)
        layer?.cornerRadius = Theme.Chat.noticeButtonRadius
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("ConnectAgainButton is made in code") }

    /// As wide as its longer title and its padding: never cut, and the same
    /// in both states, so the text beside it does not wrap again at each
    /// attempt.
    var measuredWidth: CGFloat {
        let widest = [Self.title, Self.connectingTitle].map { shellTextSize($0, font: titleFont).width }.max() ?? 0
        return widest + 2 * Theme.Chat.noticeButtonPaddingX
    }

    /// Its title and the colors of `Theme.Color`, again: after a change of
    /// the attempt, of the pointer, or of the theme.
    func applyColors() {
        let title = connecting ? Self.connectingTitle : Self.title
        isEnabled = !connecting
        layer?.backgroundColor = (pointed && !connecting ? Theme.Color.hover : Theme.Color.raised).cgColor
        attributedTitle = NSAttributedString(
            string: title, attributes: [.font: titleFont, .foregroundColor: connecting ? Theme.Color.mute : Theme.Color.text])
        setAccessibilityLabel(title)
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

/// The middle pane of a workspace that shows a chat: the list from the top
/// down to the composer, and the composer at the bottom.
@MainActor
final class ChatPaneView: FlippedView {
    /// The list of the chat on the screen. A new chat gets a new list, so
    /// it starts at its end.
    private(set) var list = ChatListView()
    private var chiefWorkBar: NSHostingView<MacChiefWorkBar>?

    func showChiefWork(_ bar: MacChiefWorkBar?) {
        if let bar, let chiefWorkBar {
            chiefWorkBar.rootView = bar
            return
        }
        guard bar != nil || chiefWorkBar != nil else { return }
        chiefWorkBar?.removeFromSuperview()
        chiefWorkBar = bar.map { NSHostingView(rootView: $0) }
        if let chiefWorkBar { addSubview(chiefWorkBar) }
        needsLayout = true
    }
    let composer = ComposerView(model: ComposerModel())
    var refreshPage: (() -> Void)?
    private var page: ChatPageSummary?
    private var pageHeading: NSHostingView<ChatPageHeading>?
    private var openPage: ((ChatPageSummary, DrawerKind) -> Void)?
    private var wantsFacts = false
    private var wantsFiles = false
    private var currentPage: ((ChatPageSummary) -> Bool)?

    @objc private func pageLayoutChanged() { refreshPage?() }

    func setPage(_ next: ChatPageSummary?, isCurrent: ((ChatPageSummary) -> Bool)? = nil,
                 open: ((ChatPageSummary, DrawerKind) -> Void)? = nil) {
        currentPage = isCurrent
        openPage = open
        guard page != next else { return }
        if next?.chat != page?.chat { wantsFacts = false }
        if next?.chat != page?.chat || next?.review?.preview != page?.review?.preview { wantsFiles = false }
        page = next
        if next == nil {
            pageHeading?.removeFromSuperview()
            pageHeading = nil
        }
        needsLayout = true
    }

    private func placePage(left: CGFloat, width: CGFloat, top: CGFloat, bottom: CGFloat) -> CGFloat {
        guard let page else { return top }
        let start = top + Theme.Stage.lineGap
        let room = bottom - start - Theme.Chat.approvalButtonHeight - Theme.Chat.approvalTitleHeight
        let height = ChatPageHeading.height(page, expanded: false)
        guard !list.isHidden, room >= height, width >= NotionMetrics.factsLabel + NotionMetrics.factsGap + Theme.Chat.toolVerbWidth else {
            wantsFiles = false
            pageHeading?.isHidden = true
            return top
        }
        let full = ChatPageHeading.height(page, expanded: true)
        let fits = room >= full
        let expanded = fits && wantsFacts
        var previewHeight: CGFloat = 0
        if expanded, let preview = page.review?.preview {
            let rows = CGFloat(preview.files.count + preview.notes.count) * Theme.Review.changeRowHeight
            let space = (room - full - NotionMetrics.factsRowGap) * Theme.Review.changeListMaxShare
            if space >= Theme.Review.changeRowHeight { previewHeight = min(rows, space.rounded(.down)) }
        }
        if previewHeight == 0 { wantsFiles = false }
        let showingFiles = wantsFiles
        let extra = showingFiles ? previewHeight + NotionMetrics.factsRowGap : 0
        let frame = NSRect(x: left, y: start, width: width, height: expanded ? full + extra : height)
        let heading = ChatPageHeading(page: page, tokens: Theme.style, expanded: expanded, canExpand: fits,
                                      previewHeight: previewHeight, showingFiles: showingFiles) { [weak self] in
            guard let self, self.page == page, self.pageHeading?.isHidden == false else { return }
            self.wantsFacts.toggle()
            self.wantsFiles = false
            self.needsLayout = true
        } toggleFiles: { [weak self] in
            guard let self, self.page == page, self.wantsFacts, self.wantsFiles == showingFiles,
                  let host = self.pageHeading, !host.isHidden, host.rootView.previewHeight > 0,
                  self.currentPage?(page) != false else { return }
            self.wantsFiles.toggle()
            self.needsLayout = true
        } open: { [weak self] drawer in
            guard let self, self.page == page, self.wantsFacts, self.wantsFiles == showingFiles,
                  self.pageHeading?.isHidden == false, self.pageHeading?.rootView.expanded == true,
                  self.currentPage?(page) != false else { return }
            self.openPage?(page, drawer)
        }
        if let pageHeading {
            let old = pageHeading.rootView
            if old.page != page || old.expanded != expanded || old.canExpand != fits || old.tokens != Theme.style
                || old.previewHeight != previewHeight || old.showingFiles != showingFiles {
                pageHeading.rootView = heading
            }
            pageHeading.isHidden = false
        } else {
            let host = NSHostingView(rootView: heading)
            host.sizingOptions = []
            host.identifier = NSUserInterfaceItemIdentifier("chat.page")
            addSubview(host)
            pageHeading = host
        }
        pageHeading?.frame = frame
        return frame.maxY
    }

    /// A file was dropped on the pane.
    var onDrop: (@MainActor ([URL]) -> Void)?
    var onCloseNotice: (@MainActor () -> Void)?

    private let noticeField = shellLabel("", font: Theme.Font.ui(Theme.Chat.noticeSize), color: Theme.Color.del)
    private let parentButton = ParentLinkButton()

    /// The head of a nested chat: "Started by <title>", or "Started by
    /// another chat" with no link when the parent is not in the list.
    /// `nil`: a chat of the owner, with no head.
    var parent: ParentLink? {
        didSet {
            guard parent != oldValue else { return }
            if let parent {
                let known = parent.title != nil
                let title = parent.title.map { $0.isEmpty ? "New chat" : $0 } ?? "another chat"
                let text = "Started by \(title)"
                parentButton.attributedTitle = parentTitle(text)
                parentButton.image =
                    known
                    ? NSImage(systemSymbolName: "arrow.up.left", accessibilityDescription: nil)?
                        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Theme.Chat.approvalDetailSize, weight: .regular)) : nil
                parentButton.isEnabled = known
                parentButton.toolTip = text
                if parentButton.superview == nil { addSubview(parentButton) }
            } else {
                parentButton.removeFromSuperview()
            }
            needsLayout = true
        }
    }

    private func parentTitle(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: Theme.Font.ui(Theme.Chat.approvalDetailSize), .foregroundColor: Theme.Color.soft])
    }

    // MARK: The stage (card A1711)

    /// Card A1711 (CONTRACTS-17.md 9.2). The progress of the chat's
    /// workspace (`WorkspaceStages.progress`): one line at the top of the
    /// pane, "In review · 3 left · next: you test /signup", whose click
    /// opens the rows of "left before merge". `nil`: no line, as before the
    /// workspace's first progress, or for one that is archived.
    var progress: BNWorkspaceProgress? {
        didSet {
            guard progress != oldValue else { return }
            showStage()
        }
    }
    /// The clock of the amber of an Idle workspace. A test gives its own.
    var now: @MainActor () -> Date = { Date() }
    /// Opens the link of a row of the popover.
    var openLink: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    let stageLine = StageLineButton()
    private let stageFade = StageFadeView()
    /// The rows under the line, while they are open.
    private(set) var stagePopover: StagePopover?
    /// The moment the line turns amber (an Idle workspace), when it is shown again.
    private(set) var stageLateAt: Date?
    private var stageTimer: Timer?

    /// The line of `progress`, or none; open rows follow it, and close with
    /// it or when the pane shows another workspace.
    private func showStage() {
        stageTimer?.invalidate()
        stageTimer = nil
        stageLateAt = nil
        guard let progress, !WorkspaceStages.line(progress).isEmpty else {
            closeStagePopover(animated: false)
            stageLine.removeFromSuperview()
            stageFade.removeFromSuperview()
            needsLayout = true
            return
        }
        let moment = now()
        stageLine.show(progress, now: moment)
        if stageLine.superview == nil {
            addSubview(stageLine)
            addSubview(stageFade, positioned: .above, relativeTo: list)
        }
        if let stagePopover {
            if stagePopover.card.progress.workspaceID == progress.workspaceID {
                stagePopover.update(progress, now: moment)
            } else {
                closeStagePopover(animated: false)
            }
        }
        stageLateAt = WorkspaceStages.lateAt(progress, now: moment)
        if let stageLateAt {
            let timer = Timer(fire: stageLateAt, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.showStage() }
            }
            RunLoop.main.add(timer, forMode: .common)
            stageTimer = timer
        }
        needsLayout = true
    }

    /// A click on the line: its rows open under it, or close.
    func toggleStagePopover(animated: Bool = true) {
        if stagePopover != nil {
            closeStagePopover(animated: animated)
            return
        }
        guard let progress, stageLine.superview != nil else { return }
        // Over the whole window, as a menu of the status bar; with no window (a test), over the pane's top view.
        var root: NSView = self
        while let parent = root.superview { root = parent }
        let open = StagePopover(anchor: stageLine, progress: progress, now: now()) { [weak self] url in self?.openLink(url) }
        open.onClose = { [weak self, weak open] in
            guard let self, self.stagePopover === open else { return }
            self.stagePopover = nil
            self.stageLine.isOpen = false
        }
        stagePopover = open
        stageLine.isOpen = true
        layoutSubtreeIfNeeded()
        open.show(in: window?.contentView ?? root, animated: animated)
    }

    func closeStagePopover(animated: Bool = true) {
        stagePopover?.close(animated: animated)
        stagePopover = nil
        stageLine.isOpen = false
    }

    /// A pane that leaves its window takes its rows with it.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow !== window {
            closeStagePopover(animated: false)
            closeLevelMenu(animated: false)
        }
    }

    // MARK: Chief (card A3002)

    /// The strip above the message box (`ChiefStrip.swift`): in the pane
    /// only while it has a row, so it takes no room with none.
    let chiefStrip = ChiefStripView()
    /// The height of the strip at the last layout: a strip that grows or
    /// shrinks under the pointer never moves the list there.
    private var laidStripHeight: CGFloat = 0

    /// The rows of the strip, from the top down.
    var chiefRows: [ChiefStripRow] {
        get { chiefStrip.rows }
        set {
            guard newValue != chiefStrip.rows else { return }
            chiefStrip.rows = newValue
            if newValue.isEmpty {
                chiefStrip.removeFromSuperview()
            } else if chiefStrip.superview == nil {
                addSubview(chiefStrip, positioned: .below, relativeTo: composer)
            }
            needsLayout = true
        }
    }

    /// The level chip on the stage's row (`LevelChip.swift`). `nil`: no
    /// chip, as in Chief's own workspace, a plain folder, or on a host that
    /// knows no level.
    var level: LevelChipModel? {
        didSet {
            guard level != oldValue else { return }
            if let level {
                levelChip.show(level)
                if levelChip.superview == nil { addSubview(levelChip) }
                // A level that changed under an open menu, or a pick on its way: the menu goes.
                if level.level != oldValue?.level || level.sending { closeLevelMenu(animated: false) }
            } else {
                closeLevelMenu(animated: false)
                levelChip.removeFromSuperview()
            }
            needsLayout = true
        }
    }
    let levelChip = LevelChipButton()
    /// The menu of the chip, while it is open.
    private(set) var levelMenu: LevelMenu?
    /// A level picked in the menu.
    var onPickLevel: (@MainActor (BNWorkspaceLevel) -> Void)?

    /// A click on the chip: its menu opens under it, or closes.
    func toggleLevelMenu(animated: Bool = true) {
        if levelMenu != nil {
            closeLevelMenu(animated: animated)
            return
        }
        guard let level, !level.sending, levelChip.superview != nil else { return }
        closeStagePopover(animated: false)
        // Over the whole window, as the stage's rows; with no window (a test), over the pane's top view.
        var root: NSView = self
        while let parent = root.superview { root = parent }
        let open = LevelMenu(anchor: levelChip, level: level.level) { [weak self] picked in self?.onPickLevel?(picked) }
        open.onClose = { [weak self, weak open] in
            guard let self, self.levelMenu === open else { return }
            self.levelMenu = nil
            self.levelChip.isOpen = false
        }
        levelMenu = open
        levelChip.isOpen = true
        layoutSubtreeIfNeeded()
        open.show(in: window?.contentView ?? root, animated: animated)
    }

    func closeLevelMenu(animated: Bool = true) {
        levelMenu?.close(animated: animated)
        levelMenu = nil
        levelChip.isOpen = false
    }

    /// True when the pointer is over the list, in a window on the screen.
    private var pointerIsOverList: Bool {
        guard let window, window.isVisible else { return false }
        let point = list.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return list.bounds.contains(point)
    }

    /// A click on the head of a nested chat: the parent chat to open.
    var onOpenParent: (@MainActor (String) -> Void)?
    /// Card A924. A press of the mouse in the pane, on its list or on any
    /// view that passes the press on: its chat is the chat in front.
    var onPress: (@MainActor () -> Void)?
    private let noticeClose = IconButton(frame: .zero)

    /// Card A35: the line of a chat that waits at a limit of its account
    /// (`LIMIT_WAIT`), above the composer and the notice. `nil`: none.
    private(set) var limitView: LimitWaitView?
    var onLimitAction: (@MainActor (LimitWaitAction) -> Void)?

    var limit: LimitWaitModel? {
        didSet {
            guard limit != oldValue else { return }
            if let limit {
                if let limitView {
                    limitView.model = limit
                } else {
                    let view = LimitWaitView(model: limit)
                    view.onAction = { [weak self] action in self?.onLimitAction?(action) }
                    addSubview(view)
                    limitView = view
                }
            } else {
                limitView?.removeFromSuperview()
                limitView = nil
            }
            needsLayout = true
        }
    }

    /// The last error of a chat command. `nil`: no line.
    var notice: String? {
        didSet {
            guard notice != oldValue else { return }
            noticeField.stringValue = notice ?? ""
            noticeField.toolTip = notice
            showNoticeParts()
        }
    }

    /// Card A1704b. The line is the notice of a machine that does not
    /// answer: it has the button "Connect again" ("Connecting…" while an
    /// attempt runs), and its text wraps, so what to check shows. `nil`: no
    /// button.
    var connectAgain: UnansweredNotice? {
        didSet {
            guard connectAgain != oldValue else { return }
            connectButton.connecting = connectAgain?.connecting ?? false
            showNoticeParts()
        }
    }
    /// A click on "Connect again": the machine of the line.
    var onConnectAgain: (@MainActor (String) -> Void)?
    private let connectButton = ConnectAgainButton(id: ChatShellID.noticeConnectAgain)

    /// The parts of the line that show: its text and its "x" with a notice,
    /// and the button with the notice of a machine that does not answer.
    /// Another notice keeps one line, cut at its end.
    private func showNoticeParts() {
        let button = notice != nil && connectAgain != nil
        noticeField.isHidden = notice == nil
        noticeClose.isHidden = notice == nil
        connectButton.isHidden = !button
        noticeField.maximumNumberOfLines = button ? 0 : 1
        noticeField.lineBreakMode = button ? .byWordWrapping : .byTruncatingTail
        needsLayout = true
    }

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(ChatShellID.pane)
        NotificationCenter.default.addObserver(self, selector: #selector(pageLayoutChanged), name: AppearanceSettings.layoutDidChange, object: nil)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.bg.cgColor
        addSubview(list)
        addSubview(composer)

        noticeField.identifier = NSUserInterfaceItemIdentifier(ChatShellID.notice)
        noticeField.isHidden = true
        addSubview(noticeField)
        noticeClose.identifier = NSUserInterfaceItemIdentifier(ChatShellID.noticeClose)
        noticeClose.toolTip = "Hide this message"
        noticeClose.configure(symbol: "xmark", size: Theme.Chat.queueCancelIcon, color: Theme.Color.mute)
        noticeClose.onClick = { [weak self] in self?.onCloseNotice?() }
        noticeClose.isHidden = true
        addSubview(noticeClose)
        connectButton.onClick = { [weak self] in
            guard let self, let hostID = self.connectAgain?.hostID else { return }
            self.onConnectAgain?(hostID)
        }
        connectButton.isHidden = true
        addSubview(connectButton)
        parentButton.onClick = { [weak self] in
            guard let self, let parent = self.parent, parent.title != nil else { return }
            self.onOpenParent?(parent.chatID)
        }
        stageLine.onClick = { [weak self] in
            self?.closeLevelMenu(animated: false)
            self?.toggleStagePopover()
        }
        levelChip.onClick = { [weak self] in self?.toggleLevelMenu() }

        registerForDraggedTypes([.fileURL])
        list.onPress = { [weak self] in self?.onPress?() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ChatPaneView is made in code")
    }

    /// Card A907. The colors of `Theme.Color` again, after a change of the
    /// theme: the pane, its lines, the list with its rows, and the composer.
    func applyColors() {
        layer?.backgroundColor = Theme.Color.bg.cgColor
        noticeField.textColor = Theme.Color.del
        noticeClose.configure(symbol: "xmark", size: Theme.Chat.queueCancelIcon, color: Theme.Color.mute)
        connectButton.applyColors()
        parentButton.contentTintColor = Theme.Color.soft
        parentButton.attributedTitle = parentTitle(parentButton.attributedTitle.string)
        stageLine.applyColors()
        stageFade.applyColors()
        stagePopover?.applyColors()
        levelChip.applyColors()
        levelMenu?.applyColors()
        chiefStrip.applyColors()
        limitView?.applyColors()
        composer.applyColors()
        list.applyColors()
        if page != nil { needsLayout = true }
        applyOffScreen()
    }

    /// A new, empty list for another chat. The owner sets its actions.
    func replaceList() {
        list.removeFromSuperview()
        list = ChatListView()
        list.onPress = { [weak self] in self?.onPress?() }
        addSubview(list, positioned: .below, relativeTo: composer)
        needsLayout = true
    }

    /// The text view of the composer.
    var composerText: NSTextView? {
        func find(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.identifier?.rawValue == ComposerID.text { return text }
            for child in view.subviews {
                if let hit = find(child) { return hit }
            }
            return nil
        }
        return find(composer)
    }

    /// A drop of files on the text of the composer attaches them, as a drop
    /// anywhere else on the pane does. The text view would write their
    /// paths into the prompt, so it does not take drops.
    func routeDropsToThePane() {
        composerText?.unregisterDraggedTypes()
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let composerHeight = min(composer.preferredHeight, bounds.height)
        let room = bounds.height - composerHeight
        composer.frame = NSRect(x: 0, y: list.isHidden ? (room / 2).rounded() : room, width: width, height: composerHeight)

        var listBottom = composer.frame.minY
        // Card A3002. The strip right above the message box (and the prompts that wait), growing upward from it.
        var stripHeight: CGFloat = 0
        if chiefStrip.superview != nil {
            let boxWidth = min(width - 2 * Theme.Chat.composerSidePadding, Theme.Chat.composerMaxWidth)
            stripHeight = chiefStrip.preferredHeight
            let top = composer.frame.minY - (composer.model.queue.isEmpty ? Theme.ChiefChat.bottom : Theme.Chat.queueGap) - stripHeight
            let frame = NSRect(x: ((width - boxWidth) / 2).rounded(), y: top, width: boxWidth, height: stripHeight)
            if chiefStrip.frame != frame {
                chiefStrip.frame = frame
                chiefStrip.layoutSubtreeIfNeeded()
                chiefStrip.scrollToBottom()
            }
            listBottom = top
        }
        let stripMoved = stripHeight != laidStripHeight
        laidStripHeight = stripHeight
        if notice != nil {
            // As wide as the box of the composer, and on the line of its text.
            let boxWidth = min(width - 2 * Theme.Chat.composerSidePadding, Theme.Chat.composerMaxWidth)
            let left = ((width - boxWidth) / 2).rounded() + Theme.Chat.composerPaddingX
            let right = ((width + boxWidth) / 2).rounded() - Theme.Chat.composerPaddingX
            let closeSide: CGFloat = 20
            if connectAgain != nil {
                // Card A1704b. The text wraps in the room before the button
                // and the "x", which stand in the middle of its lines.
                let gap = Theme.Chat.noticeButtonGap
                let buttonWidth = connectButton.measuredWidth
                let room = max(0, right - closeSide - gap - buttonWidth - gap - left)
                let textWidth = min(fittedSize(noticeField).width, room)
                let textHeight = ceil(noticeField.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: textWidth, height: 10_000)).height ?? 0)
                let lineHeight = max(Theme.Chat.noticeLineHeight, Theme.Chat.noticeButtonHeight, textHeight)
                let top = listBottom - Theme.Chat.queueBottom - lineHeight
                noticeField.frame = NSRect(x: left, y: top + ((lineHeight - textHeight) / 2).rounded(), width: textWidth, height: textHeight)
                connectButton.frame = NSRect(
                    x: noticeField.frame.maxX + gap, y: top + ((lineHeight - Theme.Chat.noticeButtonHeight) / 2).rounded(), width: buttonWidth,
                    height: Theme.Chat.noticeButtonHeight)
                noticeClose.frame = NSRect(
                    x: connectButton.frame.maxX + gap, y: top + ((lineHeight - closeSide) / 2).rounded(), width: closeSide, height: closeSide)
                listBottom = top - Theme.Chat.queueBottom
            } else {
                let lineHeight = Theme.Chat.noticeLineHeight
                let top = listBottom - Theme.Chat.queueBottom - lineHeight
                let size = fittedSize(noticeField)
                noticeField.frame = NSRect(
                    x: left, y: top + ((lineHeight - size.height) / 2).rounded(), width: max(0, min(size.width, right - closeSide - 8 - left)),
                    height: size.height)
                noticeClose.frame = NSRect(x: noticeField.frame.maxX + 8, y: top, width: closeSide, height: closeSide)
                listBottom = top - Theme.Chat.queueBottom
            }
        }
        if let limitView {
            // As wide as the box of the composer.
            let boxWidth = min(width - 2 * Theme.Chat.composerSidePadding, Theme.Chat.composerMaxWidth)
            let left = ((width - boxWidth) / 2).rounded()
            limitView.frame = NSRect(x: left, y: 0, width: boxWidth, height: 0)
            let height = limitView.preferredHeight
            limitView.frame = NSRect(x: left, y: listBottom - Theme.Chat.queueBottom - height, width: boxWidth, height: height)
            listBottom = limitView.frame.minY - Theme.Chat.queueBottom
        }
        var listTop: CGFloat = 0
        // In the column of the list, above its first row.
        let column = min(Theme.Chat.columnWidth, width)
        let left = ((width - column) / 2).rounded() + Theme.Chat.sidePadding
        let inner = max(0, column - 2 * Theme.Chat.sidePadding)
        let rowTop = Theme.Chat.gapBlock - ((Theme.Stage.lineHeight - Theme.Chat.approvalDetailHeight) / 2).rounded()
        var chipRoom: CGFloat = 0
        if levelChip.superview != nil {
            // Card A3002. The level chip on the stage's row, at the right of the column; its wash runs past its words
            // as the line's does.
            let pad = Theme.ChiefChat.chipPaddingX
            let chipWidth = min(inner + 2 * pad, levelChip.naturalWidth)
            levelChip.frame = NSRect(x: left + inner + pad - chipWidth, y: rowTop, width: chipWidth, height: Theme.ChiefChat.chipHeight)
            chipRoom = chipWidth + Theme.ChiefChat.chipLeftGap
            listTop = rowTop + Theme.ChiefChat.chipHeight
        }
        if stageLine.superview != nil {
            // Card A1711. The workspace's line first, its words where the head
            // of a nested chat has its own; its wash under the pointer runs
            // past them on each side.
            let pad = Theme.Stage.linePaddingX
            let lineWidth = max(0, min(inner + 2 * pad - chipRoom, stageLine.naturalWidth))
            stageLine.frame = NSRect(x: left - pad, y: rowTop, width: lineWidth, height: Theme.Stage.lineHeight)
            listTop = rowTop + Theme.Stage.lineHeight
        }
        // Under the line or the chip, the list's top dissolves (card A1711): the fade comes and goes with them.
        if stageLine.superview != nil || levelChip.superview != nil {
            if stageFade.superview == nil { addSubview(stageFade, positioned: .above, relativeTo: list) }
        } else if stageFade.superview != nil {
            stageFade.removeFromSuperview()
        }
        if parent != nil {
            if stageLine.superview == nil, levelChip.superview != nil {
                // Card A3002. No stage: "Started by" shares the chip's row, at its left.
                let top = rowTop + ((Theme.ChiefChat.chipHeight - Theme.Chat.approvalDetailHeight) / 2).rounded()
                parentButton.frame = NSRect(
                    x: left, y: top, width: max(0, min(inner - chipRoom, ceil(parentButton.fittingSize.width))),
                    height: Theme.Chat.approvalDetailHeight)
            } else {
                let top = listTop == 0 ? Theme.Chat.gapBlock : listTop + Theme.Stage.lineGap
                parentButton.frame = NSRect(
                    x: left, y: top, width: min(inner, ceil(parentButton.fittingSize.width)), height: Theme.Chat.approvalDetailHeight)
                listTop = parentButton.frame.maxY
            }
        }
        if let chiefWorkBar {
            let top = listTop + Theme.Chat.gapBlock
            let height = max(Theme.ChiefChat.chipHeight, chiefWorkBar.fittingSize.height)
            chiefWorkBar.frame = NSRect(x: left, y: top, width: inner, height: height)
            listTop = chiefWorkBar.frame.maxY
        }
        listTop = placePage(left: left, width: inner, top: listTop, bottom: listBottom)
        let frame = NSRect(x: 0, y: listTop, width: width, height: max(0, listBottom - listTop))
        if list.frame != frame {
            // The composer grew or the window changed: a list that showed
            // its end still shows it. Card A3002: but a strip that grows or
            // shrinks under the pointer leaves the rows where they are.
            let wasAtBottom = list.isAtBottom
            let holdStill = stripMoved && pointerIsOverList
            list.frame = frame
            list.layoutSubtreeIfNeeded()
            if wasAtBottom, !holdStill { list.scrollToBottom() }
        }
        if stageFade.superview != nil {
            // Card A1711. Over the list's top, under the line; a new list goes under it too.
            stageFade.frame = NSRect(x: 0, y: frame.minY, width: width, height: min(Theme.Stage.fade, frame.height))
            if subviews.firstIndex(of: stageFade).map({ $0 < (subviews.firstIndex(of: list) ?? 0) }) == true {
                addSubview(stageFade, positioned: .above, relativeTo: list)
            }
        }
        // Card A1711. Open rows stay under their line when the pane moves or changes its size.
        if let stagePopover, let root = stagePopover.superview { stagePopover.place(in: root.bounds) }
        if let levelMenu, let root = levelMenu.superview { levelMenu.place(in: root.bounds) }
        applyOffScreen()
    }

    /// The list draws its new rows at the next display frame. With no
    /// window on the screen (a screenshot, a test) there is no frame: the
    /// rows go in now. A list with no size yet waits for its layout.
    func applyOffScreen() {
        guard list.window?.isVisible != true, list.bounds.width > 0, list.bounds.height > 0 else { return }
        list.layoutSubtreeIfNeeded()
        list.applyPending()
        let table = list.tableView
        var visible = table.rows(in: table.visibleRect)
        // Card A924. A table moves its row views to their new heights at a
        // display frame only. With none, after a change of width (a pane in
        // a narrower group, a smaller picture) they keep the old ones: rows
        // cut, and rows apart. The rows are made again then.
        let stale = (visible.lowerBound..<visible.upperBound).contains { index in
            guard let row = table.rowView(atRow: index, makeIfNecessary: false) else { return false }
            let rect = table.rect(ofRow: index)
            return abs(row.frame.minY - rect.minY) > 0.5 || abs(row.frame.height - rect.height) > 0.5
        }
        if stale {
            table.reloadData()
            list.layoutSubtreeIfNeeded()
            visible = table.rows(in: table.visibleRect)
        }
        // A short chat does not scroll, so the table has made no view of
        // its rows yet. It would make them while the picture is drawn, too
        // late for their layout, and they would draw nothing.
        for index in visible.lowerBound..<visible.upperBound {
            table.rowView(atRow: index, makeIfNecessary: true)?.layoutSubtreeIfNeeded()
        }
    }

    override func mouseDown(with event: NSEvent) {
        onPress?()
        super.mouseDown(with: event)
    }

    // MARK: A drop of files

    private func droppedFiles(_ sender: NSDraggingInfo) -> [URL] {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return urls ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFiles(sender).isEmpty || !composer.model.isEnabled ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let files = droppedFiles(sender)
        guard !files.isEmpty, composer.model.isEnabled else { return false }
        onDrop?(files)
        return true
    }
}

/// The center of the header: the chat tabs, and over one of them the field
/// that renames its chat.
@MainActor
final class ChatHeaderView: FlippedView, NSTextFieldDelegate {
    let tabs = ChatTabsView(tabs: [], selectedID: nil)
    /// The new title of a chat: Return, or a click somewhere else.
    var onRename: (@MainActor (_ chatID: String, _ title: String) -> Void)?
    /// The field went away, with or without a new title.
    var onRenameEnded: (@MainActor () -> Void)?

    private var renameBox: NSView?
    private var renameField: NSTextField?
    /// The chat whose title the field holds.
    private(set) var renamingID: String?
    private var renameStart = ""

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(ChatShellID.header)
        addSubview(tabs)
        // The tabs are under the title bar of the window. A scroll view
        // there moves its content down by the height of the title bar,
        // unless it is told not to.
        for case let scroll as NSScrollView in tabs.subviews {
            scroll.automaticallyAdjustsContentInsets = false
            scroll.contentInsets = NSEdgeInsets()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ChatHeaderView is made in code")
    }

    override var fittingSize: NSSize {
        NSSize(width: tabs.fittingWidth, height: Theme.Chat.tabHeight)
    }

    override func layout() {
        super.layout()
        tabs.frame = bounds
        tabs.layoutSubtreeIfNeeded()
        placeRename()
    }

    /// Shows the field over the tab of this chat, with its title selected.
    func beginRename(_ chatID: String, title: String) {
        endRename(commit: false)
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = Theme.Color.raised.cgColor
        box.layer?.cornerRadius = Theme.Chat.tabRadius
        box.layer?.borderWidth = 1
        box.layer?.borderColor = Theme.Chat.composerFocusBorder.cgColor

        let field = NSTextField(string: title)
        field.identifier = NSUserInterfaceItemIdentifier(ChatShellID.rename)
        field.font = Theme.Font.ui(Theme.Chat.tabTitleSize)
        field.textColor = Theme.Color.text
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.placeholderString = "New chat"
        field.delegate = self
        field.target = self
        field.action = #selector(renameAction)
        box.addSubview(field)
        addSubview(box)

        renameBox = box
        renameField = field
        renamingID = chatID
        renameStart = title
        needsLayout = true
        layoutSubtreeIfNeeded()
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    /// Takes the field away. `commit`: its text is the new title, when it
    /// has one and it is another than before.
    func endRename(commit: Bool) {
        guard let chatID = renamingID, let field = renameField else { return }
        let title = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingID = nil
        renameField = nil
        // The field leaves the window: it must not act a second time.
        field.delegate = nil
        field.target = nil
        renameBox?.removeFromSuperview()
        renameBox = nil
        if commit, !title.isEmpty, title != renameStart {
            onRename?(chatID, title)
        }
        onRenameEnded?()
    }

    private func placeRename() {
        guard let chatID = renamingID, let box = renameBox, let field = renameField else { return }
        guard let tab = Self.find(tabs, ChatTabsID.tab(chatID)) else {
            // The chat is gone.
            endRename(commit: false)
            return
        }
        var frame = tab.convert(tab.bounds, to: self)
        // Room for a longer title than the tab has now, inside the tabs.
        frame.size.width = min(max(frame.width, 180), max(frame.width, bounds.width - frame.minX))
        box.frame = frame
        let height = fittedSize(field).height
        field.frame = NSRect(
            x: Theme.Chat.tabPaddingX - 2, y: ((frame.height - height) / 2).rounded(), width: frame.width - 2 * (Theme.Chat.tabPaddingX - 2),
            height: height)
    }

    private static func find(_ root: NSView, _ id: String) -> NSView? {
        if root.identifier?.rawValue == id { return root }
        for child in root.subviews {
            if let hit = find(child, id) { return hit }
        }
        return nil
    }

    @objc private func renameAction() {
        endRename(commit: true)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            endRename(commit: false)
            return true
        }
        return false
    }

    /// A click somewhere else keeps the new title, as in Finder.
    func controlTextDidEndEditing(_ notification: Notification) {
        endRename(commit: true)
    }
}

/// The question before `restore_checkpoint`: the text and two buttons.
@MainActor
final class RestoreSheet: FlippedView {
    static let size = NSSize(width: 460, height: 168)
    static let text = "Put the files back as they were before this message? What is there now is kept as a checkpoint, so this can be undone."

    var onCancel: (@MainActor () -> Void)?
    var onConfirm: (@MainActor () -> Void)?

    private let titleField = shellLabel("Restore to here", font: Theme.Font.ui(Theme.Metric.drawerTitleSize, .semibold), color: Theme.Color.text)
    private let textField = NSTextField(wrappingLabelWithString: RestoreSheet.text)
    private let cancelButton = PillButton(title: "Cancel", identifier: ChatShellID.restoreCancel, filled: false)
    private let confirmButton = PillButton(title: "Restore", identifier: ChatShellID.restoreConfirm, filled: true)

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.surface.cgColor
        textField.identifier = NSUserInterfaceItemIdentifier(ChatShellID.restoreText)
        textField.font = Theme.Font.ui(Theme.Metric.headerTitleSize)
        textField.textColor = Theme.Color.soft
        textField.isSelectable = false
        cancelButton.onClick = { [weak self] in self?.onCancel?() }
        confirmButton.onClick = { [weak self] in self?.onConfirm?() }
        // Return is "Restore", as the default button of a sheet.
        confirmButton.keyEquivalent = "\r"
        addSubview(titleField)
        addSubview(textField)
        addSubview(cancelButton)
        addSubview(confirmButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("RestoreSheet is made in code")
    }

    override func layout() {
        super.layout()
        let pad: CGFloat = 24
        let titleSize = fittedSize(titleField)
        titleField.frame = NSRect(x: pad, y: pad, width: bounds.width - 2 * pad, height: titleSize.height)
        let textWidth = bounds.width - 2 * pad
        let textHeight = textField.sizeThatFits(NSSize(width: textWidth, height: 1000)).height
        textField.frame = NSRect(x: pad, y: titleField.frame.maxY + 8, width: textWidth, height: ceil(textHeight))

        let buttonHeight: CGFloat = 32
        let confirmWidth = confirmButton.measuredWidth()
        let cancelWidth = cancelButton.measuredWidth()
        let y = bounds.height - pad - buttonHeight
        confirmButton.frame = NSRect(x: bounds.width - pad - confirmWidth, y: y, width: confirmWidth, height: buttonHeight)
        cancelButton.frame = NSRect(x: confirmButton.frame.minX - 8 - cancelWidth, y: y, width: cancelWidth, height: buttonHeight)
    }
}

/// A round button of the question, in the look of the buttons of an
/// approval card: filled in `text`, or plain in `soft`.
@MainActor
private final class PillButton: NSButton {
    var onClick: (@MainActor () -> Void)?
    private let titleFont: NSFont

    init(title: String, identifier: String, filled: Bool) {
        titleFont = Theme.Font.ui(Theme.Metric.headerTitleSize, filled ? .semibold : .medium)
        super.init(frame: .zero)
        self.identifier = NSUserInterfaceItemIdentifier(identifier)
        isBordered = false
        wantsLayer = true
        focusRingType = .none
        layer?.backgroundColor = (filled ? Theme.Color.text : Theme.Color.raised).cgColor
        layer?.cornerRadius = 16
        attributedTitle = NSAttributedString(
            string: title, attributes: [.font: titleFont, .foregroundColor: filled ? Theme.Color.bg : Theme.Color.soft])
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PillButton is made in code")
    }

    func measuredWidth() -> CGFloat {
        max(76, shellTextSize(title, font: titleFont).width + 36)
    }

    @objc private func fire() {
        onClick?()
    }
}
