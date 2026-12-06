import AppKit
import BastionKit

// Card A13. What the header of the window says about the selected workspace,
// and the bar under it while the workspace is not ready. ARCHITECTURE.md
// section 20 (option A: a chip in the header says where the code runs).

public enum WorkspaceHeader {
    /// The title of the window: `BNWorkspace.label`, its title, else its
    /// city name, else "New workspace".
    public static func title(_ workspace: BNWorkspace) -> String {
        workspace.label
    }

    /// The line beside the title: the name of the project, then the branch
    /// when there is one, then "port <n>" when the workspace has a port
    /// block, joined with " · ". For example "ide · caracas-2 · port 41010".
    public static func subtitle(_ workspace: BNWorkspace, project: BNProject?) -> String {
        var parts: [String] = []
        if let project, !project.name.isEmpty {
            parts.append(project.name)
        }
        if !workspace.branch.isEmpty {
            parts.append(workspace.branch)
        }
        if workspace.portBase != 0 {
            parts.append("port \(workspace.portBase)")
        }
        return parts.joined(separator: " · ")
    }

    /// The shell model with the header of this workspace: `title`,
    /// `subtitle`, and `headerHostID` set to the host of the workspace.
    /// Nothing else of the model changes.
    public static func apply(to model: ShellModel, workspace: BNWorkspace, project: BNProject?, hostID: String) -> ShellModel {
        var model = model
        model.title = title(workspace)
        model.subtitle = subtitle(workspace, project: project)
        model.headerHostID = hostID
        // Part 30, card A3001 (CONTRACTS-30.md 10.2 rule 2): Chief's workspace is "Chief", with no project, branch or
        // port beside it; the title bar adds the mark and the host (`DockRootView.chiefHost`).
        if project?.chief == true {
            model.title = ChiefText.title
            model.subtitle = ""
        }
        return model
    }

    /// Card A945c. Why the app sends nothing for `workspace`: it moves or
    /// moved, and is read-only (CONTRACTS-8.md 7.12,
    /// `WorkspaceMoveRows.isReadOnly`). The words of the composer and of
    /// A945b's buttons (`ChatController.movedReason`): "Moving to <name>" or
    /// "Moved to <name>", the name of the record whose `Welcome.host_id` is
    /// `moved_to_host_id` (`nameOfHostID`), else "another host"; on the
    /// target of a move (step `MOVE_IN`), "Moving here from <name>", the
    /// source by `came_from_host_id`, else "Moving here". `nil` for any
    /// other state.
    @MainActor
    public static func movedReason(_ workspace: BNWorkspace, nameOfHostID: @MainActor (String) -> String?) -> String? {
        guard WorkspaceMoveRows.isReadOnly(workspace) else { return nil }
        if workspace.state == .moving, workspace.step == .moveIn {
            return nameOfHostID(workspace.cameFromHostID).map { "Moving here from \($0)" } ?? "Moving here"
        }
        let name = nameOfHostID(workspace.movedToHostID) ?? "another host"
        return workspace.state == .moving ? "Moving to \(name)" : "Moved to \(name)"
    }
}

/// What the bar under the header shows.
public struct WorkspaceBarModel: Equatable, Sendable {
    public var workspaceID: String
    public var status: WorkspaceStatus
    /// `settingUp`: "Setting up: <step text>". `failed`: "Failed at <step
    /// text in lower case>: <message>".
    public var text: String
    /// True for `failed`: the bar has the buttons "Try again" and "Discard".
    public var canRetry: Bool
    /// False: the bar has "Try again" only (card A35: an archive that
    /// stopped half way is never discarded, it goes on).
    public var canDiscard = true

    public init(workspaceID: String, status: WorkspaceStatus, text: String, canRetry: Bool) {
        self.workspaceID = workspaceID
        self.status = status
        self.text = text
        self.canRetry = canRetry
    }

