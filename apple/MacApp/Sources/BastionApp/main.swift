import AppKit
import BastionKit
import BastionMacUI

// The program of the Mac app. Its window is the dock window of Graphite Dock
// (v11), the only one since card A920.
//
//   BastionApp                                 the app: it opens Home and starts the Local engine. The
//                                              layout of each workspace is kept in the folder dock/ beside the host file
//                                              (with --root: <folder>/dock). In the app bundle, Sparkle looks for updates
//                                              (part 25, Updater.swift); never with --root, --add-host or --fixture
//   BastionApp --dock                          accepted, and changes nothing: the dock window is the default (cards A911, A919)
//   BastionApp --engine-bin <folder>           where `bastiond` and `bastion` are (default: Contents/Helpers of the bundle, else beside this program)
//   BastionApp --root <folder>                 another folder for the Local engine and the host file, for a try.
//   BastionApp --root <folder> --window-dump   in a try: `kill -USR1` writes the window that is open into <folder>/window.png,
//                                              and window.txt (mode 0600)
//   BastionApp --background                    the window opens behind the other apps (also with --fixture)
//   BastionApp --add-host <name> --url ws://<tailnet name>:<port>/v1/socket --pair <file>
//                                              adds a host and ends. <file> holds the two lines that
//                                              `bastion token new` printed on that host. With --root: into that folder
//   BastionApp --root <folder> --open-on <name>  in a try: opens one terminal on that host at the start
//   BastionApp --root <folder> --open-project <folder> [--new-workspace]
//                                              in a try: adds that folder as a project at the start. With
//                                              --new-workspace: also makes a workspace and opens a terminal in it
//   BastionApp --root <folder> --show-list     in a try: the list of workspaces is open at the start (in the dock: its tab in front)
//   BastionApp --fixture                       the dock window with sample panels, no engine. Its layout is never saved: the
//                                              sample's scene and its tour write nothing into the owner's folder (card A962b)
//   BastionApp --fixture --screenshot out.png  draws the window into a PNG and ends
//   BastionApp --fixture --size 1512x945       the size of the screenshot
//   BastionApp --fixture --theme <id>          that theme in front for this run only, in defaults of their own that the run clears
//   BastionApp --fixture --settings            the Settings window alone (card A906). ⌘, opens it in the app and in every fixture
//   BastionApp --fixture --settings --screenshot out.png  draws the Settings window into a PNG and ends (with --size: at that size)
//   BastionApp --fixture --settings --network <case> --screenshot out.png  the Network page of part 20: tested, testing or fresh
//   BastionApp --fixture --settings --access <case> --screenshot out.png  part 21's "What Bastion can reach": charlot, this-mac
//                                              (the sheet), or page (Files and logs with its button)
//   BastionApp --fixture --palette <text>      the dock window with the command bar open on that text (card A922): "" finds a
//                                              file, "scft" one by its letters, ">" lists the commands, ">theme" lists the
//                                              theme rows, "@" the symbols of the open file. The sample's file is open first, behind
//                                              the chat. With --screenshot: drawn into the PNG. ⌘P and ⇧⌘P open it in every window
//   BastionApp --fixture --search <text>       the dock window with the tab Search in front on that text (card A923), found in
//                                              the sample's files. With --screenshot: drawn into the PNG. ⇧⌘F ("Find in Files" of
//                                              the Edit menu) brings the tab forward in every window
//   BastionApp --fixture --split-chats         the dock window with two chats side by side (card A924): the second chat in a
//                                              group of its own at the right of the first, each with its own pane
//   BastionApp --fixture --move-sheet [state]  the dock window with part 8's move sheet over it (card A926): ready (the default),
//                                              looking, organization, moving, done or failed
//   BastionApp --fixture --add-machine [state] the dock window with "Add a machine" over it (card A926): start, ready (the default,
//                                              a probe that passed), failing (checks that need you), installing or installed
//   BastionApp --fixture --newer-host          the dock window with Home Mac newer than this app (card A725): the banner
//                                              under the title bar, and the approval's note of an option this build cannot show
//   BastionApp --fixture --moved-rows [sheet]  the dock window with a workspace that moves and one that moved in its list (card
//                                              A926); old-copy opens "Remove the old copy…" of the moved one, old-copy-changed
//                                              its second question
//   BastionApp --fixture --get-started [step]  the dock window with the onboarding's tab "Get started" filling it, as at the
//                                              first start (card A940): welcome (the default), machine, tools, ready, project
//                                              or done. Help → Get Started opens the tab in the app
//   BastionApp --fixture --dashboard [page]    the dock window with the Dashboard's tab filling it (card A955), on that page:
//                                              overview (the default), needs-you, agents, machines, tools, habits, usage,
//                                              memory, ideas, talks or feedback (cards A1002 and A1102: the ideas, talks and feedback of a host in
//                                              memory), at the fixture's moment. Shell → Dashboard, "+" and the command bar open
//                                              it in the app and in every fixture
//   BastionApp --fixture --sidebar             the dock window with the Sidebar's sample: stages and lines (part 22, A2205)
//   BastionApp --fixture --rename-workspace    the dock window with "Rename…" picked on the selected workspace's row: its
//                                              field over the name, the title selected (CONTRACTS-2.md 6.7)
//   BastionApp --fixture --home [page]         the dock window with Home on that page (Overview at first), beside the
//                                              Sidebar (part 22, card A2206). With --screenshot: drawn into the PNG
//   BastionApp --fixture --env <path>          the dock window with that env file of the sample in front, in its `.env` view
//                                              (card A1301): web/.env.local or web/.env.example. With --screenshot: drawn into the PNG
//   BastionApp --fixture --tour [step]         the one-minute tour on the sample (card A962), from that step: 1 to 6, or
//                                              handoff (the default: the tab "Get started" closes into the chat, then step 1).
//                                              With --screenshot: drawn into the PNG at the step's picture moment, and ends.
//                                              Help → Play the Tour plays it in the app, on the sample, in place of the window
//   BastionApp --fixture --start-steps [state] the chat in front during the start of Claude (card A1201): prepare, collapsed (the
//                                              default: the MCP servers connect), expanded (the same, its steps open),
//                                              finished (the folded line), cause (a start slowed by its MCP servers, with
//                                              "MCP servers…"), auth-error (a login that expired); "-open" after finished, cause
//                                              or auth-error opens its folded line
//   BastionApp --fixture --retry [state]       "Review before merge" in front, its agent retrying at an overloaded Anthropic
//                                              (card A1901): one (that chat only), many (the default: two more chats retry, and
//                                              the window shows its line at the top), open (many, with the tries open)

