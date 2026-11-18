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
}

/// The sheet: a view of `MoveSheet.size` in the look of the archive sheet
/// (`Theme.Sheet`, `Theme.Color`). "Dumb": a click, a box or a pick sends
/// an action through `onAction`; the model decides. Every control is an
/// `NSControl` with its identifier of `MoveSheetID`; a box of a shared
/// folder is an `NSButton` of the check box type, on as `checked` says and
/// enabled as `enabled` says; the two pickers are `NSPopUpButton`s whose
/// items carry the ID as `representedObject`. "Move" is enabled as
/// `canMove`, "Cancel" always (its action decides). The view lays out with
/// no window.
///
/// **The layout**, with `Theme.Sheet.padding` around, from the top: the
/// heading; a body that scrolls (the line of what travels, the shared
/// folders with a box each, the folded "Stays in the old copy on <source>",
/// what the move stops, the queued and the new-session chats, each lack,
/// the pickers); under it, pinned, the line that says what is on its way,
/// the bar, the end line or the problem; at the bottom right "Move" and
/// "Cancel". Only the stays have a list of their own, 5 rows high at most.
@MainActor
public final class MoveSheet: NSView {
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

    private let headingField = shellLabel("", font: Theme.Font.ui(Theme.Sheet.titleSize, .semibold), color: Theme.Color.text)
    private let loadingField = shellLabel("Looking at the files…", font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.mute)
    private let bodyScroll = NSScrollView()
    private let bodyDocument = FlippedView()
    private let travelField = MoveSheet.wrapLabel(font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.body)
    private let sharedHeading = shellLabel(
        "Shared folders. Check the ones that go too:", font: Theme.Font.ui(Theme.Sheet.textSize, .semibold), color: Theme.Color.text)
    private let sharedBox = FlippedView()
    private let keptSharedField = MoveSheet.wrapLabel(font: Theme.Font.ui(Theme.Sheet.metaSize), color: Theme.Color.mute)
    private let staysButton = MoveDisclosure()
    private let staysScroll = NSScrollView()
    private let staysDocument = FlippedView()
    private let stopsField = MoveSheet.wrapLabel(font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.amber)
    private let queuedField = MoveSheet.wrapLabel(font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.amber)
    private let newSessionField = MoveSheet.wrapLabel(font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.soft)
    private let organizationLabel = shellLabel("", font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.soft)
    private let organizationMenu = MovePickMenu()
    private let projectLabel = shellLabel("", font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.soft)
    private let projectMenu = MovePickMenu()
    private let progressField = shellLabel("", font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.soft)
    private let bar = MoveBar()
    private let doneField = MoveSheet.wrapLabel(font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.add)
    private let problemField = MoveSheet.wrapLabel(font: Theme.Font.ui(Theme.Sheet.problemSize), color: Theme.Color.del)
    private let moveButton = MoveSheetButton()
    private let cancelButton = MoveSheetButton()
    private let hideButton = MoveSheetButton()