    /// The bar of a workspace that is being archived (card A35,
    /// CONTRACTS-6.md 7.1): "Archiving…" while it runs; with an error of a
    /// step, "The archive stopped: <message>" and "Try again", which sends
    /// the command again and goes on from that step. `nil` for any other state.
    public static func archiving(_ workspace: BNWorkspace) -> WorkspaceBarModel? {
        guard workspace.state == .archiving else { return nil }
        let message = workspace.error.message
        if message.isEmpty {
            return WorkspaceBarModel(workspaceID: workspace.workspaceID, status: .settingUp, text: "Archiving…", canRetry: false)
        }
        var model = WorkspaceBarModel(
            workspaceID: workspace.workspaceID, status: .failed, text: "The archive stopped: \(message)", canRetry: true)
        model.canDiscard = false
        return model
    }

    /// The bar of a workspace, or `nil` when it needs none (`ready` and `other`).
    public static func make(_ workspace: BNWorkspace) -> WorkspaceBarModel? {
        switch WorkspaceList.status(workspace.state) {
        case .settingUp:
            return WorkspaceBarModel(
                workspaceID: workspace.workspaceID,
                status: .settingUp,
                text: "Setting up: \(WorkspaceList.stepText(workspace.step))",
                canRetry: false)
        case .failed:
            let step = lowercaseFirst(WorkspaceList.stepText(workspace.step))
            let message = workspace.error.message
            return WorkspaceBarModel(
                workspaceID: workspace.workspaceID,
                status: .failed,
                text: message.isEmpty ? "Failed at \(step)" : "Failed at \(step): \(message)",
                canRetry: true)
        case .ready, .other:
            return nil
        }
    }

    /// "Making .context" becomes "making .context".
    private static func lowercaseFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }
}

public enum WorkspaceBarAction: Equatable, Sendable {
    case retry(workspaceID: String)
    case discard(workspaceID: String)
}

public enum WorkspaceBarID {
    public static let text = "bar.text"
    public static let retry = "bar.retry"
    public static let discard = "bar.discard"
}

/// A bar of `WorkspaceBarView.height` points. Card A926b, the dock's look:
/// the quiet card of the tab Workspaces (A914, which the dock draws under
/// it) holds the mark of the state in the slot of the rows' marks (the
/// web's turning arc while it sets up or archives, the red dot once it
/// failed), the text where the rows' names start, and "Try again" and
/// "Discard" at the right, the rows' own quiet buttons, when `canRetry` is
/// true. Alone (a picture, a test) it sits on `surface`.
@MainActor
public final class WorkspaceBarView: NSView {
    public static let height: CGFloat = 36

    private let parts = WorkBarParts()

    public var model: WorkspaceBarModel {
        didSet { rebuild() }
    }

    public var onAction: ((WorkspaceBarAction) -> Void)?

    public init(model: WorkspaceBarModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.surface.cgColor
        rebuild()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("this view is made in code")
    }

    override public var isFlipped: Bool { true }

    override public func layout() {
        super.layout()
        parts.layout(in: self)
    }

    private func rebuild() {
        var buttons: [(title: String, id: String, action: @MainActor () -> Void)] = []
        if model.canRetry {
            buttons.append(("Try again", WorkspaceBarID.retry, { [weak self] in
                guard let self else { return }
                self.onAction?(.retry(workspaceID: self.model.workspaceID))
            }))
            if model.canDiscard {
                buttons.append(("Discard", WorkspaceBarID.discard, { [weak self] in
                    guard let self else { return }
                    self.onAction?(.discard(workspaceID: self.model.workspaceID))
                }))
            }
        }
        parts.show(
            in: self, mark: model.status == .failed ? .error : .working, text: model.text, textID: WorkspaceBarID.text, needsOwner: model.status == .failed,
            fraction: nil, barID: nil, buttons: buttons)
    }
}

