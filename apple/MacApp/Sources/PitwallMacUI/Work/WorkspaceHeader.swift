import AppKit
import PitwallKit

// Card A13. What the header of the window says about the selected workspace,
// and the bar under it while the workspace is not ready. ARCHITECTURE.md
// section 20 (option A: a chip in the header says where the code runs).

public enum WorkspaceHeader {
    /// The title of the window: the name of the workspace, or "New
    /// workspace" while it has none.
    public static func title(_ workspace: PWWorkspace) -> String {
        workspace.name.isEmpty ? "New workspace" : workspace.name
    }

    /// The line beside the title: the name of the project, then the branch
    /// when there is one, then "port <n>" when the workspace has a port
    /// block, joined with " · ". For example "ide · caracas-2 · port 41010".
    public static func subtitle(_ workspace: PWWorkspace, project: PWProject?) -> String {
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
    public static func apply(to model: ShellModel, workspace: PWWorkspace, project: PWProject?, hostID: String) -> ShellModel {
        var model = model
        model.title = title(workspace)
        model.subtitle = subtitle(workspace, project: project)
        model.headerHostID = hostID
        return model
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
    public static func archiving(_ workspace: PWWorkspace) -> WorkspaceBarModel? {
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
    public static func make(_ workspace: PWWorkspace) -> WorkspaceBarModel? {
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

/// A bar of `WorkspaceBarView.height` points: a dot in the color of the
/// status (`RailBuilder.colorHex`), the text, and the two buttons when
/// `canRetry` is true.
@MainActor
public final class WorkspaceBarView: NSView {
    public static let height: CGFloat = 36

    private let dotView = NSView()
    private let textField = shellLabel("", font: Theme.Font.ui(Theme.Metric.headerMetaSize), color: Theme.Color.body)
    private var retryButton: NSButton?
    private var discardButton: NSButton?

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
        let padding = Theme.Metric.headerPadding
        let dot = Theme.Metric.railDot
        let gap: CGFloat = 8

        var right = bounds.width - padding
        if let discardButton {
            let size = buttonSize(discardButton)
            discardButton.frame = NSRect(
                x: right - size.width, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
            right -= size.width + 6
        }
        if let retryButton {
            let size = buttonSize(retryButton)
            retryButton.frame = NSRect(
                x: right - size.width, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
            right -= size.width + 6
        }

        let textLeft = padding + dot + gap
        let textRight = max(textLeft, right - gap)
        let textSize = fittedSize(textField)
        textField.frame = NSRect(
            x: textLeft, y: (bounds.height - textSize.height) / 2, width: textRight - textLeft, height: textSize.height)
        dotView.frame = NSRect(x: padding, y: (bounds.height - dot) / 2, width: dot, height: dot)
    }

    private func rebuild() {
        for view in subviews {
            view.removeFromSuperview()
        }
        retryButton = nil
        discardButton = nil

        dotView.wantsLayer = true
        dotView.layer?.backgroundColor = (NSColor(hexString: RailBuilder.colorHex(model.status)) ?? Theme.Color.mute).cgColor
        dotView.layer?.cornerRadius = Theme.Metric.railDot / 2
        addSubview(dotView)

        textField.stringValue = model.text
        textField.identifier = NSUserInterfaceItemIdentifier(WorkspaceBarID.text)
        addSubview(textField)

        if model.canRetry {
            let retry = BarButton(title: "Try again", identifier: WorkspaceBarID.retry)
            retry.onClick = { [weak self] in
                guard let self else { return }
                self.onAction?(.retry(workspaceID: self.model.workspaceID))
            }
            addSubview(retry)
            retryButton = retry

            guard model.canDiscard else {
                needsLayout = true
                return
            }
            let discard = BarButton(title: "Discard", identifier: WorkspaceBarID.discard)
            discard.onClick = { [weak self] in
                guard let self else { return }
                self.onAction?(.discard(workspaceID: self.model.workspaceID))
            }
            addSubview(discard)
            discardButton = discard
        }

        needsLayout = true
    }

    private func buttonSize(_ button: NSButton) -> NSSize {
        let width = shellTextSize(button.title, font: Theme.Font.ui(Theme.Metric.headerMetaSize)).width
        return NSSize(width: width + 16, height: 22)
    }
}

/// A plain button of the bar. A click reports through `onClick` and changes
/// nothing.
@MainActor
private final class BarButton: NSButton {
    var onClick: (() -> Void)?

    init(title: String, identifier: String) {
        super.init(frame: .zero)
        self.identifier = NSUserInterfaceItemIdentifier(identifier)
        isBordered = false
        wantsLayer = true
        focusRingType = .none
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: Theme.Font.ui(Theme.Metric.headerMetaSize),
            .foregroundColor: Theme.Color.soft,
        ])
        layer?.backgroundColor = Theme.Color.raised.cgColor
        layer?.cornerRadius = 6
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("BarButton is made in code")
    }

    @objc private func fire() {
        onClick?()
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
    public static func items(for workspace: PWWorkspace, on here: String, hosts: [MoveMenuHost], moveRuns: Bool) -> [MoveMenuItem] {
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
    public static func make(_ workspace: PWWorkspace, running: MoveProgress?, targetName: String, bothConnected: Bool) -> MoveBarModel? {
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
/// `WorkspaceBarView` (`WorkspaceBarView.height`): a dot, the text, the
/// bar of the bytes when `fraction` is there, and the buttons of `buttons`
/// in their order, each an `NSControl` with its `MoveBarID`. A click sends
/// its button through `onAction` and changes nothing.
@MainActor
public final class MoveBarView: NSView {
    public var model: MoveBarModel {
        didSet { rebuild() }
    }
    public var onAction: ((MoveBarButton) -> Void)?

    private let dotView = NSView()
    private let textField = shellLabel("", font: Theme.Font.ui(Theme.Metric.headerMetaSize), color: Theme.Color.body)
    private let track = NSView()
    private let fill = NSView()
    private var buttons: [NSButton] = []

    private static let barWidth: CGFloat = 160
    private static let barHeight: CGFloat = 6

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
        let padding = Theme.Metric.headerPadding
        let dot = Theme.Metric.railDot
        let gap: CGFloat = 8

        var right = bounds.width - padding
        for button in buttons.reversed() {
            let width = shellTextSize(button.title, font: Theme.Font.ui(Theme.Metric.headerMetaSize)).width + 16
            button.frame = NSRect(x: right - width, y: (bounds.height - 22) / 2, width: width, height: 22)
            right -= width + 6
        }

        dotView.frame = NSRect(x: padding, y: (bounds.height - dot) / 2, width: dot, height: dot)
        let textLeft = padding + dot + gap
        var textRight = max(textLeft, right - gap)
        if model.fraction != nil {
            // The bar of the bytes sits after the text, and gives way when it is narrow.
            let barWidth = min(Self.barWidth, max(0, (textRight - textLeft) / 3))
            textRight -= barWidth + gap
            track.frame = NSRect(
                x: textRight + gap, y: (bounds.height - Self.barHeight) / 2, width: barWidth, height: Self.barHeight)
            fill.frame = NSRect(x: 0, y: 0, width: barWidth * CGFloat(model.fraction ?? 0), height: Self.barHeight)
        }
        let textSize = fittedSize(textField)
        textField.frame = NSRect(
            x: textLeft, y: (bounds.height - textSize.height) / 2, width: max(0, textRight - textLeft), height: textSize.height)
    }

    private func rebuild() {
        for view in subviews { view.removeFromSuperview() }
        buttons = []

        // The status colors of the rail: setting up while it runs, failed when it stopped.
        let stopped = model.buttons.contains(.tryAgain)
        dotView.wantsLayer = true
        dotView.layer?.backgroundColor =
            (NSColor(hexString: RailBuilder.colorHex(stopped ? .failed : .settingUp)) ?? Theme.Color.mute).cgColor
        dotView.layer?.cornerRadius = Theme.Metric.railDot / 2
        addSubview(dotView)

        textField.stringValue = model.text
        textField.identifier = NSUserInterfaceItemIdentifier(MoveBarID.text)
        addSubview(textField)

        if model.fraction != nil {
            track.wantsLayer = true
            track.layer?.backgroundColor = Theme.Color.lineStrong.cgColor
            track.layer?.cornerRadius = Self.barHeight / 2
            track.identifier = NSUserInterfaceItemIdentifier(MoveBarID.bar)
            track.setAccessibilityElement(true)
            track.setAccessibilityRole(.progressIndicator)
            track.setAccessibilityLabel(model.text)
            track.setAccessibilityValue("\(Int(((model.fraction ?? 0) * 100).rounded())) percent")
            fill.wantsLayer = true
            fill.layer?.backgroundColor = Theme.Color.blue.cgColor
            fill.layer?.cornerRadius = Self.barHeight / 2
            track.addSubview(fill)
            addSubview(track)
        }

        for kind in model.buttons {
            let (title, id): (String, String) =
                switch kind {
                case .goOn: ("Go on", MoveBarID.goOn)
                case .cancelMove: ("Cancel the move", MoveBarID.cancelMove)
                case .tryAgain: ("Try again", MoveBarID.tryAgain)
                case .removeHalfMade: ("Remove the half-made copy…", MoveBarID.removeHalfMade)
                }
            let button = BarButton(title: title, identifier: id)
            button.onClick = { [weak self] in self?.onAction?(kind) }
            addSubview(button)
            buttons.append(button)
        }
        needsLayout = true
    }
}
