import AppKit
import PitwallKit

// Card A804. The sheet of a move (CONTRACTS-8.md section 9, 7.2, 7.7,
// 8.2): what travels and its size, the shared folders with a box each (off
// by default), what stays in the old copy, the chats and terminals that the
// move stops, the queued chats and the chats that start a new session, each
// lack of the target, the pickers of an organization and a project of the
// target, then "Move" with the bar of the bytes and "Cancel". It is made
// from `preview_move` and the check-only `move_in_begin` (`MoveCheck`,
// card A803). `MoveController.swift` runs it.
//
// Every text of a host (a name, a path, a lack) is shown as text, never as
// Markdown or a link.

/// One shared folder of the project, with its box (9: off by default).
public struct MoveSharedRow: Equatable, Sendable, Identifiable {
    /// `MoveSharedFolder.path`.
    public var id: String
    /// "<ArchivePlan.bytesText(bytes)> · <files> files".
    public var detail: String
    public var checked: Bool
    /// False for a folder that is `too_large`: its box cannot be checked.
    public var enabled: Bool

    public init(id: String, detail: String, checked: Bool, enabled: Bool) {
        self.id = id
        self.detail = detail
        self.checked = checked
        self.enabled = enabled
    }
}

/// What the sheet shows. Its owner (`MoveController`) makes it.
public struct MoveSheetModel: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// The preview and the check of the target are on their way.
        case looking
        /// The check answered: the owner chooses.
        case ready
        /// The move runs (`progress`).
        case moving
        /// The move ended: `doneText`.
        case done
        /// A host refused or could not be reached: `error`.
        case failed
    }

    public var workspaceName = ""
    /// The names of the two host records.
    public var sourceName = ""
    public var targetName = ""
    /// The preview of the source and the check-only answer of the target.
    /// `nil`: not there yet.
    public var check: MoveCheck?
    /// The shared folders that the owner checked, by path. Empty at the
    /// start (9).
    public var checkedShared: Set<String> = []
    /// The organizations of the target, for the picker (8.2).
    public var organizations: [PWOrganization] = []
    /// The organization chosen for the target; empty: none yet.
    public var organizationID = ""
    /// The projects of kind `GIT` of the target, for the picker (7.7).
    public var projects: [PWProject] = []
    /// The project chosen on the target; empty: the order of 7.7.
    public var projectID = ""
    public var phase = Phase.looking
    public var progress: MoveProgress?
    /// Why it failed, for people. Empty: it did not.
    public var error = ""

    public init() {}

    /// A chat as the sheet names it: an empty title reads "New chat".
    private static func title(_ title: String) -> String {
        title.isEmpty ? "New chat" : title
    }

    /// What travels, for its line: the work, the chats, `.context/` and the
    /// kept files, with `ArchivePlan.bytesText(preview.bytes)`. Empty before
    /// the preview.
    public var travelText: String {
        guard let check else { return "" }
        return "The work, the chats, .context/ and the kept files travel: \(ArchivePlan.bytesText(check.preview.bytes))."
    }

    /// One row for each shared folder of the preview, in its order,
    /// `checked` from `checkedShared`.
    public var sharedRows: [MoveSharedRow] {
        (check?.preview.shared ?? []).map { folder in
            let files = folder.files == 1 ? "1 file" : "\(folder.files) files"
            return MoveSharedRow(
                id: folder.path, detail: "\(ArchivePlan.bytesText(folder.bytes)) · \(files)",
                checked: checkedShared.contains(folder.path), enabled: !folder.tooLarge)
        }
    }

    /// "Stays in the old copy on <sourceName>" (9), the head of the folded
    /// list `stays`. Empty when nothing stays.
    public var staysTitle: String {
        guard let check, !check.preview.stays.isEmpty else { return "" }
        return "Stays in the old copy on \(sourceName)"
    }

    /// The entries of `preview.stays`, as `ArchivePlan.name(of:)` names a
    /// lost entry ("…" as "<n> more entries"), each with its size.
    public var stays: [String] {
        (check?.preview.stays ?? []).map { lost in
            "\(ArchivePlan.name(of: LostEntry(lost))) · \(ArchivePlan.bytesText(lost.bytes))"
        }
    }

    /// The chats of `preview.running_chats` with "stopped now", and the
    /// terminals of `preview.live_terminals` with "closed" (9). Empty when
    /// the move stops nothing.
    public var stopsText: String {
        guard let check else { return "" }
        var lines = check.preview.runningChats.map { "Chat \(Self.title($0)): stopped now" }
        // An empty title: the host's terminal is not known to the app.
        lines += check.preview.liveTerminals.map { $0.isEmpty ? "A terminal: closed" : "Terminal \($0): closed" }
        return lines.joined(separator: "\n")
    }

    /// The queued chats (Move is off until they are empty), and the chats
    /// whose next prompt starts a new session on the target (8.5): one line
    /// each, empty when there are none.
    public var queuedText: String {
        guard let queued = check?.preview.queuedChats, !queued.isEmpty else { return "" }
        let titles = queued.map(Self.title).joined(separator: ", ")
        let subject = queued.count == 1 ? "The chat \(titles) has prompts" : "The chats \(titles) have prompts"
        return "\(subject) in the queue. Send or cancel them first: Move is off until the queue is empty."
    }

    public var newSessionText: String {
        guard let chats = check?.preview.newSessionChats, !chats.isEmpty else { return "" }
        let titles = chats.map(Self.title).joined(separator: ", ")
        return "\(titles): the agent starts a new session on \(targetName) and does not remember the earlier turns. Their history stays in the chat."
    }

    /// The text of each lack of the check, in its order (7.7).
    public var lackTexts: [String] {
        (check?.status.lacks ?? []).map(\.text)
    }

    /// The picker of the organizations of the target shows when the move
    /// needs `organization_id` (8.2): the check says `will_clone`, or it has
    /// the lack `ORGANIZATION`.
    public var showsOrganizationPicker: Bool {
        guard let status = check?.status else { return false }
        return status.willClone || status.lacks.contains { $0.kind == .organization }
    }

    /// The picker of the projects of kind `GIT` of the target shows when the
    /// lack `PROJECT` names a folder that exists (7.7): its text is "A
    /// folder <name> is in the projects folder of <host>: choose its
    /// project, or move it away."
    public var showsProjectPicker: Bool {
        // The one text of a host that the sheet reads (7.7): the lack `PROJECT`
        // has three texts, and only the one about a folder that exists asks
        // for a project. Its fixed start and middle tell it from the others.
        (check?.status.lacks ?? []).contains {
            $0.kind == .project && $0.text.hasPrefix("A folder ") && $0.text.contains(" is in the projects folder of ")
        }
    }

    /// A line when a checked shared folder may go to `kept-shared/` on the
    /// target (7.8 step 11): a shared folder is checked and the project is
    /// one of the target already (no `will_clone`). Empty otherwise.
    public var keptSharedText: String {
        guard let check, !check.status.willClone,
            check.preview.shared.contains(where: { checkedShared.contains($0.path) })
        else { return "" }
        return "A shared folder that already holds files on \(targetName) is not replaced: it goes to kept-shared/ of this move instead."
    }

    /// "Move" is on: the check is there, `MoveCheck.canMove`, an
    /// organization chosen when the picker shows, and the sheet is
    /// `ready` (9).
    public var canMove: Bool {
        guard phase == .ready, let check, check.canMove else { return false }
        return !showsOrganizationPicker || !organizationID.isEmpty
    }

    /// "Cancel the move" is on while the move runs and has not sent
    /// `move_in_finish` (`progress.phase` before `.finishing`, 7.9). Before
    /// "Move" the button closes the sheet instead.
    public var canCancel: Bool {
        // A move that stopped after the prepare can be cancelled too: the
        // source is in `MOVING` until then (7.9).
        if phase == .failed { return isPrepared }
        guard phase == .moving else { return false }
        switch progress?.phase {
        case nil, .checking?, .preparing?, .carrying?: return true
        case .finishing?, .finishingSource?, .cancelling?: return false
        }
    }

    /// The source was prepared (`move_out_prepare` answered) and the move
    /// stopped: the owner cancels it or tries again; the sheet cannot only
    /// close.
    var isPrepared: Bool {
        phase == .failed && progress?.moveID.isEmpty == false
    }

    /// The bar: `progress.sent` over `progress.total`, 0 to 1; `nil` when
    /// no move runs.
    public var fraction: Double? {
        guard phase == .moving else { return nil }
        guard let progress, progress.total > 0 else { return 0 }
        return min(1, Double(progress.sent) / Double(progress.total))
    }

    /// After the move: "Moved. The old copy stays on <sourceName> until you
    /// remove it." (9). Empty before.
    public var doneText: String {
        phase == .done ? "Moved. The old copy stays on \(sourceName) until you remove it." : ""
    }

    /// The organization that the picker starts with (8.2): the organization
    /// of the target with the ID of `head.organization_id`, else the one
    /// whose name is `head.organization_name` without regard to case, else
    /// `nil` (the owner picks).
    public static func defaultOrganization(for head: PWMoveManifest, in organizations: [PWOrganization]) -> String? {
        if !head.organizationID.isEmpty, let same = organizations.first(where: { $0.organizationID == head.organizationID }) { return same.organizationID }
        let name = head.organizationName.lowercased()
        return organizations.first { !name.isEmpty && $0.name.lowercased() == name }?.organizationID
    }
}

