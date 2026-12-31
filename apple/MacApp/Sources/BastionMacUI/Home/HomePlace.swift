import AppKit
import BastionKit

// Part 22, card A2206 (CONTRACTS-22.md 6). Home turned on and off in a dock
// window, the web's `v11-home-mode.ts`: a place, not a tab. On: the Sidebar's
// Home and Needs you rows (through `HomeActions`), the house of the title bar,
// the command bar's "Home" and "Home: Needs you", ⇧⌘H. Off: a workspace picked
// (`leaveHome`), the search, the house or "Home" again, the Dashboard's tab
// asked for. Home is kept for the run of the window only: it is never saved,
// and an ordinary launch shows Overview before the window appears.
//
// While Home is on, the keyboard is in Home: none of it goes to a view that
// Home covers. When something gives the keyboard to such a view anyway (a new
// chat's composer, a file opened from the command bar, a terminal), the owner
// asked to see that view: Home goes and leaves the keyboard there.

@MainActor
final class HomePlace {
    private weak var owner: DockWindowController?
    let stage: HomeStage
    /// True while Home shows.
    private(set) var isOn = false
    /// What had the keyboard before Home came: it gets it back when Home goes, if it is still in the window.
    private weak var before: NSResponder?
    private var keyboardWatch: NSKeyValueObservation?
    /// Drops the clicks of the window for a double-click's time after Home goes (`holdClicks`).
    private var clickHold: Any?

    init(owner: DockWindowController, style: StyleModel) {
        self.owner = owner
        stage = HomeStage(dock: owner.dock, style: style)
        // Home moved in the window (the Sidebar resized or moved, the window resized): each card of "Needs you"
        // waits its delay anew, as the tab's do when their group moves (card A959e).
        stage.onMove = { [weak owner] in owner?.dashboard?.model.restartNeedsYouDelays() }
    }

    /// Shows Home on `page` (the page the Dashboard keeps when nil), or brings it forward there. Nothing in a window
    /// with no Dashboard, nor while a sheet covers the window.
    func show(page: DashboardPageID?) {
        guard let owner, let dashboard = owner.dashboard, !owner.root.hasSheet else { return }
        if owner.palette.isOpen { owner.palette.close() }
        if dashboard.isDetached {
            dashboard.returnToDock()
            guard !dashboard.isDetached else { return }
        }
        if let page { dashboard.model.page = page }
        guard !isOn else {
            dashboard.homeCameForward()
            return
        }
        isOn = true
        let window = owner.window
        before = Self.responder(window?.firstResponder)
        // Right over the dock: the title bar's parts, the status bar, the sheets and the command bar stay over Home.
        owner.root.addSubview(stage, positioned: .above, relativeTo: owner.dock)
        stage.place()
        // Placed first: the page is drawn once, at Home's size, never at its tab's.
        stage.hold(dashboard.view)
        owner.root.isHome = true
        owner.root.layoutSubtreeIfNeeded()
        dashboard.showInHome(true)
        window?.makeFirstResponder(stage)
        keyboardWatch = window?.observe(\.firstResponder, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.keyboardMoved() }
        }
        tell(true)
    }

    /// Leaves Home, if it is on: the workspace's tabs show again as they were, and the Dashboard's tab, when it is
    /// open, takes its view back. `restoringKeyboard`: what had the keyboard before Home gets it again.
    func leave(restoringKeyboard: Bool = true) {
        guard isOn, let owner else { return }
        isOn = false
        keyboardWatch = nil
        stage.release()
        stage.removeFromSuperview()
        owner.root.isHome = false
        owner.dashboard?.showInHome(false)
        // The keyboard was in Home (now out of the window): it goes back where it was. One the owner put elsewhere
        // since (the Sidebar, the command bar) stays there.
        let keyboard = owner.window?.firstResponder as? NSView
        let inHome = keyboard == nil || keyboard?.window == nil
        owner.dock.needsLayout = true
        owner.root.layoutSubtreeIfNeeded()
        if restoringKeyboard, inHome, let view = before as? NSView, view.window === owner.window, !view.isHiddenOrHasHiddenAncestor {
            owner.window?.makeFirstResponder(view)
        }
        before = nil
        holdClicks(in: owner.window)
        tell(false)
    }

    /// Home went: what it covered (a chat with its approval card) is now under the pointer. The second click of a
    /// double-click meant for Home must not land there, so the window's clicks wait one double-click's time.
    private func holdClicks(in window: NSWindow?) {
        guard let window else { return }
        if let clickHold { NSEvent.removeMonitor(clickHold) }
        let until = ProcessInfo.processInfo.systemUptime + NSEvent.doubleClickInterval
        clickHold = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown]) { [weak window] event in
            guard event.window === window, event.timestamp < until else { return event }
            return nil
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
            guard let self, let hold = self.clickHold else { return }
            NSEvent.removeMonitor(hold)
            self.clickHold = nil
        }
    }

    /// The house, ⇧⌘H and the command bar's "Home": Home on, on the page the Dashboard keeps, or off again.
    func toggle() {
        if isOn { leave() } else { show(page: nil) }
    }

    /// ⇧⌘H, in a window with a Dashboard and no sheet over it. False for any other key.
    func key(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.charactersIgnoringModifiers?.lowercased() == "h",
            event.modifierFlags.intersection([.command, .shift, .option, .control]) == [.command, .shift],
            let owner, owner.dashboard != nil, !owner.root.hasSheet
        else { return false }
        toggle()
        return true
    }

    /// After each placing of the dock's groups: Home follows the Sidebar.
    func placed() {
        guard isOn else { return }
        stage.place()
    }

    /// True for a view that Home covers now: one of the dock's, except the Sidebar's group beside Home.
    func covers(_ view: NSView) -> Bool {
        guard isOn, let dock = owner?.dock, view.isDescendant(of: dock) else { return false }
        // Home beside the Sidebar leaves its group uncovered; Home over the whole room covers it too.
        guard HomeStage.rect(in: dock) != dock.rootRect, let id = HomeStage.sidebarGroup(in: dock), let side = dock.groupView(id) else { return true }
        return !view.isDescendant(of: side)
    }

    /// The keyboard went to a view Home covers: the owner asked to see it.
    private func keyboardMoved() {
        guard let view = owner?.window?.firstResponder as? NSView, covers(view) else { return }
        leave(restoringKeyboard: false)
    }

    /// The control that has the keyboard: a field's editor stands for its field.
    private static func responder(_ responder: NSResponder?) -> NSResponder? {
        if let editor = responder as? NSTextView, editor.isFieldEditor, let field = editor.delegate as? NSResponder { return field }
        return responder
    }

    /// Tells the window's views (the Sidebar lights its Home row).
    private func tell(_ on: Bool) {
        NotificationCenter.default.post(name: HomeEvents.didChange, object: owner?.window, userInfo: [HomeEvents.onKey: on])
    }
}