    private var sharedViews: [MoveSharedRowView] = []
    private var sharedLines: [NSView] = []
    private var staysRows: [NSTextField] = []
    private var lackFields: [NSTextField] = []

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
        Theme.Color.surface.setFill()
        dirtyRect.fill()
    }

    // MARK: Building

    private func build() {
        headingField.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.heading)
        headingField.lineBreakMode = .byTruncatingMiddle
        travelField.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.travel)

        sharedBox.wantsLayer = true
        sharedBox.layer?.backgroundColor = Theme.Color.raised.cgColor
        sharedBox.layer?.cornerRadius = Theme.Sheet.fieldRadius
        keptSharedField.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.keptShared)

        staysButton.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.staysTitle)
        staysButton.onPress = { [weak self] in
            guard let self else { return }
            self.staysOpen.toggle()
            self.refresh()
        }
        staysScroll.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.stays)
        staysScroll.drawsBackground = true
        staysScroll.backgroundColor = Theme.Color.raised
        staysScroll.borderType = .noBorder
        staysScroll.hasVerticalScroller = true
        staysScroll.scrollerStyle = .overlay
        staysScroll.autohidesScrollers = true
        staysScroll.wantsLayer = true
        staysScroll.layer?.cornerRadius = Theme.Sheet.fieldRadius
        staysScroll.layer?.masksToBounds = true
        staysScroll.documentView = staysDocument

        stopsField.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.stops)
        queuedField.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.queued)
        newSessionField.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.newSession)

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
        hideButton.identifier = NSUserInterfaceItemIdentifier("move.hide")
        hideButton.onPress = { [weak self] in self?.onAction?(.close) }
        cancelButton.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.cancel)
        cancelButton.onPress = { [weak self] in
            guard let self else { return }
            let ends = self.model.phase == .done || (self.model.phase == .failed && !self.model.isPrepared)
            self.onAction?(ends ? .close : .cancel)
        }

        bodyScroll.drawsBackground = false
        bodyScroll.borderType = .noBorder
        bodyScroll.hasVerticalScroller = true
        bodyScroll.scrollerStyle = .overlay
        bodyScroll.autohidesScrollers = true
        bodyScroll.documentView = bodyDocument

        for view in [
            travelField, sharedHeading, sharedBox, keptSharedField, staysButton, staysScroll, stopsField, queuedField, newSessionField,
            organizationLabel, organizationMenu, projectLabel, projectMenu,
        ] {
            bodyDocument.addSubview(view)
        }
        for view in [headingField, loadingField, bodyScroll, progressField, bar, doneField, problemField, moveButton, cancelButton, hideButton] {
            addSubview(view)
        }
    }

    // MARK: Drawing from the model

    private func refresh() {
        let m = model
        let name = m.workspaceName
        switch m.phase {
        case .moving: headingField.stringValue = "Moving \(name) to \(m.targetName)"
        case .done: headingField.stringValue = "\(name) is on \(m.targetName)"
        case .failed: headingField.stringValue = "The move of \(name) stopped"
        default: headingField.stringValue = "Move \(name) to \(m.targetName)?"
        }
        // The boxes and pickers answer while the owner can still choose.
        let choosing = m.phase == .looking || m.phase == .ready
        bodyScroll.isHidden = m.phase == .done

        loadingField.isHidden = m.phase != .looking
        // After a pick, the target is the one that is looked at again.
        loadingField.stringValue = m.check == nil ? "Looking at the files…" : "Checking \(m.targetName)…"
        setText(travelField, m.travelText)

        refreshShared(m, enabled: choosing)
        setText(keptSharedField, m.keptSharedText)
        refreshStays(m)
        setText(stopsField, m.stopsText)
        setText(queuedField, m.queuedText)
        setText(newSessionField, m.newSessionText)
        refreshLacks(m)
        refreshPickers(m, enabled: choosing)

        let running = m.phase == .moving
        progressField.isHidden = !running
        bar.isHidden = !running
        progressField.stringValue = running ? progressText(m) : ""
        bar.fraction = m.fraction ?? 0

        setText(doneField, m.doneText)
        setText(problemField, m.error)

        let buttons = buttonStates(m)
        hideButton.isHidden = !(m.phase == .moving)
        hideButton.show(title: "Hide", style: .normal, enabled: true)
        moveButton.isHidden = buttons.move == nil
        if let state = buttons.move { moveButton.show(title: state.title, style: .main, enabled: state.enabled) }
        cancelButton.isHidden = buttons.cancel == nil
        if let state = buttons.cancel { cancelButton.show(title: state.title, style: state.style, enabled: true) }
        needsLayout = true
    }

    private func setText(_ field: NSTextField, _ text: String) {
        field.stringValue = text
        field.isHidden = text.isEmpty
    }

    private func buttonStates(_ m: MoveSheetModel) -> (
        move: (title: String, enabled: Bool)?, cancel: (title: String, style: MoveSheetButton.Style)?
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

    private func refreshShared(_ m: MoveSheetModel, enabled: Bool) {
        let rows = m.sharedRows
        sharedHeading.isHidden = rows.isEmpty
        sharedBox.isHidden = rows.isEmpty
        if sharedViews.map(\.path) != rows.map(\.id) {
            for view in sharedViews { view.removeFromSuperview() }
            for line in sharedLines { line.removeFromSuperview() }
            sharedViews = []
            sharedLines = []
            for (index, row) in rows.enumerated() {
                let view = MoveSharedRowView(path: row.id)
                view.checkbox.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.shared(row.id))
                view.onToggle = { [weak self] path in
                    guard let self else { return }
                    self.onAction?(.toggleShared(path))
                }
                sharedBox.addSubview(view)
                sharedViews.append(view)
                if index < rows.count - 1 {
                    let line = shellLine()
                    sharedBox.addSubview(line)
                    sharedLines.append(line)
                }
            }
        }
        for (view, row) in zip(sharedViews, rows) {
            view.show(row, enabled: enabled)
        }
    }

    private func refreshStays(_ m: MoveSheetModel) {
        let entries = m.stays
        let title = m.staysTitle
        staysButton.isHidden = title.isEmpty
        staysButton.show(title: title, open: staysOpen)
        staysButton.setAccessibilityExpanded(staysOpen)
        staysScroll.isHidden = title.isEmpty || !staysOpen
        guard staysRows.map(\.stringValue) != entries else { return }
        for row in staysRows { row.removeFromSuperview() }
        staysRows = entries.map { entry in
            let field = shellLabel("", font: Theme.Font.mono(12.5), color: Theme.Color.text)
            field.lineBreakMode = .byTruncatingMiddle
            field.attributedStringValue = MoveSheet.staysLine(entry)
            staysDocument.addSubview(field)
            return field
        }
    }

    /// "<name> · <size>": the name in the code font, the size in the small
    /// quiet one.
    private static func staysLine(_ entry: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingMiddle
        let line = NSMutableAttributedString(
            string: entry,
            attributes: [.font: Theme.Font.mono(12.5), .foregroundColor: Theme.Color.text, .paragraphStyle: paragraph])
        if let dot = entry.range(of: " · ", options: .backwards) {
            let tail = NSRange(dot.lowerBound..<entry.endIndex, in: entry)
            line.addAttributes([.font: Theme.Font.ui(Theme.Sheet.metaSize), .foregroundColor: Theme.Color.mute], range: tail)
        }
        return line
    }

    private func refreshLacks(_ m: MoveSheetModel) {
        let texts = m.lackTexts
        if lackFields.map(\.stringValue) != texts {
            for field in lackFields { field.removeFromSuperview() }
            lackFields = texts.enumerated().map { index, text in
                let field = MoveSheet.wrapLabel(font: Theme.Font.ui(Theme.Sheet.textSize), color: Theme.Color.del)
                field.identifier = NSUserInterfaceItemIdentifier(MoveSheetID.lack(index))
                field.stringValue = text
                // Before the pickers, so VoiceOver reads the lack first.
                bodyDocument.addSubview(field, positioned: .below, relativeTo: organizationLabel)
                return field
            }
        }
    }

    private func refreshPickers(_ m: MoveSheetModel, enabled: Bool) {
        organizationLabel.isHidden = !m.showsOrganizationPicker
        organizationMenu.isHidden = !m.showsOrganizationPicker
        organizationLabel.stringValue = "Organization on \(m.targetName)"
        organizationMenu.setAccessibilityLabel(organizationLabel.stringValue)
        organizationMenu.configure(
            choices: m.organizations.map { ($0.organizationID, $0.name) }, selected: m.organizationID,
            placeholder: "Choose an organization", enabled: enabled
        ) { [weak self] id in
            self?.onAction?(.pickOrganization(id))
            self?.restorePickers()
        }
        projectLabel.isHidden = !m.showsProjectPicker
        projectMenu.isHidden = !m.showsProjectPicker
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
        let pad = Theme.Sheet.padding
        let gap = Theme.Sheet.gap
        let content = max(0, bounds.width - pad * 2)

        var y = pad
        headingField.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.titleHeight)
        y += Theme.Sheet.titleHeight + Theme.Sheet.titleBottom

        let buttonsY = bounds.height - pad - Theme.Sheet.buttonHeight
        let pinnedHeight = layoutPinned(pad: pad, content: content, bottom: buttonsY)
        let bodyBottom = buttonsY - (pinnedHeight > 0 ? pinnedHeight + gap : 0) - gap

        // Before the check, the line of the wait stands where the body will be.
        let waiting = loadingField.isHidden == false && model.check == nil
        if waiting {
            loadingField.frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.labelHeight)
        } else if loadingField.isHidden {
            loadingField.frame = .zero
        }
        if model.phase == .done {
            doneField.frame = NSRect(x: pad, y: y, width: content, height: MoveSheet.wrapHeight(doneField, width: content, line: Theme.Sheet.textLineHeight))
        }
        bodyScroll.frame = NSRect(x: pad, y: y, width: content, height: max(0, bodyBottom - y))
        let documentHeight = layoutBody(width: content)
        bodyDocument.frame = NSRect(x: 0, y: 0, width: content, height: max(documentHeight, bodyScroll.frame.height))

        let moveWidth = MoveSheet.buttonWidth(moveButton.title)
        let cancelWidth = MoveSheet.buttonWidth(cancelButton.title)
        var right = bounds.width - pad
        if !moveButton.isHidden {
            moveButton.frame = NSRect(x: right - moveWidth, y: buttonsY, width: moveWidth, height: Theme.Sheet.buttonHeight)
            right = moveButton.frame.minX - Theme.Sheet.buttonGap
        }
        if !cancelButton.isHidden {
            cancelButton.frame = NSRect(x: right - cancelWidth, y: buttonsY, width: cancelWidth, height: Theme.Sheet.buttonHeight)
            right = cancelButton.frame.minX - Theme.Sheet.buttonGap
        }
        if !hideButton.isHidden {
            let hideWidth = MoveSheet.buttonWidth("Hide")
            hideButton.frame = NSRect(x: right - hideWidth, y: buttonsY, width: hideWidth, height: Theme.Sheet.buttonHeight)
        }
    }

    /// The pinned lines under the body, bottom up from `bottom` (the top of
    /// the buttons). Answers their height with the gaps between them.
    private func layoutPinned(pad: CGFloat, content: CGFloat, bottom: CGFloat) -> CGFloat {
        let gap = Theme.Sheet.gap
        var items: [(views: [NSView], height: CGFloat)] = []
        if !loadingField.isHidden, model.check != nil { items.append(([loadingField], Theme.Sheet.labelHeight)) }
        if !progressField.isHidden {
            items.append(([progressField, bar], Theme.Sheet.textLineHeight + 8 + MoveBar.height))
        }
        // After the move the line stands alone under the heading.
        if !doneField.isHidden, model.phase != .done { items.append(([doneField], MoveSheet.wrapHeight(doneField, width: content, line: Theme.Sheet.textLineHeight))) }
        if !problemField.isHidden {
            let lines = min(3, Int(MoveSheet.wrapHeight(problemField, width: content, line: Theme.Sheet.textLineHeight) / Theme.Sheet.textLineHeight))
            items.append(([problemField], CGFloat(max(1, lines)) * Theme.Sheet.textLineHeight))
        }
        guard !items.isEmpty else { return 0 }
        let total = items.reduce(0) { $0 + $1.height } + gap * CGFloat(items.count - 1)
        var y = bottom - gap - total
        for item in items {
            if item.views.count == 2 {
                item.views[0].frame = NSRect(x: pad, y: y, width: content, height: Theme.Sheet.textLineHeight)
                item.views[1].frame = NSRect(x: pad, y: y + Theme.Sheet.textLineHeight + 8, width: content, height: MoveBar.height)
            } else if let view = item.views.first {
                view.frame = NSRect(x: pad, y: y, width: content, height: item.height)
            }
            y += item.height + gap
        }
        return total
    }

    /// Stacks the parts of the body that show, `gap` apart. Answers the
    /// height of the document.
    private func layoutBody(width: CGFloat) -> CGFloat {
        let gap = Theme.Sheet.gap
        var y: CGFloat = 0
        func place(_ view: NSView, _ height: CGFloat) {
            view.frame = NSRect(x: 0, y: y, width: width, height: height)
            y += height + gap
        }
        func wrapped(_ field: NSTextField, line: CGFloat = Theme.Sheet.textLineHeight) {
            guard !field.isHidden else { field.frame = .zero; return }
            place(field, MoveSheet.wrapHeight(field, width: width, line: line))
        }
        wrapped(travelField)
        if !sharedBox.isHidden {
            sharedHeading.frame = NSRect(x: 0, y: y, width: width, height: Theme.Sheet.labelHeight)
            y += Theme.Sheet.labelHeight + Theme.Sheet.labelGap
            let count = CGFloat(sharedViews.count)
            let boxHeight = count * Theme.Sheet.rowHeight + max(0, count - 1)
            sharedBox.frame = NSRect(x: 0, y: y, width: width, height: boxHeight)
            for (index, view) in sharedViews.enumerated() {
                view.frame = NSRect(x: 0, y: CGFloat(index) * (Theme.Sheet.rowHeight + 1), width: width, height: Theme.Sheet.rowHeight)
            }
            for (index, line) in sharedLines.enumerated() {
                line.frame = NSRect(x: 0, y: CGFloat(index) * (Theme.Sheet.rowHeight + 1) + Theme.Sheet.rowHeight, width: width, height: 1)
            }
            y += boxHeight + gap
        }
        wrapped(keptSharedField, line: Theme.Sheet.labelHeight)
        if !staysButton.isHidden {
            place(staysButton, Theme.Sheet.agentRowButtonHeight)
            // An open list sits close under its head; a folded one has the usual gap.
            if !staysScroll.isHidden { y -= gap - Theme.Sheet.labelGap }
        } else {
            staysButton.frame = .zero
        }
        if !staysScroll.isHidden {
            let rowHeight = Theme.Usage.tableRowHeight
            let all = CGFloat(staysRows.count) * rowHeight
            place(staysScroll, min(all, rowHeight * 5.5))
            for (index, field) in staysRows.enumerated() {
                let height = fittedSize(field).height
                field.frame = NSRect(
                    x: Theme.Sheet.fieldPaddingX, y: CGFloat(index) * rowHeight + (rowHeight - height) / 2,
                    width: max(0, width - Theme.Sheet.fieldPaddingX * 2), height: height)
            }
            staysDocument.frame = NSRect(x: 0, y: 0, width: width, height: all)
        } else {
            staysScroll.frame = .zero
        }
        wrapped(stopsField)
        wrapped(queuedField)
        wrapped(newSessionField)
        for field in lackFields { wrapped(field) }
        for (label, menu) in [(organizationLabel, organizationMenu), (projectLabel, projectMenu)] where !menu.isHidden {
            label.frame = NSRect(x: 0, y: y, width: width, height: Theme.Sheet.labelHeight)
            menu.frame = NSRect(
                x: 0, y: y + Theme.Sheet.labelHeight + Theme.Sheet.labelGap, width: width, height: Theme.Sheet.fieldHeight)
            y += Theme.Sheet.labelHeight + Theme.Sheet.labelGap + Theme.Sheet.fieldHeight + gap
        }
        return max(0, y - gap)
    }

    // MARK: Small parts

    private static func wrapLabel(font: NSFont, color: NSColor) -> NSTextField {
        let field = shellLabel("", font: font, color: color)
        field.maximumNumberOfLines = 0
        field.lineBreakMode = .byWordWrapping
        field.usesSingleLineMode = false
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        return field
    }

    private static func wrapHeight(_ field: NSTextField, width: CGFloat, line: CGFloat) -> CGFloat {
        guard width > 0, !field.stringValue.isEmpty else { return line }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        let rect = (field.stringValue as NSString).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: field.font ?? Theme.Font.ui(Theme.Sheet.textSize), .paragraphStyle: style])
        // Lines of the sheet are a fixed height apart: count whole ones.
        let font = field.font ?? Theme.Font.ui(Theme.Sheet.textSize)
        let natural = ceil(font.ascender - font.descender + font.leading)
        let lines = max(1, Int((ceil(rect.height) / max(1, natural)).rounded()))
        return CGFloat(lines) * line
    }

    private static func buttonWidth(_ title: String) -> CGFloat {
        shellTextSize(title, font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium)).width + Theme.Sheet.buttonPaddingX * 2
    }
}