/// What the owner did in the sheet. The view sends it and changes nothing.
public enum MoveSheetAction: Equatable, Sendable {
    /// The box of a shared folder, by its path.
    case toggleShared(String)
    case pickOrganization(String)
    case pickProject(String)
    case move
    /// "Cancel the move" while it runs; before "Move", or after its end,
    /// it closes the sheet.
    case cancel
    case close
}

public enum MoveSheetID {
    public static let heading = "move.heading"
    public static let travel = "move.travel"
    public static func shared(_ path: String) -> String { "move.shared.\(path)" }
    public static let staysTitle = "move.staysTitle"
    public static let stays = "move.stays"
    public static let stops = "move.stops"
    public static let queued = "move.queued"
    public static let newSession = "move.newSession"
    public static func lack(_ index: Int) -> String { "move.lack.\(index)" }
    public static let organization = "move.organization"
    public static let project = "move.project"
    public static let keptShared = "move.keptShared"
    public static let bar = "move.bar"
    public static let problem = "move.problem"
    public static let done = "move.done"
    public static let move = "move.move"
    public static let cancel = "move.cancel"
    /// "Hide" while the move runs, and, card A926, the close button of the
    /// dialog's header.
    public static let hide = "move.hide"
    public static let dismiss = "move.dismiss"
}

