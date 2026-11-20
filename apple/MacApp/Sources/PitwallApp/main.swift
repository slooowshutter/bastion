import AppKit
import PitwallKit
import PitwallMacUI

// The program of the Mac app. Its window is the dock window of Graphite Dock
// (v11), the only one since card A920.
//
//   PitwallApp                                 the app: it starts the Local engine and shows it in the dock window. The
//                                              layout of each workspace is kept in the folder dock/ beside the host file
//                                              (with --root: <folder>/dock)
//   PitwallApp --dock                          accepted, and changes nothing: the dock window is the default (cards A911, A919)
//   PitwallApp --engine-bin <folder>           where `pitwalld` and `pitwall` are (default: Contents/Helpers of the bundle, else beside this program)
//   PitwallApp --root <folder>                 another folder for the Local engine and the host file, for a try.
//   PitwallApp --root <folder> --window-dump   in a try: `kill -USR1` writes the window that is open into <folder>/window.png,
//                                              and window.txt (mode 0600)
//   PitwallApp --background                    the window opens behind the other apps (also with --fixture)
//   PitwallApp --add-host <name> --url ws://<tailnet name>:<port>/v1/socket --pair <file>
//                                              adds a host and ends. <file> holds the two lines that
//                                              `pitwall token new` printed on that host. With --root: into that folder
//   PitwallApp --root <folder> --open-on <name>  in a try: opens one terminal on that host at the start
//   PitwallApp --root <folder> --open-project <folder> [--new-workspace]
//                                              in a try: adds that folder as a project at the start. With
//                                              --new-workspace: also makes a workspace and opens a terminal in it
//   PitwallApp --root <folder> --show-list     in a try: the list of workspaces is open at the start (in the dock: its tab in front)
//   PitwallApp --fixture                       the dock window with sample panels, no engine. Its layout is saved in
//                                              ~/Library/Application Support/Pitwall/dock/ (none with --screenshot)
//   PitwallApp --fixture --screenshot out.png  draws the window into a PNG and ends
//   PitwallApp --fixture --size 1512x945       the size of the screenshot
//   PitwallApp --fixture --theme <id>          that theme in front for this run only, in defaults of their own that the run clears
//   PitwallApp --fixture --settings            the Settings window alone (card A906). ⌘, opens it in the app and in every fixture
//   PitwallApp --fixture --settings --screenshot out.png  draws the Settings window into a PNG and ends (with --size: at that size)
//   PitwallApp --fixture --palette <text>      the dock window with the command bar open on that text (card A922): "" finds a
//                                              file, "scft" one by its letters, ">" lists the commands, ">theme" lists the
//                                              theme rows, "@" the symbols of the open file. The sample's file is open first, behind
//                                              the chat. With --screenshot: drawn into the PNG. ⌘P and ⇧⌘P open it in every window
//   PitwallApp --fixture --search <text>       the dock window with the tab Search in front on that text (card A923), found in
//                                              the sample's files. With --screenshot: drawn into the PNG. ⇧⌘F ("Find in Files" of
//                                              the Edit menu) brings the tab forward in every window
//   PitwallApp --fixture --split-chats         the dock window with two chats side by side (card A924): the second chat in a
//                                              group of its own at the right of the first, each with its own pane
//   PitwallApp --fixture --move-sheet [state]  the dock window with part 8's move sheet over it (card A926): ready (the default),
//                                              looking, organization, moving, done or failed
//   PitwallApp --fixture --add-machine [state] the dock window with "Add a machine" over it (card A926): start, ready (the default,
//                                              a probe that passed), failing (checks that need you), installing or installed
//   PitwallApp --fixture --moved-rows [sheet]  the dock window with a workspace that moves and one that moved in its list (card
//                                              A926); old-copy opens "Remove the old copy…" of the moved one, old-copy-changed
//                                              its second question
//   PitwallApp --fixture --get-started [step]  the dock window with the onboarding's tab "Get started" filling it, as at the
//                                              first start (card A940): welcome (the default), machine, tools, ready, project
//                                              or done. Help → Get Started opens the tab in the app
//   PitwallApp --fixture --dashboard [page]    the dock window with the Dashboard's tab filling it (card A955), on that page:
//                                              overview (the default), needs-you, agents, machines, tools, habits, usage or
//                                              memory, at the fixture's moment. Shell → Dashboard, "+" and the command bar open
//                                              it in the app and in every fixture
//   PitwallApp --fixture --tour [step]         the one-minute tour on the sample (card A962), from that step: 1 to 6, or
//                                              handoff (the default: the tab "Get started" closes into the chat, then step 1).
//                                              With --screenshot: drawn into the PNG at the step's picture moment, and ends.
//                                              Help → Play the Tour plays it in the app, on the sample, in place of the window