/// The bar of the bytes: a track of `raised` and a fill in `blue`.
@MainActor
private final class MoveBar: NSView {
    static let height: CGFloat = 6

    var fraction: Double = 0 {
        didSet {
            needsDisplay = true
            setAccessibilityValue("\(Int((fraction * 100).rounded())) percent")
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MoveBar is made in code")
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let track = NSBezierPath(roundedRect: bounds, xRadius: MoveBar.height / 2, yRadius: MoveBar.height / 2)
        Theme.Color.raised.setFill()
        track.fill()
        let fill = NSRect(x: 0, y: 0, width: max(MoveBar.height, bounds.width * CGFloat(fraction)), height: bounds.height)
        guard fraction > 0 else { return }
        Theme.Color.blue.setFill()
        NSBezierPath(roundedRect: fill, xRadius: MoveBar.height / 2, yRadius: MoveBar.height / 2).fill()
    }
}

/// One row of the shared folders: the box and the path at the left, the
/// size at the right.
@MainActor
private final class MoveSharedRowView: FlippedView {
    let path: String
    let checkbox = NSButton()
    private let detailField = shellLabel("", font: Theme.Font.ui(Theme.Sheet.metaSize), color: Theme.Color.mute)
    var onToggle: ((String) -> Void)?
    private var enabledNow = true
    private var checkedNow = false