/// The sheet, card A926: a dialog over the dock window in the language of
/// the web's Settings window (`Theme.Dialog`). "Dumb": a click, a switch or
/// a pick sends an action through `onAction`; the model decides. Every
/// control is an `NSControl` with its identifier of `MoveSheetID`; the
/// switch of a shared folder is an `NSButton` of the check box type, on as
/// `checked` says and enabled as `enabled` says; the two pickers are
/// `NSPopUpButton`s whose items carry the ID as `representedObject`. "Move"
/// is enabled as `canMove`, "Cancel" always (its action decides). The view
/// lays out with no window.
///
/// **The layout**: the header with the heading and its close button (as
/// Escape: the sheet goes, a move goes on); the page, which scrolls: the
/// two machines of the move, the line of what travels, the shared folders
/// under their heading as rows with a switch, the folded "Stays in the old
/// copy on <source>" whose list scrolls in a box 5 rows high at most, what
/// the move stops, the queued and the new-session chats and each lack as
/// notes with a dot of their color, the pickers as rows; under it, pinned,
/// the line that says what is on its way with the web's bar, the end line
/// or the problem; at the foot, at the right, "Hide", "Cancel" and "Move".
@MainActor
public final class MoveSheet: NSView, DialogSizing {
    public static var size: NSSize {
        NSSize(width: 600, height: 620)
    }

    public var model: MoveSheetModel {
        didSet { refresh() }
    }

    public var onAction: ((MoveSheetAction) -> Void)?

    /// The fold of "Stays in the old copy": the view's own, it is no choice
    /// of the owner.
    private var staysOpen = false

    private let header = DialogHeader(closeID: MoveSheetID.dismiss)
    private let page = NSScrollView()
    private let document = FlippedView()
    private let route = MoveRoute()
    private let loadingMark = DialogMark(.run, name: "")
    private let loadingField = DialogText.label("Looking at the files…", size: Theme.Dialog.textSize, color: Theme.Color.soft)
    private let travelField = DialogText.wrapping(size: SettingsMetrics.labelFont, color: Theme.Color.text, line: SettingsMetrics.labelLeading)
    private let sharedHeading = DialogText.label(
        "Shared folders. Check the ones that go too:", size: SettingsMetrics.headingFont, weight: .medium, color: Theme.Color.text)
    private let keptSharedField = DialogText.wrapping(size: SettingsMetrics.descriptionFont, color: Theme.Color.soft, line: Theme.Dialog.detailLine)
    private let staysButton = MoveDisclosure()
    private let staysScroll = NSScrollView()
    private let staysDocument = FlippedView()
    private let stopsNote = MoveNote(color: Theme.Color.amber)
    private let queuedNote = MoveNote(color: Theme.Color.amber)
    private let newSessionNote = MoveNote(color: Theme.Color.soft)
    private let organizationLabel = DialogText.label("", size: SettingsMetrics.labelFont, color: Theme.Color.text)
    private let organizationMenu = MovePickMenu()
    private let projectLabel = DialogText.label("", size: SettingsMetrics.labelFont, color: Theme.Color.text)
    private let projectMenu = MovePickMenu()
    private let progressField = DialogText.label("", size: Theme.Dialog.textSize, color: Theme.Color.soft)
    private let bar = DialogBar()
    private let doneMark = DialogMark(.ok, name: "Moved")
    private let doneField = DialogText.wrapping(size: SettingsMetrics.labelFont, color: Theme.Color.text, line: SettingsMetrics.labelLeading)
    private let problemField = DialogText.wrapping(size: Theme.Dialog.textSize, color: Theme.Color.del, line: Theme.Dialog.textLine)
    private let moveButton = DialogButton()
    private let cancelButton = DialogButton()
    private let hideButton = DialogButton()

    private var sharedViews: [MoveSharedRowView] = []
    private var staysRows: [MoveStayRow] = []
    private var lackNotes: [MoveNote] = []
    /// Where the line over the buttons is, while the page scrolls under it.
    private var footLine: CGFloat?