let arguments = CommandLine.arguments

/// The theme in front, for the life of the program (card A904).
let styleModel = MainActor.assumeIsolated { StyleModel(defaults: .standard) }

func value(after flag: String) -> String? {
    guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}

/// The word after `flag` when it is not another flag: the state of a picture (card A926).
func choice(after flag: String) -> String? {
    value(after: flag).flatMap { $0.hasPrefix("--") ? nil : $0 }
}

/// Card A962. A menu item of the fixture that runs a closure.
@MainActor
final class MenuAction: NSObject {
    let run: @MainActor () -> Void

    init(_ run: @escaping @MainActor () -> Void) {
        self.run = run
    }

    @objc func fire(_ sender: Any?) { run() }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("pitwall: \(message)\n".utf8))
    exit(2)
}

/// The menu items call this object. A menu holds its target weakly, so the
/// program keeps it.
@MainActor
final class Commands: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    let model: AppModel

    init(model: AppModel) {
        self.model = model
    }

    @objc func newTerminal(_ sender: Any?) { model.addTab() }
    @objc func closeTerminal(_ sender: Any?) {
        guard let id = model.selectedTerminalID else { return }
        Task { await model.closeTerminal(id) }
    }
    // The Edit menu works on the text that has the keyboard (the composer
    // of the chat, a field of a sheet), and on the terminal else.
    @objc func copySelection(_ sender: Any?) {
        if !inText(#selector(NSText.copy(_:)), sender) { model.copySelection() }
    }
    @objc func pasteText(_ sender: Any?) {
        if !inText(#selector(NSText.paste(_:)), sender) { model.paste() }
    }
    @objc func selectEverything(_ sender: Any?) {
        if !inText(#selector(NSText.selectAll(_:)), sender) { model.selectAll() }
    }
    @objc func newChat(_ sender: Any?) {
        guard let selected = model.work.selected else {
            NSSound.beep()
            return
        }
        Task { await model.chat.newChat(inWorkspace: selected.workspace.workspaceID, onHost: selected.hostID) }
    }

    // Part 6 (card A35).
    @objc func nextUnread(_ sender: Any?) { model.showNextUnread() }
    @objc func showUsage(_ sender: Any?) { model.usage.open() }
    @objc func archiveWorkspace(_ sender: Any?) { model.archive.open() }
    // Part 5 (card A42): the agents sheet (CONTRACTS-5.md 18.4).
    @objc func showAgents(_ sender: Any?) { model.openAgentsSheet() }
    // Card A940. The onboarding's tab comes back.
    @objc func showGetStarted(_ sender: Any?) { model.showGetStarted() }
    // Card A962. Help → Play the Tour, and the Dev menu's item.
    @objc func playTour(_ sender: Any?) { startTour(handOff: false) }

    /// The tour on the sample, in place of the window; from "Get started", its tab closes into the chat first.
    /// "Start your first agent" puts the keyboard in the composer of the person's project, or opens the setup's
    /// first project step when there is none yet.
    func startTour(handOff: Bool) {
        let project = model.work.selected?.project?.name
        do {
            try TourPresenter.play(
                over: model.host.window, style: styleModel, destination: project.map { TourText.destination(project: $0, mac: nil) },
                handOff: handOff
            ) { [model] in
                if model.work.selected != nil {
                    model.chat.focusComposer()
                } else {
                    model.showGetStarted()
                    model.getStarted.send(.open(.project))
                }
            }
        } catch {
            NSLog("Pitwall: the tour did not start: %@", "\(error)")
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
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

    /// Sends an action of the Edit menu to the text view that has the
    /// keyboard. False when the keyboard is somewhere else.
    private func inText(_ action: Selector, _ sender: Any?) -> Bool {
        guard let text = NSApp.keyWindow?.firstResponder as? NSText else { return false }
        return text.tryToPerform(action, with: sender)
    }
    /// The list of the workspaces: its tab comes forward.
    @objc func toggleWorkspaces(_ sender: Any?) { model.toggleWorkspaceList() }
    @objc func nextTab(_ sender: Any?) { model.selectNeighbor(1) }
    @objc func previousTab(_ sender: Any?) { model.selectNeighbor(-1) }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Closing the window quits the app. With text of an editor that is not
    /// saved, the window stays while the owner is asked, as for cmd-Q:
    /// "Keep editing" goes back to it (review finding 5).
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard model.review.unsavedEditors.isEmpty else {
            Task { NSApp.terminate(nil) }
            return false
        }
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.probeConnections()
    }

    @objc func didWake(_ notification: Notification) {
        model.probeConnections()
    }

    /// The Local engine stops in the planned way before the app ends, so its
    /// terminals write their clean-stop markers. Text of an editor that is
    /// not saved is asked about first. After "Save and quit" the app stays
    /// usable while the saves go out, and quits once all were written.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.mayQuit(then: { sender.terminate(nil) }) else { return .terminateCancel }
        Task {
            await model.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func mainMenu() -> NSMenu {
        func item(_ title: String, _ action: Selector?, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command, target: Bool = true) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            if target { item.target = self }
            return item
        }
        func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = menu
            return holder
        }
        let main = NSMenu()
        main.addItem(
            menu(
                "Pitwall",
                [
                    SettingsWindowController.menuItem(style: styleModel),
                    item("Agents…", #selector(showAgents(_:)), ""),
                    .separator(),
                    item("Hide Pitwall", #selector(NSApplication.hide(_:)), "h", target: false),
                    .separator(),
                    item("Quit Pitwall", #selector(NSApplication.terminate(_:)), "q", target: false),
                ]))
        main.addItem(
            menu(
                "Shell",
                [
                    item("Workspaces", #selector(toggleWorkspaces(_:)), "l", [.command, .shift]),
                    // Card A955. The dock's other tab with an item here: the Dashboard.
                    DashboardMenu.makeItem(),
                    .separator(),
                    item("New Chat", #selector(newChat(_:)), "n"),
                    item("New Terminal", #selector(newTerminal(_:)), "t"),
                    item("Close Terminal", #selector(closeTerminal(_:)), "w"),
                    .separator(),
                    NextUnreadMenu.makeItem(target: self, action: #selector(nextUnread(_:))),
                    .separator(),
                    item("Usage", #selector(showUsage(_:)), "u", [.command, .shift]),
                    item("Archive Workspace…", #selector(archiveWorkspace(_:)), ""),
                ]))
        main.addItem(
            menu(
                "Edit",
                [
                    item("Undo", Selector(("undo:")), "z", target: false),
                    item("Redo", Selector(("redo:")), "z", [.command, .shift], target: false),
                    .separator(),
                    item("Cut", #selector(NSText.cut(_:)), "x", target: false),
                    item("Copy", #selector(copySelection(_:)), "c"),
                    item("Paste", #selector(pasteText(_:)), "v"),
                    item("Select All", #selector(selectEverything(_:)), "a"),
                    .separator(),
                    // Card A923. The tab Search, its field's text selected.
                    SearchMenu.makeItem(),
                ]))
        // Card A922. "Go to File…" (⌘P) and "Command Bar…" (⇧⌘P).
        main.addItem(PaletteMenu.make())
        let window = menu(
            "Window",
            [
                item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m", target: false),
                .separator(),
                item("Next Terminal", #selector(nextTab(_:)), "]", [.command, .shift]),
                item("Previous Terminal", #selector(previousTab(_:)), "[", [.command, .shift]),
            ])
        main.addItem(window)
        NSApplication.shared.windowsMenu = window.submenu
        // Card A940. Help → Get Started: the tab "Get started" in front again. Card A962: and the tour.
        let help = menu("Help", [item("Get Started", #selector(showGetStarted(_:)), ""), item(TourText.menuItem, #selector(playTour(_:)), "")])
        main.addItem(help)
        NSApplication.shared.helpMenu = help.submenu
        #if DEBUG
            let dev = DevMenu.make(style: styleModel)
            // Card A962. The tour, again, from the Dev menu.
            dev.submenu?.addItem(.separator())
            dev.submenu?.addItem(item(TourText.menuItem, #selector(playTour(_:)), ""))
            main.addItem(dev)
        #endif
        return main
    }
}

guard arguments.contains("--fixture") else {
    MainActor.assumeIsolated {
        // In the app bundle the two engine programs are in Contents/Helpers.
        let helpers = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers")
        let bin =
            value(after: "--engine-bin").map { URL(fileURLWithPath: $0) }
            ?? (FileManager.default.fileExists(atPath: helpers.path) ? helpers : nil)
            ?? Bundle.main.executableURL?.deletingLastPathComponent()
            ?? URL(fileURLWithPath: ".")
        var config = AppConfig.standard(bin: bin)
        // With `--root` the app is a try: its tokens are in a file of that
        // folder, and the Keychain is not used.
        var tokensFile: URL?
        if let root = value(after: "--root") {
            config.localRoot = URL(fileURLWithPath: root)
            config.hostsFile = config.localRoot.appendingPathComponent("hosts.json")
            tokensFile = config.localRoot.appendingPathComponent("app-tokens.json")
        }
        if let name = value(after: "--add-host") {
            guard let url = value(after: "--url").flatMap(URL.init(string:)), let pairFile = value(after: "--pair") else {
                fail("--add-host needs --url and --pair")
            }
            let tokens: any TokenStore = tokensFile.map { FileTokenStore(url: $0) } ?? KeychainTokenStore(service: AppModel.keychainService)
            do {
                let pair = try String(contentsOfFile: pairFile, encoding: .utf8)
                let record = try Pairing.addHost(name: name, url: url, pair: pair, hostsFile: config.hostsFile, tokens: tokens)
                print("added the host \(record.name) (\(record.id))")
                exit(0)
            } catch {
                fail("the host was not added: \(error)")
            }
        }
        // The dock is the window (cards A919 and A920).
        let (model, controller) = AppWindow.open(
            style: styleModel, layouts: config.hostsFile.deletingLastPathComponent().appendingPathComponent("dock")
        ) { AppModel(config: config, tokensFile: tokensFile, dock: $0) }
        // The lead: the Settings pages that show the app read it from here.
        SettingsWindowController.register(app: model, style: styleModel)
        // What the window shows: the dock's title bar and dock.
        guard let content = controller.window?.contentView else { fail("the dock window has no content") }
        // With `--root` and `--window-dump`, the signal USR1 makes the app
        // write its window into `<root>/window.png` and the text of the
        // selected terminal into `<root>/window.txt`. A script can then see
        // the window with no screenshot of the screen of the person. The
        // text of a terminal can hold secrets: the files are for the user
        // only, and nothing is written without the flag.
        var pictures: DispatchSourceSignal?
        if tokensFile != nil, arguments.contains("--window-dump") {
            signal(SIGUSR1, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
            let target = config.localRoot.appendingPathComponent("window.png")
            source.setEventHandler {
                MainActor.assumeIsolated {
                    let size = content.window?.contentLayoutRect.size ?? content.bounds.size
                    do {
                        try PrivateFile.write(Snapshotter.png(of: content, size: content.bounds.size == .zero ? size : content.bounds.size), to: target)
                        // The text that the view of the selected terminal holds.
                        let lines = model.selectedTerminalID.flatMap { model.surface(of: $0) }?.screenLines() ?? []
                        try PrivateFile.write(
                            Data(lines.joined(separator: "\n").utf8), to: target.deletingPathExtension().appendingPathExtension("txt"))
                    } catch {
                        NSLog("Pitwall: the picture of the window was not written: %@", "\(error)")
                    }
                }
            }
            source.resume()
            pictures = source
        }
        let commands = Commands(model: model)
        // Card A962. "Start the tour" of the tab "Get started".
        model.getStarted.onStartTour = { [weak commands] in commands?.startTour(handOff: true) }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.delegate = commands
        app.mainMenu = commands.mainMenu()
        NSWorkspace.shared.notificationCenter.addObserver(
            commands, selector: #selector(Commands.didWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        controller.window?.delegate = commands
        if arguments.contains("--background") {
            // For a run by a script: the window opens behind the other apps
            // and does not take the keyboard from the person.
            // Ordered once the app runs: a window ordered back before that
            // never comes on the screen, and accessibility does not see it.
            Task { @MainActor in controller.window?.orderBack(nil) }
        } else {
            controller.showWindow(nil)
            app.activate(ignoringOtherApps: true)
        }
        Task {
            do {
                try await model.start()
                await model.openFirstTerminal()
                if tokensFile != nil, let name = value(after: "--open-on") {
                    do {
                        try await model.openTerminal(onHostNamed: name)
                    } catch {
                        NSLog("Pitwall: no terminal on %@: %@", name, "\(error)")
                    }
                }
                if tokensFile != nil, let folder = value(after: "--open-project") {
                    do {
                        try await model.openProject(atPath: folder, newWorkspace: arguments.contains("--new-workspace"))
                    } catch {
                        NSLog("Pitwall: the project %@ was not opened: %@", folder, "\(error)")
                    }
                }
                if tokensFile != nil, arguments.contains("--show-list") {
                    // The dock's list is always open: its tab comes forward.
                    model.toggleWorkspaceList()
                }
            } catch {
                let alert = NSAlert()
                alert.messageText = "Pitwall could not start its engine"
                alert.informativeText = "\(error)"
                alert.runModal()
                app.terminate(nil)
            }
        }
        // The window and the commands live as long as the program.
        withExtendedLifetime((controller, commands, pictures)) {
            app.run()
        }
    }
    exit(0)
}

MainActor.assumeIsolated {
    do {
        // `--theme`: the theme in front for this run, in a model of its own,
        // so the run saves nothing into the owner's settings (card A905).
        var style = styleModel
        if let id = value(after: "--theme") {
            guard Themes.named(id) != nil else { fail("unknown theme \(id): \(Themes.all.map(\.id).joined(separator: ", "))") }
            let suite = "pitwall.fixture-theme"
            guard let defaults = UserDefaults(suiteName: suite) else { fail("no defaults \(suite)") }
            defaults.removePersistentDomain(forName: suite)
            style = StyleModel(defaults: defaults)
            style.select(id)
        }
        var size = Theme.Metric.referenceSize
        if let text = value(after: "--size") {
            let parts = text.split(separator: "x").compactMap { Double($0) }
            guard parts.count == 2 else { fail("--size wants WIDTHxHEIGHT") }
            size = NSSize(width: parts[0], height: parts[1])
        }

        let controller: NSWindowController
        let kept: [AnyObject]
        // Card A962. The Dev menu's "Play the Tour" of the fixture's window.
        var playTourItem: MenuAction?
        if arguments.contains("--settings") {
            // The Settings window alone, card A906.
            if let path = value(after: "--screenshot") {
                try SettingsWindowController.picture(style: style, size: value(after: "--size") == nil ? nil : size).write(to: URL(fileURLWithPath: path))
                exit(0)
            }
            controller = SettingsWindowController.shared(style: style)
            kept = [controller]
        } else {
            // The window of Graphite Dock (v11), card A905; the only one since card A920.
            let dock = try Fixture.dockWindow(style: style)
            if let text = value(after: "--palette") {
                // Card A922. The sample's file is open, as after a click in Files, with the chat in front again: the
                // bar has a file in front for `:` and `@`, and a recent file.
                if let review = dock.review, let path = Fixture.reviewSample().openFile {
                    review.openFile(path, line: nil)
                    if let chat = dock.dock.model.panels.first(where: { $0.hasPrefix("chat:") }) { dock.dock.change { $0.activate(chat) } }
                }
                dock.openPalette(text, animated: value(after: "--screenshot") == nil)
            }
            if arguments.contains("--split-chats") {
                // Card A924. "Review before merge" dragged beside "Tie-break rule".
                dock.splitChats()
            }
            if let text = value(after: "--search") {
                // Card A923. The tab Search in front, its text searched at once.
                dock.showSearch()
                dock.search?.find(text)
            }
            // Card A926. Part 8's screens on the dock window.
            if arguments.contains("--moved-rows") { dock.showMovedRowsSample(choice(after: "--moved-rows")) }
            if arguments.contains("--move-sheet") { dock.showMoveSample(choice(after: "--move-sheet")) }
            if arguments.contains("--add-machine") { dock.showAddMachineSample(choice(after: "--add-machine")) }
            // Card A940. The onboarding's tab, alone in the window.
            if arguments.contains("--get-started") { dock.showGetStartedSample(choice(after: "--get-started")) }
            // Card A955. The Dashboard's tab, in every fixture window; with `--dashboard`, in front and alone.
            dock.attachDashboardSample()
            if arguments.contains("--dashboard") {
                // The window takes the picture's size: SwiftUI draws the tab only inside its window.
                dock.window?.setContentSize(size)
                dock.showDashboardSample(choice(after: "--dashboard"))
            }
            // Card A962. The tour on the sample: from `--tour`, from "Start the tour" of the sample's tab "Get started",
            // and from the Dev menu. Its layouts are never saved.
            let tourWord = choice(after: "--tour")
            let tour = TourController(window: dock, style: style)
            tour.destination = TourText.destination(project: "fitfight", mac: "Home Mac")
            dock.playTourFromGetStartedSample { tour.start(at: .chat, handOff: true) }
            let playTour = MenuAction { tour.start(at: .chat, handOff: false) }
            if arguments.contains("--tour") {
                let step = tourWord.flatMap(Int.init).flatMap(TourStepID.init(number:))
                if let path = value(after: "--screenshot") {
                    // The picture is taken at the step's moment, with the window never on the screen.
                    tour.mark = tourWord == "handoff" ? "handoff" : "shot"
                    tour.onHold = { settle in
                        DispatchQueue.main.asyncAfter(deadline: .now() + settle) {
                            MainActor.assumeIsolated {
                                guard let content = dock.window?.contentView else { fail("the dock window has no content") }
                                do {
                                    try Snapshotter.png(of: content, size: size).write(to: URL(fileURLWithPath: path))
                                } catch {
                                    fail("the picture was not written: \(error)")
                                }
                                exit(0)
                            }
                        }
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 90) { fail("the tour did not reach its picture in 90 seconds") }
                    dock.window?.setContentSize(size)
                }
                tour.start(at: step ?? .chat, handOff: step == nil || step == .chat)
            } else {
                if let path = value(after: "--screenshot") {
                    guard let content = dock.window?.contentView else { fail("the dock window has no content") }
                    try Snapshotter.png(of: content, size: size).write(to: URL(fileURLWithPath: path))
                    exit(0)
                }
                dock.keepLayout(in: DockStore(directory: URL.applicationSupportDirectory.appending(path: "Pitwall/dock", directoryHint: .isDirectory)))
            }
            controller = dock
            kept = [dock, tour, playTour]
            playTourItem = playTour
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let menu = NSMenu()
        let appItem = NSMenuItem(title: "Pitwall", action: nil, keyEquivalent: "")
        appItem.submenu = NSMenu(title: "Pitwall")
        appItem.submenu?.addItem(SettingsWindowController.menuItem(style: style))
        appItem.submenu?.addItem(.separator())
        appItem.submenu?.addItem(
            NSMenuItem(title: "Quit Pitwall", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.addItem(appItem)
        // Card A923. "Find in Files" (⇧⌘F), in an Edit menu as in the app.
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        editItem.submenu = NSMenu(title: "Edit")
        editItem.submenu?.addItem(SearchMenu.makeItem())
        menu.addItem(editItem)
        // Card A922. "Go to File…" (⌘P) and "Command Bar…" (⇧⌘P).
        menu.addItem(PaletteMenu.make())
        let windowItem = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        windowItem.submenu = NSMenu(title: "Window")
        menu.addItem(windowItem)
        #if DEBUG
            let dev = DevMenu.make(style: style)
            if let playTour = playTourItem {
                // Card A962. The tour, again, from the Dev menu.
                let item = NSMenuItem(title: TourText.menuItem, action: #selector(MenuAction.fire(_:)), keyEquivalent: "")
                item.target = playTour
                dev.submenu?.addItem(.separator())
                dev.submenu?.addItem(item)
            }
            menu.addItem(dev)
        #endif
        app.mainMenu = menu
        if arguments.contains("--tour"), value(after: "--screenshot") != nil {
            // A picture of the tour: the window stays off the screen, and the run loop plays the steps.
        } else if arguments.contains("--background") {
            // For a look by a script: the window opens behind the other
            // apps and does not take the keyboard from the person.
            // Ordered once the app runs: a window ordered back before that
            // never comes on the screen, and accessibility does not see it.
            Task { @MainActor in controller.window?.orderBack(nil) }
        } else {
            controller.showWindow(nil)
            app.activate(ignoringOtherApps: true)
        }
        // The fixture and its window live as long as the program.
        withExtendedLifetime((kept, controller, style)) {
            app.run()
        }
    } catch {
        fail("\(error)")
    }
}