/// Card A926b. The parts of a bar of the tab Workspaces, in the dock's
/// look: what `WorkspaceBarView` and `MoveBarView` show, made and placed in
/// one way. Every number is the list's (`Theme.List`, A914), or the web's
/// bar of a dialog (`Theme.Dialog`, A926).
@MainActor
private final class WorkBarParts {
    /// The card that the dock draws under a bar (`DockWorkView`) is 2
    /// points in from its top and bottom: the buttons have the same room
    /// above, under and at their right.
    private static let cardInset: CGFloat = 2
    private static var buttonMargin: CGFloat { (WorkspaceBarView.height - 2 * cardInset - Theme.List.buttonHeight) / 2 }
    /// The text: the size of the list's headings.
    private static var textSize: CGFloat { Theme.List.headingSize }
    /// The bar of the bytes of a move is at most a third of the room after
    /// the text, and at most 160 wide, as part 8 drew it.
    private static let barShare: CGFloat = 1.0 / 3
    private static let barMost: CGFloat = 160

    private var mark: WorkBarMark?
    private let textField = shellLabel("", font: Theme.Font.ui(Theme.List.headingSize), color: Theme.Color.soft)
    private var bar: DialogBar?
    private var buttons: [WorkBarButton] = []

    /// Makes the parts again in `view`: the mark, the text (in `text` when
    /// it needs the owner, else `soft`), the bar of the bytes at `fraction`
    /// when there is one, and the buttons in their order.
    func show(
        in view: NSView, mark state: AgentDot, text: String, textID: String, needsOwner: Bool, fraction: Double?, barID: String?,
        buttons list: [(title: String, id: String, action: @MainActor () -> Void)]
    ) {
        for subview in view.subviews { subview.removeFromSuperview() }
        let mark = WorkBarMark(state)
        view.addSubview(mark)
        self.mark = mark

        textField.font = Theme.Font.ui(Self.textSize)
        textField.textColor = needsOwner ? Theme.Color.text : Theme.Color.soft
        textField.stringValue = text
        // A long text is cut with "…": its whole is the tooltip.
        textField.toolTip = text
        textField.identifier = NSUserInterfaceItemIdentifier(textID)
        view.addSubview(textField)

        bar = nil
        if let fraction {
            let bar = DialogBar()
            bar.identifier = barID.map { NSUserInterfaceItemIdentifier($0) }
            bar.fraction = fraction
            bar.setAccessibilityLabel(text)
            view.addSubview(bar)
            self.bar = bar
        }

        buttons = list.map { item in
            let button = WorkBarButton(title: item.title, identifier: item.id)
            button.onPress = item.action
            view.addSubview(button)
            return button
        }
        view.needsLayout = true
    }

    /// Places the parts in `view`: the mark in the slot of the rows' marks,
    /// the text where the rows' names start, the buttons at the right, the
    /// bar of the bytes between the text and them. In a narrow tab, when the
    /// buttons leave the text too little room and the mark's room would make
    /// it whole (a short "Moving" beside "Go on" and "Cancel the move"), the
    /// text takes the mark's place.
    func layout(in view: NSView) {
        let bounds = view.bounds
        let middle = bounds.height / 2
        let markX = Theme.List.inset + Theme.List.rowPaddingX
        var textX = markX + Theme.List.markSlot + Theme.List.rowInnerGap
        var right = bounds.width - (buttons.isEmpty ? Theme.List.inset + Theme.List.rowPaddingX : Theme.List.inset + Self.buttonMargin)
        for button in buttons.reversed() {
            let width = button.measuredWidth()
            button.frame = NSRect(
                x: right - width, y: (middle - Theme.List.buttonHeight / 2).rounded(), width: width, height: Theme.List.buttonHeight)
            right = button.frame.minX - Theme.List.buttonGap
        }
        if !buttons.isEmpty { right += Theme.List.buttonGap - Theme.List.rowInnerGap }
        let text = fittedSize(textField)
        let markRoom = textX - markX
        let givesWay = bar == nil && text.width > right - textX && text.width <= right - markX
        if let mark {
            mark.isHidden = givesWay
            mark.frame = NSRect(x: markX + (Theme.List.markSlot - mark.side) / 2, y: (middle - mark.side / 2).rounded(), width: mark.side, height: mark.side)
        }
        if givesWay { textX -= markRoom }
        var textRight = max(textX, right)
        if let bar {
            // The text keeps what it needs; the bar has the rest, a third at most.
            let room = max(0, right - textX)
            let width = min(Self.barMost, room * Self.barShare, max(0, room - text.width - Theme.List.rowInnerGap))
            bar.frame = NSRect(x: right - width, y: (middle - Theme.Dialog.barHeight / 2).rounded(), width: width, height: Theme.Dialog.barHeight)
            textRight = max(textX, bar.frame.minX - Theme.List.rowInnerGap)
        }
        textField.frame = NSRect(x: textX, y: (middle - text.height / 2).rounded(), width: textRight - textX, height: text.height)
    }
}