    public init(model: MoveSheetModel) {
        self.model = model
        super.init(frame: NSRect(origin: .zero, size: MoveSheet.size))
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
        header.titleField.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.heading)
        header.closeButton.onPress = { [weak self] in self?.onAction?(.close) }
        travelField.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.travel)
        keptSharedField.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.keptShared)
        loadingMark.setAccessibilityElement(false)

        staysButton.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.staysTitle)
        staysButton.onPress = { [weak self] in
            guard let self else { return }
            self.staysOpen.toggle()
            self.refresh()
        }
        staysScroll.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.stays)
        staysScroll.drawsBackground = true
        staysScroll.backgroundColor = Theme.Color.hoverWash
        staysScroll.borderType = .noBorder
        staysScroll.hasVerticalScroller = true
        staysScroll.scrollerStyle = .overlay
        staysScroll.autohidesScrollers = true
        staysScroll.wantsLayer = true
        staysScroll.layer?.cornerRadius = Theme.Dialog.boxRadius
        staysScroll.layer?.masksToBounds = true
        staysScroll.documentView = staysDocument

        stopsNote.field.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.stops)
        queuedNote.field.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.queued)
        newSessionNote.field.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.newSession)

        organizationMenu.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.organization)
        projectMenu.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.project)

        bar.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.bar)
        doneField.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.done)
        problemField.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.problem)
        problemField.maximumNumberOfLines = 3
        problemField.cell?.truncatesLastVisibleLine = true

        moveButton.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.move)
        moveButton.onPress = { [weak self] in self?.onAction?(.move) }
        // The sheet goes while the move goes on; its row shows the bar.
        hideButton.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.hide)
        hideButton.onPress = { [weak self] in self?.onAction?(.close) }
        cancelButton.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.cancel)
        cancelButton.onPress = { [weak self] in
            guard let self else { return }
            let ends = self.model.phase == .done || (self.model.phase == .failed && !self.model.isPrepared)
            self.onAction?(ends ? .close : .cancel)
        }

        page.drawsBackground = false
        page.borderType = .noBorder
        page.hasVerticalScroller = true
        page.scrollerStyle = .overlay
        page.autohidesScrollers = true
        page.documentView = document

        for view in [
            route, loadingMark, loadingField, travelField, sharedHeading, keptSharedField, staysButton, staysScroll, stopsNote, queuedNote,
            newSessionNote, organizationLabel, organizationMenu, projectLabel, projectMenu, doneMark, doneField,
        ] {
            document.addSubview(view)
        }
        for view in [header, page, progressField, bar, problemField, moveButton, cancelButton, hideButton] {
            addSubview(view)
        }
    }

    // MARK: Drawing from the model

    private func refresh() {
        let m = model
        let name = m.workspaceName
        switch m.phase {
        case .moving: header.titleField.stringValue = "Moving \(name) to \(m.targetName)"
        case .done: header.titleField.stringValue = "\(name) is on \(m.targetName)"
        case .failed: header.titleField.stringValue = "The move of \(name) stopped"
        default: header.titleField.stringValue = "Move \(name) to \(m.targetName)?"
        }
        route.show(from: m.sourceName, to: m.targetName)
        // The switches and pickers answer while the owner can still choose.
        let choosing = m.phase == .looking || m.phase == .ready
        let done = m.phase == .done

        loadingField.isHidden = m.phase != .looking
        loadingMark.isHidden = loadingField.isHidden
        // After a pick, the target is the one that is looked at again.
        loadingField.stringValue = m.check == nil ? "Looking at the files…" : "Checking \(m.targetName)…"
        setText(travelField, done ? "" : m.travelText)

        refreshShared(m, enabled: choosing, hidden: done)
        setText(keptSharedField, done ? "" : m.keptSharedText)
        refreshStays(m, hidden: done)
        stopsNote.show(done ? "" : m.stopsText)
        queuedNote.show(done ? "" : m.queuedText)
        newSessionNote.show(done ? "" : m.newSessionText)
        refreshLacks(m, hidden: done)
        refreshPickers(m, enabled: choosing, hidden: done)

        let running = m.phase == .moving
        progressField.isHidden = !running
        bar.isHidden = !running
        progressField.stringValue = running ? progressText(m) : ""
        bar.fraction = m.fraction ?? 0

        setText(doneField, m.doneText)
        doneMark.isHidden = doneField.isHidden
        setText(problemField, m.error)

        let buttons = buttonStates(m)
        hideButton.isHidden = !(m.phase == .moving)
        hideButton.show(title: "Hide", style: .normal, enabled: true)
        moveButton.isHidden = buttons.move == nil
        if let state = buttons.move { moveButton.show(title: state.title, style: .main, enabled: state.enabled) }
        cancelButton.isHidden = buttons.cancel == nil
        if let state = buttons.cancel { cancelButton.show(title: state.title, style: state.style, enabled: true) }
        needsLayout = true
        // The overlay sizes the dialog from what it shows.
        superview?.needsLayout = true
    }

    private func setText(_ field: DialogParagraph, _ text: String) {
        field.set(text)
        field.isHidden = text.isEmpty
    }

    private func buttonStates(_ m: MoveSheetModel) -> (
        move: (title: String, enabled: Bool)?, cancel: (title: String, style: DialogButton.Style)?
    ) {
        switch m.phase {
        case .looking, .ready:
            return (("Move", m.canMove), ("Cancel", .normal))
        case .moving:
            // The app offers Cancel only until `move_in_finish` is sent (7.9).
            return (("Moving…", false), m.canCancel ? ("Cancel the move", .normal) : nil)
        case .done:
            return (nil, ("Close", .main))
        case .failed:
            // A prepared source stays in Moving: try again or cancel it.
            if m.isPrepared { return (("Try again", true), ("Cancel the move", .normal)) }
            return (nil, ("Close", .normal))
        }
    }

    private func progressText(_ m: MoveSheetModel) -> String {
        guard let progress = m.progress else { return "Checking \(m.targetName)…" }
        switch progress.phase {
        case .checking: return "Checking \(m.targetName)…"
        case .preparing: return "Packing the workspace on \(m.sourceName)…"
        case .carrying:
            return "Moving to \(m.targetName): \(ArchivePlan.bytesText(progress.sent)) of \(ArchivePlan.bytesText(progress.total))"
        case .finishing: return "Setting up the workspace on \(m.targetName)…"
        case .finishingSource: return "Closing the old copy on \(m.sourceName)…"
        case .cancelling: return "Cancelling the move…"
        }
    }

    private func refreshShared(_ m: MoveSheetModel, enabled: Bool, hidden: Bool) {
        let rows = hidden ? [] : m.sharedRows
        sharedHeading.isHidden = rows.isEmpty
        if sharedViews.map(\.path) != rows.map(\.id) {
            for view in sharedViews { view.removeFromSuperview() }
            sharedViews = rows.map { row in
                let view = MoveSharedRowView(path: row.id)
                view.toggle.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.shared(row.id))
                view.onToggle = { [weak self] path in self?.onAction?(.toggleShared(path)) }
                document.addSubview(view)
                return view
            }
        }
        for (view, row) in zip(sharedViews, rows) {
            view.show(row, enabled: enabled)
        }
    }

    private func refreshStays(_ m: MoveSheetModel, hidden: Bool) {
        let entries = m.stays
        let title = hidden ? "" : m.staysTitle
        staysButton.isHidden = title.isEmpty
        staysButton.show(title: title, count: entries.count, open: staysOpen)
        staysButton.setAccessibilityExpanded(staysOpen)
        staysScroll.isHidden = title.isEmpty || !staysOpen
        guard staysRows.map(\.entry) != entries else { return }
        for row in staysRows { row.removeFromSuperview() }
        staysRows = entries.map { entry in
            let row = MoveStayRow(entry)
            staysDocument.addSubview(row)
            return row
        }
    }

    private func refreshLacks(_ m: MoveSheetModel, hidden: Bool) {
        let texts = hidden ? [] : m.lackTexts
        if lackNotes.map(\.field.stringValue) != texts {
            for note in lackNotes { note.removeFromSuperview() }
            lackNotes = texts.enumerated().map { index, text in
                let note = MoveNote(color: Theme.Color.del)
                note.field.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.lack(index))
                note.show(text)
                // Before the pickers, so VoiceOver reads the lack first.
                document.addSubview(note, positioned: .below, relativeTo: organizationLabel)
                return note
            }
        }
    }

    private func refreshPickers(_ m: MoveSheetModel, enabled: Bool, hidden: Bool) {
        let organization = m.showsOrganizationPicker && !hidden
        organizationLabel.isHidden = !organization
        organizationMenu.isHidden = !organization
        organizationLabel.stringValue = "Organization on \(m.targetName)"
        organizationMenu.setAccessibilityLabel(organizationLabel.stringValue)
        organizationMenu.configure(
            choices: m.organizations.map { ($0.organizationID, $0.name) }, selected: m.organizationID,
            placeholder: "Choose an organization", enabled: enabled
        ) { [weak self] id in
            self?.onAction?(.pickOrganization(id))
            self?.restorePickers()
        }
        let project = m.showsProjectPicker && !hidden
        projectLabel.isHidden = !project
        projectMenu.isHidden = !project
        projectLabel.stringValue = "Project on \(m.targetName)"
        projectMenu.setAccessibilityLabel(projectLabel.stringValue)
        projectMenu.configure(
            choices: m.projects.map { ($0.projectID, $0.name) }, selected: m.projectID,
            placeholder: "Choose its project", enabled: enabled
        ) { [weak self] id in
            self?.onAction?(.pickProject(id))
            self?.restorePickers()
        }
    }

    private func restorePickers() {
        organizationMenu.select(model.organizationID)
        projectMenu.select(model.projectID)
    }

    // MARK: Layout

    public override func layout() {
        super.layout()
        header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: SettingsMetrics.header)
        let inset = SettingsMetrics.pageInset
        let content = max(0, bounds.width - 2 * inset)
        let buttonsY = bounds.height - SettingsMetrics.pageInset - SettingsMetrics.buttonHeight
        let pinned = layoutPinned(x: inset, width: content, bottom: buttonsY - Theme.Dialog.footTop)
        let pageBottom = buttonsY - Theme.Dialog.footTop - pinned
        page.frame = NSRect(x: 0, y: SettingsMetrics.header, width: bounds.width, height: max(0, pageBottom - SettingsMetrics.header))
        let height = layoutPage(width: bounds.width)
        document.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(height, page.frame.height))
        let line = height > page.frame.height + 0.5 ? pageBottom : nil
        if line != footLine {
            footLine = line
            needsDisplay = true
        }

        var right = bounds.width - inset
        for button in [moveButton, cancelButton, hideButton] where !button.isHidden {
            let width = DialogButton.width(of: button.title, style: button.style)
            button.frame = NSRect(x: right - width, y: buttonsY, width: width, height: SettingsMetrics.buttonHeight)
            right = button.frame.minX - SettingsMetrics.buttonSpacing
        }
    }

    /// The pinned lines over the buttons, bottom up from `bottom`: what is
    /// on its way with its bar, then the problem. Answers their height with
    /// the space over them.
    private func layoutPinned(x: CGFloat, width: CGFloat, bottom: CGFloat) -> CGFloat {
        var y = bottom
        if !problemField.isHidden {
            let height = min(3 * problemField.line, problemField.height(forWidth: width))
            y -= height
            problemField.frame = NSRect(x: x, y: y, width: width, height: height)
            y -= SettingsMetrics.rowPadding
        } else {
            problemField.frame = .zero
        }
        if !bar.isHidden {
            y -= Theme.Dialog.barHeight
            bar.frame = NSRect(x: x, y: y, width: width, height: Theme.Dialog.barHeight)
            y -= MoveMetric.barGap + Theme.Dialog.textLine
            let text = fittedSize(progressField)
            progressField.frame = NSRect(x: x, y: y + ((Theme.Dialog.textLine - text.height) / 2).rounded(), width: width, height: text.height)
            y -= SettingsMetrics.rowPadding
        } else {
            bar.frame = .zero
            progressField.frame = .zero
        }
        return bottom - y
    }

    /// Lays the page out for the dialog's `width`; answers its height.
    private func layoutPage(width: CGFloat) -> CGFloat {
        let inset = SettingsMetrics.pageInset
        let content = max(0, width - 2 * inset)
        var y = SettingsMetrics.pageTop
        route.frame = NSRect(x: inset, y: y, width: content, height: route.height)
        y += route.height + SettingsMetrics.rowPadding

        func paragraph(_ field: DialogParagraph) {
            guard !field.isHidden else {
                field.frame = .zero
                return
            }
            let height = field.height(forWidth: content)
            field.frame = NSRect(x: inset, y: y, width: content, height: height)
            y += height + SettingsMetrics.rowPadding
        }
        if !loadingField.isHidden {
            let slot = Theme.Dialog.markSlot
            loadingMark.frame = NSRect(x: inset, y: y + ((Theme.Dialog.textLine - slot) / 2).rounded(), width: slot, height: slot)
            let text = fittedSize(loadingField)
            loadingField.frame = NSRect(
                x: inset + slot + Theme.Dialog.markGap, y: y + ((Theme.Dialog.textLine - text.height) / 2).rounded(),
                width: max(0, content - slot - Theme.Dialog.markGap), height: text.height)
            y += Theme.Dialog.textLine + SettingsMetrics.rowPadding
        } else {
            loadingMark.frame = .zero
            loadingField.frame = .zero
        }
        if !doneField.isHidden {
            let slot = Theme.Dialog.markSlot
            let text = max(0, content - slot - Theme.Dialog.markGap)
            let height = doneField.height(forWidth: text)
            doneMark.frame = NSRect(x: inset, y: y + ((SettingsMetrics.labelLeading - slot) / 2).rounded(), width: slot, height: slot)
            doneField.frame = NSRect(x: inset + slot + Theme.Dialog.markGap, y: y, width: text, height: height)
            y += height + SettingsMetrics.rowPadding
        } else {
            doneMark.frame = .zero
            doneField.frame = .zero
        }
        paragraph(travelField)

        if !sharedHeading.isHidden {
            y += SettingsMetrics.headingTop - SettingsMetrics.rowPadding
            sharedHeading.frame = NSRect(x: inset, y: y, width: content, height: Theme.Dialog.headingLine)
            y += Theme.Dialog.headingLine + SettingsMetrics.headingBottom
            for view in sharedViews {
                view.frame = NSRect(x: inset, y: y, width: content, height: MoveSharedRowView.height)
                y += MoveSharedRowView.height
            }
            y += SettingsMetrics.headingBottom
        } else {
            sharedHeading.frame = .zero
        }
        paragraph(keptSharedField)

        if !staysButton.isHidden {
            staysButton.frame = NSRect(x: inset, y: y, width: content, height: MoveDisclosure.height)
            y += MoveDisclosure.height + (staysScroll.isHidden ? SettingsMetrics.rowPadding : SettingsMetrics.headingBottom)
        } else {
            staysButton.frame = .zero
        }
        if !staysScroll.isHidden {
            let row = MoveStayRow.height
            let all = CGFloat(staysRows.count) * row
            let shown = min(all, row * MoveMetric.staysRows)
            staysScroll.frame = NSRect(x: inset, y: y, width: content, height: shown)
            staysDocument.frame = NSRect(x: 0, y: 0, width: content, height: all)
            for (index, view) in staysRows.enumerated() {
                view.frame = NSRect(x: 0, y: CGFloat(index) * row, width: content, height: row)
            }
            y += shown + SettingsMetrics.rowPadding
        } else {
            staysScroll.frame = .zero
        }

        for note in [stopsNote, queuedNote, newSessionNote] + lackNotes {
            guard !note.isHidden else {
                note.frame = .zero
                continue
            }
            let height = note.height(forWidth: content)
            note.frame = NSRect(x: inset, y: y, width: content, height: height)
            y += height + SettingsMetrics.rowPadding
        }

        for (label, menu) in [(organizationLabel, organizationMenu), (projectLabel, projectMenu)] where !menu.isHidden {
            // A row (`SettingRow`): the label at the left, the picker at the right.
            let rowHeight = SettingsMetrics.menuHeight
            let menuWidth = min(Theme.Dialog.menuWidth, content / 2)
            let text = fittedSize(label)
            label.frame = NSRect(
                x: inset, y: y + ((rowHeight - text.height) / 2).rounded(), width: max(0, content - menuWidth - SettingsMetrics.rowSpacing), height: text.height)
            menu.frame = NSRect(x: inset + content - menuWidth, y: y, width: menuWidth, height: rowHeight)
            y += rowHeight + SettingsMetrics.rowPadding
        }
        return y
    }

    var dialogHeight: CGFloat {
        // The page's height at the dialog's width; the pinned lines and the foot as `layout` places them.
        let content = layoutPage(width: MoveSheet.size.width)
        let pinned = layoutPinned(x: 0, width: MoveSheet.size.width - 2 * SettingsMetrics.pageInset, bottom: 0)
        needsLayout = true
        return min(MoveSheet.size.height, SettingsMetrics.header + content + pinned + DialogGround.foot)
    }
}