let arguments = CommandLine.arguments

/// The theme in front, for the life of the program (card A904).
let styleModel = MainActor.assumeIsolated {
    // The design must be known before the first view reads a color or a length.
    Quiet.on = UserDefaults.standard.string(forKey: Quiet.defaultsKey) != "classic" && !CommandLine.arguments.contains("--classic")
    return StyleModel(defaults: .standard)
}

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
    FileHandle.standardError.write(Data("bastion: \(message)\n".utf8))
    exit(2)
}

/// Part 25. What `<program> --build` prints: the build of the app's engine,
/// as `LocalEngine.build` reads it. Nil, with the reason logged, when it
/// does not run.
func engineBuild(_ program: URL) async -> String? {
    await Task.detached {
        let process = Process()
        process.executableURL = program
        process.arguments = ["--build"]
        let output = Pipe()
        process.standardOutput = output
        do {
            try process.run()
        } catch {
            NSLog("Bastion: %@ --build did not run: %@", program.path, "\(error)")
            return nil
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let build = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0, !build.isEmpty else {
            NSLog("Bastion: %@ --build ended with status %d", program.path, process.terminationStatus)
            return nil
        }
        return build
    }.value
}

/// The app's delegate and its window's. The menu's items that act on the
/// model are `AppCommands`' (card A962b: off while the tour plays, or while
/// another window has the keyboard). A menu holds its target weakly, so this
/// object keeps them.
@MainActor
final class Commands: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model: AppModel
    let menu: AppCommands
    /// Part 25. Sparkle's updater: nil for a try (`--root`).
    let updater: Updater?
    /// The app's `bastiond`, whose build About Bastion shows.
    let engine: URL

    init(model: AppModel, updater: Updater?, engine: URL) {
        self.model = model
        self.updater = updater
        self.engine = engine
        menu = AppCommands(model: model, style: styleModel)
    }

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

    /// About Bastion (CONTRACTS-25.md 4.4): the standard panel, whose version
    /// line is the app's number and the build of its engine, as
    /// "Version 13 (c4104cf2de7c)".
    @objc func showAbout(_ sender: Any?) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let engine = engine
        Task {
            let build = await engineBuild(engine)
            let app = NSApplication.shared
            app.orderFrontStandardAboutPanel(options: [
                .applicationVersion: AppUpdates.versionLine(bundleVersion: version, engineBuild: build),
                // The line holds the build already: no second "(…)" after it.
                .version: "",
            ])
            app.activate(ignoringOtherApps: true)
        }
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
        func item(_ title: String, _ action: Selector?, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            return item
        }
        func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = menu
            return holder
        }
        let commands = self.menu
        let main = NSMenu()
        // Part 25 (CONTRACTS-25.md 4.4): About Bastion and Check for Updates… above the items of before.
        let about = item("About Bastion", #selector(showAbout(_:)), "", [])
        about.target = self
        main.addItem(
            menu(
                "Bastion",
                [about] + [updater?.checkItem].compactMap { $0 } + [
                    .separator(),
                    SettingsWindowController.menuItem(style: styleModel),
                    commands.item(.agents),
                    .separator(),
                    item("Hide Bastion", #selector(NSApplication.hide(_:)), "h"),
                    .separator(),
                    item("Quit Bastion", #selector(NSApplication.terminate(_:)), "q"),
                ]))
        main.addItem(
            menu(
                "Shell",
                [
                    commands.item(.workspaces),
                    // Part 22, card A2206. Home, right of the Sidebar (⇧⌘H).
                    commands.item(.home),
                    // Card A955. The dock's other tab with an item here: the Dashboard.
                    DashboardMenu.makeItem(),
                    DashboardMenu.makeWindowItem(),
                    .separator(),
                    commands.item(.newChat),
                    commands.item(.newTerminal),
                    commands.item(.toggleTerminal),
                    commands.item(.closeTerminal),
                    .separator(),
                    commands.item(.nextUnread),
                    .separator(),
                    commands.item(.usage),
                    commands.item(.archive),
                ]))
        main.addItem(
            menu(
                "Edit",
                [
                    item("Undo", Selector(("undo:")), "z"),
                    item("Redo", Selector(("redo:")), "z", [.command, .shift]),
                    .separator(),
                    item("Cut", #selector(NSText.cut(_:)), "x"),
                    commands.item(.copy),
                    commands.item(.paste),
                    commands.item(.selectAll),
                    .separator(),
                    // Card A923. The tab Search, its field's text selected.
                    SearchMenu.makeItem(),
                ]))
        // Card A922. "Go to File…" (⌘P) and "Command Bar…" (⇧⌘P).
        main.addItem(PaletteMenu.make())
        let window = menu(
            "Window",
            [
                item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
                .separator(),
                commands.item(.nextTerminal),
                commands.item(.previousTerminal),
            ])
        main.addItem(window)
        NSApplication.shared.windowsMenu = window.submenu
        // Card A940. Help → Get Started: the tab "Get started" in front again. Card A962: and the tour.
        let help = menu("Help", [commands.item(.getStarted), commands.item(.playTour)])
        main.addItem(help)
        NSApplication.shared.helpMenu = help.submenu
        #if DEBUG
            let dev = DevMenu.make(style: styleModel)
            // Card A962. The tour, again, from the Dev menu.
            dev.submenu?.addItem(.separator())
            dev.submenu?.addItem(commands.item(.playTour))
            main.addItem(dev)
        #endif
        return main
    }
}

@MainActor private func regularApplication() -> NSApplication {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    #if SWIFT_PACKAGE
        // swift run has no app bundle for the Dock to read.
        app.applicationIconImage = bastionMark
    #endif
    return app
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
        // The tokens of a build of the old name move to the new service, so
        // that the hosts stay paired (OldName, 28 Nov 2026). Not for a try.
        if value(after: "--root") == nil {
            do {
                try OldName.moveKeychainItems(from: OldName.prefix + ".hosts", to: AppModel.keychainService, dataProtection: false)
            } catch {
                FileHandle.standardError.write(Data("bastion: the tokens of the old name did not move: \(error)\n".utf8))
            }
        }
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
                        NSLog("Bastion: the picture of the window was not written: %@", "\(error)")
                    }
                }
            }
            source.resume()
            pictures = source
        }
        // Part 25 (CONTRACTS-25.md 4.3). Only the app that people run looks for updates: a try
        // (`--root`) never replaces the app in /Applications.
        let updater = tokensFile == nil ? Updater(model: model) : nil
        let commands = Commands(model: model, updater: updater, engine: bin.appendingPathComponent("bastiond"))
        // Card A962. "Start the tour" of the tab "Get started".
        model.getStarted.onStartTour = { [weak commands] in commands?.menu.startTour(handOff: true) }
        let app = regularApplication()
        app.delegate = commands
        app.mainMenu = commands.mainMenu()
        NSWorkspace.shared.notificationCenter.addObserver(
            commands, selector: #selector(Commands.didWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        controller.window?.delegate = commands
        let scriptedStart = tokensFile != nil && (value(after: "--open-on") != nil
            || value(after: "--open-project") != nil || arguments.contains("--show-list"))
        if !scriptedStart { model.openHomeAtLaunch() }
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
                if scriptedStart { await model.openFirstTerminal() }
                if tokensFile != nil, let name = value(after: "--open-on") {
                    do {
                        try await model.openTerminal(onHostNamed: name)
                    } catch {
                        NSLog("Bastion: no terminal on %@: %@", name, "\(error)")
                    }
                }
                if tokensFile != nil, let folder = value(after: "--open-project") {
                    do {
                        try await model.openProject(atPath: folder, newWorkspace: arguments.contains("--new-workspace"))
                    } catch {
                        NSLog("Bastion: the project %@ was not opened: %@", folder, "\(error)")
                    }
                }
                if tokensFile != nil, arguments.contains("--show-list") {
                    // The dock's list is always open: its tab comes forward.
                    model.toggleWorkspaceList()
                }
            } catch {
                let alert = NSAlert()
                alert.messageText = "Bastion could not start its engine"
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
            let suite = "bastion.fixture-theme"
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
            if let sample = value(after: "--machines-health"), let path = value(after: "--screenshot") {
                // Card A1903. The Machines page with charlot's health in one of its states.
                let custom = value(after: "--size") == nil ? nil : size
                guard let png = try SettingsWindowController.machinesHealthPicture(style: style, sample: sample, size: custom) else {
                    fail("--machines-health wants one of: \(MachineHealthSample.Case.allCases.map(\.rawValue).joined(separator: ", "))")
                }
                try png.write(to: URL(fileURLWithPath: path))
                exit(0)
            }
            if let sample = value(after: "--access"), let path = value(after: "--screenshot") {
                // Part 21. "What Bastion can reach" with charlot's list, or the page with its button.
                let custom = value(after: "--size") == nil ? nil : size
                guard let png = try SettingsWindowController.accessPicture(style: style, sample: sample, size: custom) else {
                    fail("--access wants one of: \(AccessPictures.Case.allCases.map(\.rawValue).joined(separator: ", "))")
                }
                try png.write(to: URL(fileURLWithPath: path))
                exit(0)
            }
            if let sample = value(after: "--network"), let path = value(after: "--screenshot") {
                // Part 20. The Network page with charlot's tailnet in one of its states.
                let custom = value(after: "--size") == nil ? nil : size
                guard let png = try SettingsWindowController.networkPicture(style: style, sample: sample, size: custom) else {
                    fail("--network wants one of: \(NetworkPictures.Case.allCases.map(\.rawValue).joined(separator: ", "))")
                }
                try png.write(to: URL(fileURLWithPath: path))
                exit(0)
            }
            if let sample = value(after: "--voice"), let path = value(after: "--screenshot") {
                // Part 23. The Voice page with charlot's voice agent in one of its states.
                let custom = value(after: "--size") == nil ? nil : size
                guard let png = try SettingsWindowController.voicePicture(style: style, sample: sample, size: custom) else {
                    fail("--voice wants one of: \(VoicePictures.Case.allCases.map(\.rawValue).joined(separator: ", "))")
                }
                try png.write(to: URL(fileURLWithPath: path))
                exit(0)
            }
            if let path = value(after: "--screenshot") {
                try SettingsWindowController.picture(style: style, size: value(after: "--size") == nil ? nil : size).write(to: URL(fileURLWithPath: path))
                exit(0)
            }
            controller = SettingsWindowController.shared(style: style)
            kept = [controller]
        } else {
            // The window of Graphite Dock (v11), card A905; the only one since card A920.
            let dock = try Fixture.dockWindow(style: style, newerHost: arguments.contains("--newer-host"))
            if let text = value(after: "--palette") {
                // Card A922. The sample's file is open, as after a click in Files, with the chat in front again: the
                // bar has a file in front for `:` and `@`, and a recent file.
                if let review = dock.review, let path = Fixture.reviewSample().openFile {
                    review.openFile(path, line: nil)
                    if let chat = dock.dock.model.panels.first(where: { $0.hasPrefix("chat:") }) { dock.dock.change { $0.activate(chat) } }
                }
                dock.openPalette(text, animated: value(after: "--screenshot") == nil)
            }
            if let path = value(after: "--env") {
                // Card A1301. That env file of the sample in its tab, in front.
                guard let review = dock.review, Fixture.reviewSample().files[path] != nil, EnvFile.isEnvFile(path) else {
                    fail("--env: the sample has no env file \(path)")
                }
                review.openFile(path, line: nil)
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
            // Card A1201. The steps of a start in the chat in front.
            if arguments.contains("--start-steps") { dock.showStartStepsSample(choice(after: "--start-steps")) }
            // Card A1901. The agent retries: its line, the marks of the list, the line at the top.
            if arguments.contains("--retry") { dock.showRetrySample(choice(after: "--retry")) }
            // Card A926. Part 8's screens on the dock window.
            if arguments.contains("--moved-rows") { dock.showMovedRowsSample(choice(after: "--moved-rows")) }
            if arguments.contains("--move-sheet") { dock.showMoveSample(choice(after: "--move-sheet")) }
            if arguments.contains("--add-machine") { dock.showAddMachineSample(choice(after: "--add-machine")) }
            // Card A3101. The machine item's menu, open: every machine and its state.
            if arguments.contains("--machines-menu") { dock.showMachinesMenu() }
            // Card A940. The onboarding's tab, alone in the window.
            if arguments.contains("--get-started") { dock.showGetStartedSample(choice(after: "--get-started")) }
            if arguments.contains("--data") {
                dock.window?.setContentSize(size)
                dock.showDataSample(choice(after: "--data"))
            }
            // Card A955. The Dashboard's tab, in every fixture window; with `--dashboard`, in front and alone.
            dock.attachDashboardSample()
            // Card A3000. `--chief`: the fixture's Home Mac knows Chief (the sample of `ChiefSamples`), also for the
            // page "Plans" asked alone (`--dashboard plans`, `--home plans`). Any other fixture window shows a host
            // that knows no Chief, as before part 30.
            let plansAsked = [choice(after: "--dashboard"), choice(after: "--home")].contains(DashboardPageID.plans.rawValue)
            if arguments.contains("--chief") || plansAsked { dock.attachChiefSample() }
            if arguments.contains("--dashboard") {
                // The window takes the picture's size: SwiftUI draws the tab only inside its window.
                dock.window?.setContentSize(size)
                dock.showDashboardSample(choice(after: "--dashboard"))
            }
            // Part 22, card A2205. The Sidebar's sample: card A1711's stages and the lines of each workspace.
            if arguments.contains("--sidebar") { dock.showSidebarSample() }
            // CONTRACTS-2.md 6.7. "Rename…" of the selected workspace's row, its field open.
            if arguments.contains("--rename-workspace") { dock.showRenameSample() }
            if arguments.contains("--home") {
                // Part 22, card A2206. Home on that page (Overview at first), beside the Sidebar.
                dock.window?.setContentSize(size)
                dock.showHomeSample(choice(after: "--home"))
            }
            // Card A3000. `--chief` alone: Chief's place in front (card A3001 builds it).
            if arguments.contains("--chief"), !arguments.contains("--dashboard"), !arguments.contains("--home") {
                dock.window?.setContentSize(size)
                dock.showChiefSample()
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
                // Card A962b: no `keepLayout` here. The sample's layouts, and the tour's that plays on it from the Dev
                // menu, never go into the owner's ~/Library/Application Support/Bastion/dock/.
            }
            controller = dock
            kept = [dock, tour, playTour]
            playTourItem = playTour
        }

        let app = regularApplication()
        let menu = NSMenu()
        let appItem = NSMenuItem(title: "Bastion", action: nil, keyEquivalent: "")
        appItem.submenu = NSMenu(title: "Bastion")
        appItem.submenu?.addItem(SettingsWindowController.menuItem(style: style))
        appItem.submenu?.addItem(.separator())
        appItem.submenu?.addItem(
            NSMenuItem(title: "Quit Bastion", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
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