    init(path: String) {
        self.path = path
        super.init(frame: .zero)
        checkbox.setButtonType(.switch)
        checkbox.appearance = NSAppearance(named: .darkAqua)
        checkbox.focusRingType = .none
        checkbox.target = self
        checkbox.action = #selector(clicked)
        checkbox.lineBreakMode = .byTruncatingMiddle
        detailField.lineBreakMode = .byTruncatingTail
        detailField.alignment = .right
        addSubview(checkbox)
        addSubview(detailField)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MoveSharedRowView is made in code")
    }

    func show(_ row: MoveSharedRow, enabled: Bool) {
        enabledNow = row.enabled && enabled
        checkedNow = row.checked
        checkbox.isEnabled = enabledNow
        checkbox.state = row.checked ? .on : .off
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingMiddle
        checkbox.attributedTitle = NSAttributedString(
            string: row.id,
            attributes: [
                .font: Theme.Font.mono(12.5), .foregroundColor: row.enabled ? Theme.Color.text : Theme.Color.mute,
                .paragraphStyle: paragraph,
            ])
        checkbox.setAccessibilityHelp(row.enabled ? row.detail : "too many files to move")
        // A folder above the limit of a pack has no box to check: say why.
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
        // The click flipped the box itself: the model decides.
        checkbox.state = checkedNow ? .on : .off
    }