/// Ours: the numbers of the move's dialog that the web's parts do not give.
private enum MoveMetric {
    /// The list of what stays shows this many rows, then scrolls.
    static let staysRows: CGFloat = 5.5
    /// Between the line of what is on its way and its bar.
    static let barGap: CGFloat = 8
}

/// The two machines of the move, as the web's machines (`MachinesSection`):
/// the source's tile and name, an arrow, the target's.
@MainActor
private final class MoveRoute: FlippedView {
    private let fromTile = DialogTile(.server)
    private let toTile = DialogTile(.server)
    private let fromField = DialogText.label("", size: SettingsMetrics.labelFont, color: Theme.Color.text)
    private let toField = DialogText.label("", size: SettingsMetrics.labelFont, color: Theme.Color.text)
    private let arrow = NSImageView()

    let height = Theme.Dialog.tile

    init() {
        super.init(frame: .zero)
        arrow.image = DialogGlyph.arrowRight.image(size: Theme.Dialog.mark, color: Theme.Color.soft)
        arrow.imageScaling = .scaleNone
        for view in [fromTile, fromField, arrow, toTile, toField] { addSubview(view) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MoveRoute is made in code")
    }

    func show(from source: String, to target: String) {
        fromField.stringValue = source
        toField.stringValue = target
        setAccessibilityElement(true)
        setAccessibilityLabel("From \(source) to \(target)")
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let side = Theme.Dialog.tile
        let gap = Theme.Dialog.markGap
        let arrowRoom = Theme.Dialog.mark + 2 * SettingsMetrics.rowSpacing
        // Each machine has half of what the arrow leaves.
        let half = max(0, (bounds.width - arrowRoom) / 2)
        func place(_ tile: DialogTile, _ field: NSTextField, x: CGFloat) {
            tile.frame = NSRect(x: x, y: 0, width: side, height: side)
            let text = fittedSize(field)
            field.frame = NSRect(x: x + side + gap, y: ((side - text.height) / 2).rounded(), width: min(text.width, max(0, half - side - gap)), height: text.height)
        }
        place(fromTile, fromField, x: 0)
        let arrowX = min(fromField.frame.maxX, half) + SettingsMetrics.rowSpacing
        arrow.frame = NSRect(x: arrowX, y: ((side - Theme.Dialog.mark) / 2).rounded(), width: Theme.Dialog.mark, height: Theme.Dialog.mark)
        place(toTile, toField, x: arrow.frame.maxX + SettingsMetrics.rowSpacing)
    }
}

/// A note of the move: a dot of its color (`size-[7px]`, the web's state
/// dots) at its first line, and its text in `text`, wrapped.
@MainActor
private final class MoveNote: FlippedView {
    let field = DialogText.wrapping(size: Theme.Dialog.textSize, color: Theme.Color.text, line: Theme.Dialog.textLine)
    private let color: NSColor