/// The mark of a bar, as the marks of the list's rows (`StateMark`, A914):
/// the web's turning arc (`Working`), or the red dot of a failure. Its
/// tooltip and its words for VoiceOver say which.
@MainActor
private final class WorkBarMark: NSView {
    let side: CGFloat
    private let state: AgentDot

    init(_ state: AgentDot) {
        self.state = state
        side = state == .working ? Theme.List.arc : Theme.List.dot
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        wantsLayer = true
        toolTip = state.label
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(state.label)
        if state == .working { addArc() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("WorkBarMark is made in code")
    }

    override var isFlipped: Bool { true }

    /// A ring at 28 percent with a quarter in `soft` that turns, still when
    /// the person asked for less motion.
    private func addArc() {
        let line = Theme.List.arcLine
        let path = CGPath(ellipseIn: bounds.insetBy(dx: line / 2, dy: line / 2), transform: nil)
        let track = CAShapeLayer()
        let head = CAShapeLayer()
        for (shape, color) in [(track, Theme.Color.soft.withAlphaComponent(Theme.List.arcTrackAlpha)), (head, Theme.Color.soft)] {
            shape.frame = bounds
            shape.path = path
            shape.fillColor = nil
            shape.lineWidth = line
            shape.strokeColor = color.cgColor
            layer?.addSublayer(shape)
        }
        head.strokeEnd = 0.25
        head.lineCap = .round
        guard Motion.moves else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = -2 * CGFloat.pi
        turn.duration = Theme.List.arcTurn
        turn.repeatCount = .infinity
        head.add(turn, forKey: "turn")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard state != .working else { return }
        Theme.Color.del.setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }
}

/// A button of a bar, as the quiet buttons of a failed row of the list
/// (A914): 12 in `soft` on `tint`, `text` on `press` under the pointer. A
/// click reports through `onPress` and changes nothing.
@MainActor
private final class WorkBarButton: HoverControl {
    init(title: String, identifier: String) {
        super.init()
        self.identifier = NSUserInterfaceItemIdentifier(identifier)
        self.title = title
        refresh()
    }

    func measuredWidth() -> CGFloat {
        shellTextSize(title, font: Theme.Font.ui(Theme.List.buttonSize)).width + 2 * Theme.List.buttonPaddingX
    }

    private func refresh() {
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: Theme.Font.ui(Theme.List.buttonSize), .foregroundColor: isHovered ? Theme.Color.text : Theme.Color.soft])
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        refresh()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        refresh()
    }

    override func draw(_ dirtyRect: NSRect) {
        (isHovered ? Theme.Color.hover : Theme.Color.hoverWash).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: Theme.List.buttonRadius, yRadius: Theme.List.buttonRadius).fill()
        super.draw(dirtyRect)
    }
}

// MARK: - Part 8 (card A805)

// The move items of the menu of the workspace header, and the bar of a
// workspace in `MOVING` (CONTRACTS-8.md section 9). The wiring (card A806)
// gives the hosts and opens the move sheet (card A804) on a pick.

