import AppKit

// Card A962b. The items of the app's menu that act on its model, and when
// they may (they were main.swift's `Commands`; main.swift puts them in its
// menus). The tour plays on a sample in a window of its own, the app's window
// hidden behind it (`TourPresenter`): a shortcut must not reach the owner's
// real terminals and hosts there. So while a tour plays every item that acts
// on the model is off. While the tour plays, or while another window than the
// app's has the keyboard (Settings, the tour's), Copy, Paste and Select All go
// to the window in front alone, and ⌘W closes that window: the tour's ends
// the tour. Card A962c (the lead's decision): with another window in front
// and no tour, the other items act as before, the app's window brought
// forward first.
//
// Part 22, card A2206. "Home" (⇧⌘H): Home on in the app's window, or off
// again, as the house of its title bar (CONTRACTS-22.md 6.2). The window
// takes the key itself too (`HomePlace.key`), so it works in every dock
// window, the fixture's included.

@MainActor
public final class AppCommands: NSObject, NSMenuItemValidation {
    /// The items, as the menus show them.
    public enum Command: CaseIterable, Sendable {
        case agents, workspaces, newChat, newTerminal, toggleTerminal, closeTerminal, nextUnread, usage, archive
        case copy, paste, selectAll, nextTerminal, previousTerminal, getStarted, playTour
        case home
    }