    init(color: NSColor) {
        self.color = color
        super.init(frame: .zero)
        addSubview(field)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MoveNote is made in code")
    }

    func show(_ text: String) {
        field.set(text)
        isHidden = text.isEmpty
        needsLayout = true
    }

    private var textX: CGFloat { Theme.Dialog.markSlot + Theme.Dialog.markGap }

    func height(forWidth width: CGFloat) -> CGFloat {
        field.height(forWidth: max(0, width - textX))
    }

    override func layout() {
        super.layout()
        field.frame = NSRect(x: textX, y: 0, width: max(0, bounds.width - textX), height: bounds.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let dot = Theme.Dialog.dot
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: (Theme.Dialog.markSlot - dot) / 2, y: (Theme.Dialog.textLine - dot) / 2, width: dot, height: dot)).fill()
    }
}

/// One shared folder as a row of the web's settings: its path in the code
/// face and its size under it at the left, the web's switch at the right.
@MainActor
private final class MoveSharedRowView: FlippedView {
    static let height: CGFloat = SettingsMetrics.labelLeading + SettingsMetrics.descriptionGap + Theme.Dialog.detailLine + 2 * MoveSharedRowView.paddingY
    /// Ours: the folders' rows are `py-2`, closer than a setting's.
    private static let paddingY: CGFloat = 8

