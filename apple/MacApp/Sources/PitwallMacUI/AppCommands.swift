import AppKit

// Card A962b. The items of the app's menu that act on its model, and when
// they may (they were main.swift's `Commands`; main.swift puts them in its
// menus). The tour plays on a sample in a window of its own, the app's window
// hidden behind it (`TourPresenter`): a shortcut must not reach the owner's
// real terminals and hosts there. So while a tour plays, or while another
// window than the app's has the keyboard (Settings, the tour's), every item
// that acts on the model is off; Copy, Paste and Select All go to the text of
// the window in front alone; and ⌘W closes that window, which ends the tour.

@MainActor
public final class AppCommands: NSObject, NSMenuItemValidation {
    /// The items, as the menus show them.
    public enum Command: CaseIterable, Sendable {
        case agents, workspaces, newChat, newTerminal, closeTerminal, nextUnread, usage, archive
        case copy, paste, selectAll, nextTerminal, previousTerminal, getStarted, playTour
    }

    public let model: AppModel
    /// The theme of the tour's window.
    private let style: StyleModel
    /// The window with the keyboard. A test gives its own: its windows are never on the screen.
    var keyWindow: @MainActor () -> NSWindow? = { NSApp.keyWindow }

    public init(model: AppModel, style: StyleModel) {
        self.model = model
        self.style = style
    }