/// One host record as the move items see it.
public struct MoveMenuHost: Equatable, Sendable {
    /// The ID of the host record of the app.
    public var recordID: String
    /// Its `Welcome.host_id` (`HostRecord.firstHostID`); empty until its
    /// first connection.
    public var hostID: String
    public var name: String
    /// The Local engine of this Mac.
    public var isLocal: Bool
    /// Its connection is ready now.
    public var connected: Bool
    /// Its `Welcome.features` holds `move` (3.4).
    public var hasMove: Bool

    public init(recordID: String, hostID: String, name: String, isLocal: Bool, connected: Bool, hasMove: Bool) {
        self.recordID = recordID
        self.hostID = hostID
        self.name = name
        self.isLocal = isLocal
        self.connected = connected
        self.hasMove = hasMove
    }
}

/// One move item of the menu of the workspace header.
public struct MoveMenuItem: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// An item of the submenu "Move to ▸": the title is the host name.
        case moveTo
        /// "Take offline": the target is the Local engine of this Mac.
        case takeOffline
        /// "Send back to <host>": the host of `came_from_host_id`.
        case sendBack
    }

    public var kind: Kind
    public var title: String
    /// The record of the target.
    public var targetRecordID: String
    /// False while a move runs in the app (one move at a time).
    public var isOn: Bool

    public init(kind: Kind, title: String, targetRecordID: String, isOn: Bool) {
        self.kind = kind
        self.title = title
        self.targetRecordID = targetRecordID
        self.isOn = isOn
    }
}

public enum WorkspaceMoveMenuID {
    /// The item "Move to" with its submenu.
    public static let moveTo = "workspace.moveTo"
    public static func moveToHost(_ recordID: String) -> String { "workspace.moveTo.\(recordID)" }
    public static let takeOffline = "workspace.takeOffline"
    public static let sendBack = "workspace.sendBack"
}

public enum WorkspaceMoveMenu {
    /// The move items for `workspace`, which is on the record `here`
    /// (section 9). Only for a workspace in `READY` on a host that is
    /// connected and has the feature `move`; else none.
    ///
    /// - `.moveTo`: one for each other record that is connected and has
    ///   `move`, the Local engine left out (it is "Take offline"), in the
    ///   order of `hosts`; the title is its name.
    /// - `.takeOffline` ("Take offline"): when `here` is not the Local
    ///   engine and the Local engine is connected and has `move`.
    /// - `.sendBack` ("Send back to <name>"): when `came_from_host_id` of
    ///   the workspace is the `hostID` of another record that is connected
    ///   and has `move`.
    ///
    /// Every item is off (`isOn` false) while `moveRuns`.
    public static func items(for workspace: BNWorkspace, on here: String, hosts: [MoveMenuHost], moveRuns: Bool) -> [MoveMenuItem] {
        guard workspace.state == .ready,
            let source = hosts.first(where: { $0.recordID == here }), source.connected, source.hasMove
        else { return [] }
        let on = !moveRuns
        var items: [MoveMenuItem] = []
        for host in hosts where host.recordID != here && !host.isLocal && host.connected && host.hasMove {
            items.append(MoveMenuItem(kind: .moveTo, title: host.name, targetRecordID: host.recordID, isOn: on))
        }
        if !source.isLocal, let local = hosts.first(where: { $0.isLocal && $0.connected && $0.hasMove }) {
            items.append(MoveMenuItem(kind: .takeOffline, title: "Take offline", targetRecordID: local.recordID, isOn: on))
        }
        if !workspace.cameFromHostID.isEmpty,
            let back = hosts.first(where: { $0.hostID == workspace.cameFromHostID && $0.recordID != here && $0.connected && $0.hasMove })
        {
            items.append(MoveMenuItem(kind: .sendBack, title: "Send back to \(back.name)", targetRecordID: back.recordID, isOn: on))
        }
        return items
    }