    let path: String
    let toggle = DialogSwitch(frame: .zero)
    private let pathField = DialogText.label("", size: Theme.Dialog.codeSize, color: Theme.Color.text, mono: true)
    private let detailField = DialogText.label("", size: SettingsMetrics.descriptionFont, color: Theme.Color.soft)
    var onToggle: ((String) -> Void)?
    private var checkedNow = false

    init(path: String) {
        self.path = path
        super.init(frame: .zero)
        toggle.target = self
        toggle.action = #selector(clicked)
        pathField.lineBreakMode = .byTruncatingMiddle
        pathField.stringValue = path
        toggle.setAccessibilityLabel(path)
        addSubview(pathField)
        addSubview(detailField)
        addSubview(toggle)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MoveSharedRowView is made in code")
    }

    func show(_ row: MoveSharedRow, enabled: Bool) {
        checkedNow = row.checked
        toggle.isEnabled = row.enabled && enabled
        toggle.state = row.checked ? .on : .off
        toggle.needsDisplay = true
        pathField.textColor = row.enabled ? Theme.Color.text : Theme.Color.soft
        toggle.setAccessibilityHelp(row.enabled ? row.detail : "too many files to move")
        // A folder above the limit of a pack has no switch to turn on: say why.
        detailField.stringValue = row.enabled ? row.detail : "\(MoveSharedRowView.bytesOnly(row.detail))+ · too many files to move"
        needsLayout = true
    }

    /// The size at the head of "<size> · <n> files": the walk stopped
    /// counting, so it is a lower bound and the count is left out.
    private static func bytesOnly(_ detail: String) -> String {
        detail.components(separatedBy: " · ").first ?? detail
    }

    @objc private func clicked() {
        onToggle?(path)
        // The click flipped the switch itself: the model decides.
        toggle.state = checkedNow ? .on : .off
        toggle.needsDisplay = true
    }