    /// The item of `command`, its target this object.
    public func item(_ command: Command) -> NSMenuItem {
        func make(_ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = self
            return item
        }
        switch command {
        case .agents: return make("Agents…", #selector(showAgents(_:)), "")
        case .workspaces: return make("Workspaces", #selector(toggleWorkspaces(_:)), "l", [.command, .shift])
        case .newChat: return make("New Chat", #selector(newChat(_:)), "n")
        case .newTerminal: return make("New Terminal", #selector(newTerminal(_:)), "t")
        case .closeTerminal: return make(Self.closeTerminalTitle, #selector(closeTerminal(_:)), "w")
        case .nextUnread: return NextUnreadMenu.makeItem(target: self, action: #selector(nextUnread(_:)))
        case .usage: return make("Usage", #selector(showUsage(_:)), "u", [.command, .shift])
        case .archive: return make("Archive Workspace…", #selector(archiveWorkspace(_:)), "")
        case .copy: return make("Copy", #selector(copySelection(_:)), "c")
        case .paste: return make("Paste", #selector(pasteText(_:)), "v")
        case .selectAll: return make("Select All", #selector(selectEverything(_:)), "a")
        case .nextTerminal: return make("Next Terminal", #selector(nextTab(_:)), "]", [.command, .shift])
        case .previousTerminal: return make("Previous Terminal", #selector(previousTab(_:)), "[", [.command, .shift])
        case .getStarted: return make("Get Started", #selector(showGetStarted(_:)), "")
        case .playTour: return make(TourText.menuItem, #selector(playTour(_:)), "")
        }
    }

    static let closeTerminalTitle = "Close Terminal"
    static let closeWindowTitle = "Close Window"

    // MARK: When

    /// True when the items may act on the model: no tour plays, and the keyboard is in the app's window, in a
    /// sheet or a child window of it, or in no window.
    public var modelMayAct: Bool {
        guard TourPresenter.current == nil else { return false }
        var window = keyWindow()
        while let key = window {
            if key === model.host.window { return true }
            window = key.sheetParent ?? key.parent
        }
        return keyWindow() == nil
    }

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let mayAct = modelMayAct
        switch item.action {
        case #selector(copySelection(_:)), #selector(pasteText(_:)), #selector(selectEverything(_:)):
            guard !mayAct, let action = Self.textAction(of: item.action) else { return true }
            return textTarget(action) != nil
        case #selector(closeTerminal(_:)):
            // ⌘W closes the window in front when it is not the app's: the tour's ends the tour.
            item.title = mayAct ? Self.closeTerminalTitle : Self.closeWindowTitle
            return mayAct || TourPresenter.current != nil || keyWindow()?.styleMask.contains(.closable) == true
        default:
            break
        }
        guard mayAct else { return false }
        switch item.action {
        case #selector(nextUnread(_:)): return model.hasNextUnread
        case #selector(showUsage(_:)): return AppModel.usageIsBuilt
        case #selector(archiveWorkspace(_:)):
            // Off for a workspace that cannot be archived now; the tooltip says why.
            item.toolTip = model.archive.blocked
            return model.archive.blocked == nil
        default: return true
        }
    }

    // MARK: What

    @objc func newTerminal(_ sender: Any?) {
        guard modelMayAct else { return }
        model.addTab()
    }

    @objc func closeTerminal(_ sender: Any?) {
        if let tour = TourPresenter.current {
            tour.end()
            return
        }
        guard modelMayAct else {
            keyWindow()?.performClose(sender)
            return
        }
        guard let id = model.selectedTerminalID else { return }
        Task { await model.closeTerminal(id) }
    }

    // The Edit menu works on the text that has the keyboard (the composer of the chat, a field of a sheet), and on
    // the terminal of the app's window else. In another window, on what has the keyboard there alone.
    @objc func copySelection(_ sender: Any?) { edit(#selector(NSText.copy(_:)), sender) { $0.copySelection() } }
    @objc func pasteText(_ sender: Any?) { edit(#selector(NSText.paste(_:)), sender) { $0.paste() } }
    @objc func selectEverything(_ sender: Any?) { edit(#selector(NSText.selectAll(_:)), sender) { $0.selectAll() } }

    @objc func newChat(_ sender: Any?) {
        guard modelMayAct else { return }
        guard let selected = model.work.selected else {
            NSSound.beep()
            return
        }
        Task { await model.chat.newChat(inWorkspace: selected.workspace.workspaceID, onHost: selected.hostID) }
    }

    // Part 6 (card A35).
    @objc func nextUnread(_ sender: Any?) { if modelMayAct { model.showNextUnread() } }
    @objc func showUsage(_ sender: Any?) { if modelMayAct { model.usage.open() } }
    @objc func archiveWorkspace(_ sender: Any?) { if modelMayAct { model.archive.open() } }
    // Part 5 (card A42): the agents sheet (CONTRACTS-5.md 18.4).
    @objc func showAgents(_ sender: Any?) { if modelMayAct { model.openAgentsSheet() } }
    // Card A940. The onboarding's tab comes back.
    @objc func showGetStarted(_ sender: Any?) { if modelMayAct { model.showGetStarted() } }
    /// The list of the workspaces: its tab comes forward.
    @objc func toggleWorkspaces(_ sender: Any?) { if modelMayAct { model.toggleWorkspaceList() } }
    @objc func nextTab(_ sender: Any?) { if modelMayAct { model.selectNeighbor(1) } }
    @objc func previousTab(_ sender: Any?) { if modelMayAct { model.selectNeighbor(-1) } }
    // Card A962. Help → Play the Tour, and the Dev menu's item.
    @objc func playTour(_ sender: Any?) { if modelMayAct { startTour(handOff: false) } }

    /// The tour on the sample, in place of the window; from "Get started", its tab closes into the chat first.
    /// "Start your first agent" goes on in the app's window (`AppModel.startFirstAgent`).
    public func startTour(handOff: Bool) {
        let project = model.work.selected?.project?.name
        do {
            try TourPresenter.play(
                over: model.host.window, style: style, destination: project.map { TourText.destination(project: $0, mac: nil) }, handOff: handOff
            ) { [model] in model.startFirstAgent() }
        } catch {
            NSLog("Pitwall: the tour did not start: %@", "\(error)")
        }
    }

    /// An action of the Edit menu: to the text view that has the keyboard, else to the model, in the app's window;
    /// elsewhere to the responder chain of the window in front, never to the model.
    private func edit(_ action: Selector, _ sender: Any?, model act: (AppModel) -> Void) {
        guard modelMayAct else {
            if let target = textTarget(action) { NSApp.sendAction(action, to: target, from: sender) }
            return
        }
        if let text = keyWindow()?.firstResponder as? NSText, text.tryToPerform(action, with: sender) { return }
        act(model)
    }

    /// What takes `action` in the window with the keyboard: its first responder or one after it, up to the window.
    private func textTarget(_ action: Selector) -> NSResponder? {
        var responder = keyWindow()?.firstResponder
        while let next = responder {
            if next.responds(to: action) { return next }
            responder = next.nextResponder
        }
        return nil
    }

    private static func textAction(of action: Selector?) -> Selector? {
        switch action {
        case #selector(copySelection(_:)): #selector(NSText.copy(_:))
        case #selector(pasteText(_:)): #selector(NSText.paste(_:))
        case #selector(selectEverything(_:)): #selector(NSText.selectAll(_:))
        default: nil
        }
    }
}

extension AppModel {
    /// Card A962b. "Start your first agent", the tour's last button, in the app's window again: the keyboard goes
    /// to the composer of a chat of the workspace in front, its tab brought forward (the chat in front, else the
    /// workspace's first); a workspace with no chat gets a new one, whose composer takes the keyboard. With no host
    /// ready, Get started opens at its machine step; with a host and no workspace, at its project step.
    public func startFirstAgent() {
        guard let selected = work.selected, chat.isReady(selected.hostID) else {
            showGetStarted()
            if work.selected == nil, getStarted.model.isDone(.machine) {
                getStarted.send(.open(.project))
            } else if getStarted.model.progress.current == .welcome {
                // "Set up Pitwall": the setup begins, at its machine step.
                getStarted.send(.next)
            } else {
                getStarted.send(.open(.machine))
            }
            return
        }
        let workspaceID = selected.workspace.workspaceID
        let chats = chat.chats(ofWorkspace: workspaceID, onHost: selected.hostID)
        guard let target = chats.first(where: { $0.chatID == chat.shown?.chatID }) ?? chats.first else {
            Task { await chat.newChat(inWorkspace: workspaceID, onHost: selected.hostID) }
            return
        }
        // Its tab in front of its group, over a terminal or a file the person opened there.
        if let dock = (host as? DockAppHost)?.controller.dock {
            let panel = DockChatHost.panelID(target.chatID)
            if let group = dock.model.group(holding: panel), group.active != panel { dock.change { $0.add(panel, to: group.id) } }
        }
        showChat(target.chatID, inWorkspace: workspaceID)
    }
}