    public let model: AppModel
    /// The theme of the tour's window.
    private let style: StyleModel
    /// The window with the keyboard. A test gives its own: its windows are never on the screen.
    var keyWindow: @MainActor () -> NSWindow? = { NSApp.keyWindow }
    /// Brings the app's window forward, before an item acts with another window in front. A test records it.
    var bringForward: @MainActor (NSWindow) -> Void = { $0.makeKeyAndOrderFront(nil) }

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
        case .toggleTerminal: return make("Toggle Terminal", #selector(toggleTerminal(_:)), "j")
        case .closeTerminal: return make(Self.closeTerminalTitle, #selector(closeTerminal(_:)), "w")
        case .nextUnread: return NextUnreadMenu.makeItem(target: self, action: #selector(nextUnread(_:)))
        case .usage: return make("Usage", #selector(showUsage(_:)), "u", [.command, .shift])
        case .archive: return make(ArchiveController.title, #selector(archiveWorkspace(_:)), "")
        case .copy: return make("Copy", #selector(copySelection(_:)), "c")
        case .paste: return make("Paste", #selector(pasteText(_:)), "v")
        case .selectAll: return make("Select All", #selector(selectEverything(_:)), "a")
        case .nextTerminal: return make("Next Terminal", #selector(nextTab(_:)), "]", [.command, .shift])
        case .previousTerminal: return make("Previous Terminal", #selector(previousTab(_:)), "[", [.command, .shift])
        case .getStarted: return make("Get Started", #selector(showGetStarted(_:)), "")
        case .playTour: return make(TourText.menuItem, #selector(playTour(_:)), "")
        case .home: return make(HomeText.title, #selector(toggleHome(_:)), "h", [.command, .shift])
        }
    }

    static let closeTerminalTitle = "Close Terminal"
    static let closeWindowTitle = "Close Window"

    // MARK: When

    /// True when the items may act on the model: no tour plays in place of the app's window.
    public var modelMayAct: Bool { TourPresenter.current == nil }

    /// The keyboard is in the app's window, in a sheet or a child window of it, or in no window.
    public var appIsInFront: Bool {
        var window = keyWindow()
        while let key = window {
            if key === model.host.window { return true }
            window = key.sheetParent ?? key.parent
        }
        return keyWindow() == nil
    }

    /// What ⌘W closes now: the tour (its window, or no window, has the keyboard), the selected terminal of the
    /// app's window in front, or the window in front.
    private enum Closing {
        case tour(TourPresenter), terminal, window(NSWindow?)
    }

    private var closing: Closing {
        let key = keyWindow()
        if let tour = TourPresenter.current {
            return key == nil || key === tour.tour.window.window ? .tour(tour) : .window(key)
        }
        return appIsInFront ? .terminal : .window(key)
    }

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(copySelection(_:)), #selector(pasteText(_:)), #selector(selectEverything(_:)):
            guard !modelMayAct || !appIsInFront, let action = Self.textAction(of: item.action) else { return true }
            return textTarget(action) != nil
        case #selector(closeTerminal(_:)):
            switch closing {
            case .terminal:
                item.title = Self.closeTerminalTitle
                return true
            case .tour:
                item.title = Self.closeWindowTitle
                return true
            case .window(let window):
                item.title = Self.closeWindowTitle
                return window?.styleMask.contains(.closable) == true
            }
        default:
            break
        }
        guard modelMayAct else { return false }
        switch item.action {
        case #selector(nextUnread(_:)): return model.hasNextUnread
        case #selector(showUsage(_:)): return AppModel.usageIsBuilt
        case #selector(toggleHome(_:)): return dockWindow?.dashboard != nil
        case #selector(archiveWorkspace(_:)):
            // Off for a workspace that cannot be archived now; the tooltip says why.
            item.toolTip = model.archive.blocked
            return model.archive.blocked == nil
        default: return true
        }
    }

    /// An item that acts on the model: never while a tour plays; with another window in front, the app's window
    /// comes forward first.
    private func act(_ body: () -> Void) {
        guard modelMayAct else { return }
        if !appIsInFront, let window = model.host.window { bringForward(window) }
        body()
    }

    // MARK: What

    @objc func newTerminal(_ sender: Any?) { act { model.addTab() } }
    @objc func toggleTerminal(_ sender: Any?) { act { model.toggleTerminal() } }

    @objc func closeTerminal(_ sender: Any?) {
        switch closing {
        case .tour(let tour): tour.end()
        case .window(let window): window?.performClose(sender)
        case .terminal:
            guard let id = model.selectedTerminalID else { return }
            Task { await model.closeTerminal(id) }
        }
    }

    // The Edit menu works on the text that has the keyboard (the composer of the chat, a field of a sheet), and on
    // the terminal of the app's window else. In another window, on what has the keyboard there alone.
    @objc func copySelection(_ sender: Any?) { edit(#selector(NSText.copy(_:)), sender) { $0.copySelection() } }
    @objc func pasteText(_ sender: Any?) { edit(#selector(NSText.paste(_:)), sender) { $0.paste() } }
    @objc func selectEverything(_ sender: Any?) { edit(#selector(NSText.selectAll(_:)), sender) { $0.selectAll() } }

    @objc func newChat(_ sender: Any?) {
        act {
            guard let selected = model.work.selected else {
                NSSound.beep()
                return
            }
            Task { await model.chat.newChat(inWorkspace: selected.workspace.workspaceID, onHost: selected.hostID) }
        }
    }

    // Part 6 (card A35).
    @objc func nextUnread(_ sender: Any?) { act { model.showNextUnread() } }
    @objc func showUsage(_ sender: Any?) { act { model.usage.open() } }
    @objc func archiveWorkspace(_ sender: Any?) { act { model.archive.open() } }
    // Part 5 (card A42): the agents sheet (CONTRACTS-5.md 18.4).
    @objc func showAgents(_ sender: Any?) { act { model.openAgentsSheet() } }
    // Card A940. The onboarding's tab comes back.
    @objc func showGetStarted(_ sender: Any?) { act { model.showGetStarted() } }
    /// The list of the workspaces: its tab comes forward.
    @objc func toggleWorkspaces(_ sender: Any?) { act { model.toggleWorkspaceList() } }
    @objc func nextTab(_ sender: Any?) { act { model.selectNeighbor(1) } }
    @objc func previousTab(_ sender: Any?) { act { model.selectNeighbor(-1) } }
    // Card A962. Help → Play the Tour, and the Dev menu's item.
    @objc func playTour(_ sender: Any?) { act { startTour(handOff: false) } }
    // Part 22, card A2206. Home in the app's window, or off again.
    @objc func toggleHome(_ sender: Any?) { act { dockWindow?.home.toggle() } }

    /// The app's dock window.
    private var dockWindow: DockWindowController? { (model.host as? DockAppHost)?.controller }

    /// The tour on the sample, in place of the window; from "Get started", its tab closes into the chat first.
    /// "Start your first agent" goes on in the app's window (`AppModel.startFirstAgent`).
    public func startTour(handOff: Bool) {
        let destination = TourDestination(model)
        // A project awaiting its first workspace is a hint, never a destination for Start.
        let line = destination?.line ?? TourDestination.reviewLine(model.getStarted)
        do {
            try TourPresenter.play(
                over: model.host.window, style: style, destination: line, handOff: handOff
            ) { [model] in model.startFirstAgent(at: destination) }
        } catch {
            NSLog("Bastion: the tour did not start: %@", "\(error)")
        }
    }

    /// An action of the Edit menu: to the text view that has the keyboard, else to the model, in the app's window;
    /// elsewhere, or while a tour plays, to the responder chain of the window in front, never to the model.
    private func edit(_ action: Selector, _ sender: Any?, model act: (AppModel) -> Void) {
        guard modelMayAct, appIsInFront else {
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

/// The real window can receive a different workspace or reconnect while the sample is in front.
private struct TourDestination: Equatable {
    let mac: LiveMachineTarget
    let generation: Int
    let epoch: UInt32
    let organizationID: Data
    let projectID: Data
    let projectCreated: UInt64
    let workspaceID: Data
    let workspaceCreated: UInt64
    let line: String

    @MainActor init?(_ app: AppModel) {
        guard let selected = app.work.selected, let project = selected.project, !project.chief,
              !project.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              project.name.rangeOfCharacter(from: .controlCharacters) == nil,
              let mac = LiveMachineTarget.resolve(selected.hostID, in: app),
              let generation = app.dashboardGeneration(selected.hostID),
              let host = app.hosts[selected.hostID], let epoch = host.state.epoch else { return nil }
        let workspace = selected.workspace
        guard workspace.state == .ready, workspace.archivedMs == 0, !workspace.workspaceID.isEmpty, !project.projectID.isEmpty,
              workspace.projectID.utf8.elementsEqual(project.projectID.utf8),
              host.work.projects.filter({ $0.projectID == project.projectID }).count == 1,
              host.work.workspaces.filter({ $0.workspaceID == workspace.workspaceID }).count == 1,
              app.chat.hostID(ofWorkspace: workspace.workspaceID) == selected.hostID,
              app.chat.movedReason(ofWorkspace: workspace.workspaceID, onHost: selected.hostID) == nil
        else { return nil }
        self.mac = mac
        self.generation = generation
        self.epoch = epoch
        organizationID = Data(project.organizationID.utf8)
        projectID = Data(project.projectID.utf8)
        projectCreated = project.createdMs
        workspaceID = Data(workspace.workspaceID.utf8)
        workspaceCreated = workspace.createdMs
        line = TourText.destination(project: project.name, mac: Self.displayName(mac))
    }

    @MainActor static func reviewLine(_ setup: GetStartedController) -> String? {
        guard let target = GetStartedFirstWorkspace(setup), target == setup.firstWorkspace else { return nil }
        return TourText.reviewWorkspace(project: target.project.name, mac: displayName(target.mac))
    }

    /// Old records can have the network address as their display name.
    private static func displayName(_ mac: LiveMachineTarget) -> String? {
        let name = mac.record.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.rangeOfCharacter(from: .controlCharacters) == nil,
              !name.contains(where: { ".:/@\\".contains($0) }) else { return nil }
        if case .webSocket(let url) = mac.record.endpoint, name.lowercased() == url.host?.lowercased() { return nil }
        return name
    }
}

extension AppModel {
    /// Card A962b. "Start your first agent", the tour's last button, in the app's window again: the keyboard goes
    /// to the composer of a chat of the workspace in front, its tab brought forward (the chat in front, else the
    /// workspace's first); a workspace with no chat gets a new one, whose composer takes the keyboard. With no host
    /// ready, Get started opens at its machine step; with a host and no workspace, at its project step.
    public func startFirstAgent() {
        startFirstAgent(at: TourDestination(self))
    }

    fileprivate func startFirstAgent(at destination: TourDestination?) {
        guard TourPresenter.current == nil else { return }
        guard let selected = work.selected, chat.isReady(selected.hostID) else {
            showGetStarted()
            if work.selected == nil, getStarted.model.isDone(.machine) {
                getStarted.send(.open(.project))
            } else if getStarted.model.progress.current == .welcome {
                // "Set up Bastion": the setup begins, at its machine step.
                getStarted.send(.next)
            } else {
                getStarted.send(.open(.machine))
            }
            return
        }
        guard let destination, destination == TourDestination(self) else { return }
        let workspaceID = selected.workspace.workspaceID
        let chats = chat.chats(ofWorkspace: workspaceID, onHost: selected.hostID)
        guard let target = chats.first(where: { $0.chatID == chat.shown?.chatID }) ?? chats.first else {
            Task {
                guard destination == TourDestination(self), TourPresenter.current == nil,
                      chat.chats(ofWorkspace: workspaceID, onHost: selected.hostID).isEmpty else { return }
                await chat.newChat(inWorkspace: workspaceID, onHost: selected.hostID)
            }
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