    /// The items as menu items, after a separator when `menu` has items:
    /// "Move to" (`WorkspaceMoveMenuID.moveTo`) with a submenu of the
    /// `.moveTo` items (each `WorkspaceMoveMenuID.moveToHost`), then "Take
    /// offline" and "Send back to <name>", each enabled as `isOn` says.
    /// Each item has a target and an action of its own, so
    /// `performActionForItem(at:)` picks it as a click does; a pick calls
    /// `pick` one time with its item. No item: `menu` as it was.
    @MainActor
    public static func add(_ items: [MoveMenuItem], to menu: NSMenu?, pick: @escaping @MainActor (MoveMenuItem) -> Void) -> NSMenu {
        let menu = menu ?? NSMenu()
        guard !items.isEmpty else { return menu }
        if !menu.items.isEmpty { menu.addItem(.separator()) }

        let moveTo = items.filter { $0.kind == .moveTo }
        if !moveTo.isEmpty {
            let parent = NSMenuItem(title: "Move to", action: nil, keyEquivalent: "")
            parent.identifier = NSUserInterfaceItemIdentifier(WorkspaceMoveMenuID.moveTo)
            let submenu = NSMenu(title: "Move to")
            submenu.autoenablesItems = false
            for item in moveTo {
                submenu.addItem(menuItem(item, id: WorkspaceMoveMenuID.moveToHost(item.targetRecordID), pick: pick))
            }
            parent.submenu = submenu
            let gate = MoveMenuParentTarget(isOn: moveTo.contains { $0.isOn })
            parent.target = gate
            parent.action = #selector(MoveMenuParentTarget.open)
            parent.representedObject = gate
            parent.isEnabled = gate.isOn
            menu.addItem(parent)

        }
        for item in items where item.kind != .moveTo {
            let id = item.kind == .takeOffline ? WorkspaceMoveMenuID.takeOffline : WorkspaceMoveMenuID.sendBack
            menu.addItem(menuItem(item, id: id, pick: pick))
        }
        return menu
    }

    @MainActor
    private static func menuItem(_ item: MoveMenuItem, id: String, pick: @escaping @MainActor (MoveMenuItem) -> Void) -> NSMenuItem {
        let target = MoveMenuTarget(item: item, pick: pick)
        let entry = NSMenuItem(title: item.title, action: #selector(MoveMenuTarget.fire), keyEquivalent: "")
        entry.identifier = NSUserInterfaceItemIdentifier(id)
        entry.target = target
        // `target` of a menu item is weak: the item holds its target here.
        entry.representedObject = target
        entry.isEnabled = item.isOn
        return entry
    }
}

/// The target of "Move to": it only says whether the item is on, as AppKit asks.
@MainActor
private final class MoveMenuParentTarget: NSObject, NSMenuItemValidation {
    let isOn: Bool

    init(isOn: Bool) {
        self.isOn = isOn
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { isOn }

    @objc func open() {}
}

/// The target of one move item: a pick calls `pick` once with its item.
@MainActor
private final class MoveMenuTarget: NSObject, NSMenuItemValidation {
    let item: MoveMenuItem
    let pick: @MainActor (MoveMenuItem) -> Void

    init(item: MoveMenuItem, pick: @escaping @MainActor (MoveMenuItem) -> Void) {
        self.item = item
        self.pick = pick
    }

    // AppKit asks this when the menu opens and overrides `isEnabled` of an item
    // that has a target; so a move that runs keeps the item off.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        item.isOn
    }

    @objc func fire() {
        guard item.isOn else { return }
        pick(item)
    }
}

/// A button of the bar of a workspace in `MOVING` (section 9).
public enum MoveBarButton: Equatable, Sendable {
    /// "Go on" (7.1).
    case goOn
    /// "Cancel the move" (7.9).
    case cancelMove
    /// "Try again": `move_in_finish` again (7.8).
    case tryAgain
    /// "Remove the half-made copy…" (7.9).
    case removeHalfMade
}

/// The bar of a workspace in `MOVING` (section 9).
public struct MoveBarModel: Equatable, Sendable {
    public var workspaceID: String
    public var text: String
    public var buttons: [MoveBarButton]
    /// The bar of the bytes, 0 to 1, in the app that runs the move; else `nil`.
    public var fraction: Double?