    override func layout() {
        super.layout()
        let width = SettingsMetrics.switchWidth
        toggle.frame = NSRect(
            x: bounds.width - width, y: ((bounds.height - SettingsMetrics.switchHeight) / 2).rounded(), width: width, height: SettingsMetrics.switchHeight)
        let column = max(0, toggle.frame.minX - SettingsMetrics.rowSpacing)
        let top = Self.paddingY
        let path = fittedSize(pathField)
        pathField.frame = NSRect(x: 0, y: top + ((SettingsMetrics.labelLeading - path.height) / 2).rounded(), width: min(path.width, column), height: path.height)
        let detail = fittedSize(detailField)
        detailField.frame = NSRect(
            x: 0, y: top + SettingsMetrics.labelLeading + SettingsMetrics.descriptionGap + ((Theme.Dialog.detailLine - detail.height) / 2).rounded(), width: column,
            height: detail.height)
    }
}

/// The head of the folded list, as a heading of the web's list: a chevron,
/// its title, and the count of its entries in `soft`.
@MainActor
private final class MoveDisclosure: HoverControl {
    static let height: CGFloat = 28

    private let titleField = DialogText.label("", size: SettingsMetrics.labelFont, color: Theme.Color.text)
    private let countField = DialogText.label("", size: SettingsMetrics.descriptionFont, color: Theme.Color.soft)
    private var open = false

    override init() {
        super.init()
        addSubview(titleField)
        addSubview(countField)
    }

    func show(title: String, count: Int, open: Bool) {
        self.open = open
        titleField.stringValue = title
        countField.stringValue = "\(count)"
        attributedTitle = NSAttributedString(string: "")
        setAccessibilityLabel(title)
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let glyph = SettingsMetrics.menuGlyph
        let left = glyph + 6
        let text = fittedSize(titleField)
        let count = fittedSize(countField)
        let width = min(text.width, max(0, bounds.width - left - count.width - 8))
        titleField.frame = NSRect(x: left, y: ((bounds.height - text.height) / 2).rounded(), width: width, height: text.height)
        countField.frame = NSRect(x: titleField.frame.maxX + 8, y: ((bounds.height - count.height) / 2).rounded() + 1, width: count.width, height: count.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let glyph = SettingsMetrics.menuGlyph
        let box = NSRect(x: 0, y: (bounds.height - glyph) / 2, width: glyph, height: glyph)
        (open ? DialogGlyph.chevronDown : DialogGlyph.chevronRight).draw(in: box, size: glyph, color: isHovered ? Theme.Color.text : Theme.Color.soft)
    }
}

/// One entry of what stays: its name in the code face at the left, its
/// size in `soft` at the right.
@MainActor
private final class MoveStayRow: FlippedView {
    /// Ours: the rows of the list in its box.
    static let height: CGFloat = 28

    let entry: String
    private let nameField: NSTextField
    private let sizeField: NSTextField

    init(_ entry: String) {
        self.entry = entry
        // "<name> · <size>", as the model gives it: the size after the last dot.
        let parts = entry.range(of: " · ", options: .backwards).map { (String(entry[..<$0.lowerBound]), String(entry[$0.upperBound...])) }
        nameField = DialogText.label(parts?.0 ?? entry, size: Theme.Dialog.codeSize, color: Theme.Color.text, mono: true)
        nameField.lineBreakMode = .byTruncatingMiddle
        sizeField = DialogText.label(parts?.1 ?? "", size: SettingsMetrics.descriptionFont, color: Theme.Color.soft)
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityLabel(entry)
        addSubview(nameField)
        addSubview(sizeField)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MoveStayRow is made in code")
    }

    override func layout() {
        super.layout()
        let pad = Theme.Dialog.boxPadding
        let size = fittedSize(sizeField)
        sizeField.frame = NSRect(x: bounds.width - pad - size.width, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
        let name = fittedSize(nameField)
        nameField.frame = NSRect(
            x: pad, y: ((bounds.height - name.height) / 2).rounded(), width: min(name.width, max(0, sizeField.frame.minX - 12 - pad)), height: name.height)
    }
}

/// A picker of the sheet (the web's `Select`): an item for each choice,
/// with its ID as `representedObject`. While nothing is chosen, a first
/// item with no ID names what to do.
@MainActor
private final class MovePickMenu: DialogMenu {
    private var onPick: ((String) -> Void)?
    private var key: [String] = []

    func configure(
        choices: [(id: String, title: String)], selected: String, placeholder: String, enabled: Bool,
        onPick: @escaping (String) -> Void
    ) {
        self.onPick = onPick
        let chosen = choices.contains { $0.id == selected }
        let wanted = choices.flatMap { [$0.id, $0.title] } + [placeholder, "\(chosen)"]
        if wanted != key {
            key = wanted
            removeAllItems()
            if !chosen {
                let item = NSMenuItem(title: placeholder, action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu?.addItem(item)
            }
            for choice in choices {
                let item = NSMenuItem(title: choice.title, action: #selector(itemPicked(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = choice.id
                menu?.addItem(item)
            }
        }
        select(selected)
        isEnabled = enabled
        needsDisplay = true
    }

    func select(_ id: String) {
        guard let index = menu?.items.firstIndex(where: { $0.representedObject as? String == id }) else {
            // Nothing chosen: the first item, which names what to do.
            if let first = menu?.items.first, first.representedObject == nil { selectItem(at: 0) }
            return
        }
        selectItem(at: index)
        needsDisplay = true
    }

    @objc private func itemPicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onPick?(id)
    }
}