    override func layout() {
        super.layout()
        let pad = Theme.Sheet.fieldPaddingX
        let detailWidth = min(fittedSize(detailField).width, bounds.width / 2)
        detailField.frame = NSRect(
            x: bounds.width - pad - detailWidth, y: (bounds.height - fittedSize(detailField).height) / 2, width: detailWidth,
            height: fittedSize(detailField).height)
        let boxHeight = Theme.Sheet.fieldHeight
        let left = pad - 2
        checkbox.frame = NSRect(
            x: left, y: (bounds.height - boxHeight) / 2, width: max(0, detailField.frame.minX - Theme.Sheet.gap - left), height: boxHeight)
    }
}

/// The head of the folded list: a small arrow and its title.
@MainActor
private final class MoveDisclosure: NSButton {
    var onPress: (@MainActor () -> Void)?

    init() {
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        imagePosition = .imageLeading
        alignment = .left
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MoveDisclosure is made in code")
    }

    override var isFlipped: Bool { true }

    func show(title: String, open: Bool) {
        let symbol = NSImage(systemSymbolName: open ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
        image = symbol?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
        contentTintColor = Theme.Color.soft
        self.title = title
        attributedTitle = NSAttributedString(
            string: " \(title)", attributes: [.font: Theme.Font.ui(Theme.Sheet.textSize, .medium), .foregroundColor: Theme.Color.soft])
    }

    @objc private func fire() {
        onPress?()
    }
}

/// A picker of the sheet: an item for each choice, with its ID as
/// `representedObject`. While nothing is chosen, a first item with no ID
/// names what to do.
@MainActor
private final class MovePickMenu: NSPopUpButton {
    private var onPick: ((String) -> Void)?
    private var key: [String] = []