    public init(workspaceID: String, text: String, buttons: [MoveBarButton], fraction: Double?) {
        self.workspaceID = workspaceID
        self.text = text
        self.buttons = buttons
        self.fraction = fraction
    }

    /// The bar of `workspace`, or `nil` when it is not `MOVING`:
    ///
    /// - The move runs in this app (`running`): "Moving to <targetName>…",
    ///   the fraction of its bytes, no button.
    /// - A target row (step `MOVE_IN`) with an error: "The move stopped:
    ///   <message>", with "Try again" and "Remove the half-made copy…".
    /// - Else "Moving", with "Go on" and "Cancel the move" when
    ///   `bothConnected` (both hosts of the move are connected and this app
    ///   knows the other one), and no button otherwise.
    public static func make(_ workspace: BNWorkspace, running: MoveProgress?, targetName: String, bothConnected: Bool) -> MoveBarModel? {
        guard workspace.state == .moving else { return nil }
        let id = workspace.workspaceID
        if let running {
            let fraction = running.total == 0 ? 0 : min(1, Double(running.sent) / Double(running.total))
            return MoveBarModel(workspaceID: id, text: "Moving to \(targetName)…", buttons: [], fraction: fraction)
        }
        let message = workspace.error.message
        if workspace.step == .moveIn, !message.isEmpty || workspace.error.code != .unspecified {
            let text = message.isEmpty ? "The move stopped" : "The move stopped: \(message)"
            return MoveBarModel(workspaceID: id, text: text, buttons: [.tryAgain, .removeHalfMade], fraction: nil)
        }
        return MoveBarModel(workspaceID: id, text: "Moving", buttons: bothConnected ? [.goOn, .cancelMove] : [], fraction: nil)
    }
}

public enum MoveBarID {
    public static let text = "moveBar.text"
    public static let bar = "moveBar.bar"
    public static let goOn = "moveBar.goOn"
    public static let cancelMove = "moveBar.cancelMove"
    public static let tryAgain = "moveBar.tryAgain"
    public static let removeHalfMade = "moveBar.removeHalfMade"
}

/// The bar of a workspace in `MOVING`, in the place and the look of
/// `WorkspaceBarView` (`WorkspaceBarView.height`; card A926b, the dock's
/// look): the mark (the turning arc while it moves, the red dot when the
/// move stopped), the text, the web's bar of the bytes when `fraction` is
/// there, and the buttons of `buttons` in their order, each an `NSControl`
/// with its `MoveBarID`. A click sends its button through `onAction` and
/// changes nothing.
@MainActor
public final class MoveBarView: NSView {
    public var model: MoveBarModel {
        didSet { rebuild() }
    }
    public var onAction: ((MoveBarButton) -> Void)?

    private let parts = WorkBarParts()

    public init(model: MoveBarModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.surface.cgColor
        rebuild()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("this view is made in code")
    }

    override public var isFlipped: Bool { true }

    override public func layout() {
        super.layout()
        parts.layout(in: self)
    }

    private func rebuild() {
        // A target that stopped needs the owner: the red dot and the text in `text`.
        let stopped = model.buttons.contains(.tryAgain)
        let buttons = model.buttons.map { kind -> (title: String, id: String, action: @MainActor () -> Void) in
            let (title, id): (String, String) =
                switch kind {
                case .goOn: ("Go on", MoveBarID.goOn)
                case .cancelMove: ("Cancel the move", MoveBarID.cancelMove)
                case .tryAgain: ("Try again", MoveBarID.tryAgain)
                case .removeHalfMade: ("Remove the half-made copy…", MoveBarID.removeHalfMade)
                }
            return (title, id, { [weak self] in self?.onAction?(kind) })
        }
        parts.show(
            in: self, mark: stopped ? .error : .working, text: model.text, textID: MoveBarID.text, needsOwner: stopped, fraction: model.fraction,
            barID: MoveBarID.bar, buttons: buttons)
    }
}