    init() {
        super.init(frame: .zero, pullsDown: false)
        isBordered = true
        font = Theme.Font.ui(Theme.Sheet.textSize)
        appearance = NSAppearance(named: .darkAqua)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MovePickMenu is made in code")
    }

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
    }

    func select(_ id: String) {
        guard let index = menu?.items.firstIndex(where: { $0.representedObject as? String == id }) else {
            // Nothing chosen: the first item, which names what to do.
            if let first = menu?.items.first, first.representedObject == nil { selectItem(at: 0) }
            return
        }
        selectItem(at: index)
    }

    @objc private func itemPicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onPick?(id)
    }
}

/// A button of the sheet, as the archive sheet draws its own: the main
/// button has `text` behind and its word in `bg`; else `raised` behind and
/// `text` (`mute` when it is off).
@MainActor
private final class MoveSheetButton: NSButton {
    enum Style { case main, normal }

    var onPress: (@MainActor () -> Void)?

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
        fatalError("MoveSheetButton is made in code")
    }

    override var isFlipped: Bool { true }

    func show(title: String, style: Style, enabled: Bool) {
        self.title = title
        isEnabled = enabled
        let main = style == .main
        let background = main && enabled ? Theme.Color.text : Theme.Color.raised
        let foreground = main && enabled ? Theme.Color.bg : (enabled ? Theme.Color.text : Theme.Color.mute)
        layer?.backgroundColor = background.cgColor
        attributedTitle = NSAttributedString(
            string: title, attributes: [.font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium), .foregroundColor: foreground])
    }

    @objc private func fire() {
        onPress?()
    }
}
