import AppKit
import BastionKit

extension GetStartedController: MachineSleepSource {
    /// The panel may still be open behind a chat, or in a different workspace.
    var selectedMachineHost: AppModel.Host? {
        guard let app, app.getStarted === self, !app.stopping,
              let dock = dock as? DockAppHost, (app.host as? DockAppHost) === dock,
              let window = view.window, dock.window === window, !view.isHiddenOrHasHiddenAncestor,
              dock.controller.dock.panel(Self.panelID)?.view === view,
              dock.controller.dock.model.group(holding: Self.panelID)?.active == Self.panelID,
              !dock.controller.root.isHome, dock.controller.root.chiefHost == nil,
              model.progress.current == .machine, view.model.progress.current == .machine,
              let chosen = model.chosen, chosen.isReady, view.model.chosen == chosen,
              model.progress.chosenMachine.map({ $0.utf8.elementsEqual(chosen.id.utf8) }) != false,
              source.machines().filter({ $0.id == chosen.id }) == [chosen] else { return nil }
        let matches = app.machineFacts.filter { $0.id == chosen.id }
        guard matches.count == 1, let fact = matches.first, fact.os == "macos",
              fact.name == chosen.name, fact.isLocal == chosen.isLocal, fact.id.utf8.elementsEqual(chosen.id.utf8),
              let host = DashboardMachinesSource.readyHost(fact, in: app), host.state.epoch != nil,
              app.hosts.values.filter({ $0.connection === host.connection }).count == 1,
              host.connection === app.work.connection(chosen.id), host.welcomeOS == fact.os,
              host.welcomeBuild == fact.build else { return nil }
        return host
    }

    func sleepHost(for row: DashboardMachineSleep) -> AppModel.Host? {
        guard sleepRow === row else { return nil }
        return selectedMachineHost
    }

    func refreshSleep() {
        machineDetails.showDetails(in: self)
        let host = selectedMachineHost
        if let host, let row = sleepRow, row.matches(host) {
            row.refreshRunning(on: host)
            return
        }
        guard host != nil || sleepRow != nil else { return }
        sleepRow?.cancel()
        sleepRow = nil
        guard let host else {
            view.updateSleep()
            return
        }
        let row = DashboardMachineSleep(host: host, source: self)
        sleepRow = row
        row.onChange = { [weak self, weak row] in
            guard let self, self.sleepRow === row else { return }
            self.view.updateSleep()
        }
        row.read()
    }
}

/// A separate row so that a switch press never selects another Mac or advances setup.
@MainActor
final class GetStartedSleepCard: FlippedView, GSSized {
    private let machine: GetStartedFacts.Machine
    private weak var row: DashboardMachineSleep?
    private weak var toggle: ProjectsSwitchButton?
    private var content = GSGroup([])

    init(machine: GetStartedFacts.Machine) {
        self.machine = machine
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("getStarted.sleep")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ candidate: DashboardMachineSleep?) {
        let row = candidate.flatMap { $0.id.utf8.elementsEqual(machine.id.utf8) ? $0 : nil }
        self.row = row
        toggle?.isEnabled = false
        toggle = nil
        content.removeFromSuperview()
        let title = "Keep \(PairSheetModel.shown(machine.name)) awake while agents work"
        var heading = title
        var state = "Sleep settings unavailable. Connect to a Mac to check."
        var note: String?
        var warning = false
        var trail: NSView?
        if let row {
            switch row.phase {
            case .reading:
                state = "Checking sleep settings…"
            case .unsupported:
                state = "Update this Mac to check sleep settings."
            case .failed(let reason):
                warning = true
                state = reason
                let retry = GSButton("Check again", kind: .secondary, size: .small, id: "getStarted.sleep.retry")
                retry.setAccessibilityLabel("Check sleep settings again on \(row.name)")
                retry.onPress = { [weak self, weak retry, weak row] in
                    guard let self, self.canAct, retry?.window === self.window else { return }
                    row?.read()
                }
                trail = retry
            case .ready, .saving, .saved:
                guard let status = row.status else { return show(nil) }
                warning = status.warning
                state = status.text
                if status.mode == .always {
                    heading = "Keep \(row.name) awake · Always"
                    let settings = GSButton("Settings…", kind: .secondary, size: .small, id: "getStarted.sleep.settings")
                    settings.setAccessibilityLabel("Change Keep awake for \(row.name) in Settings")
                    settings.onPress = { [weak self, weak settings, weak row] in
                        guard let self, self.canAct, settings?.window === self.window else { return }
                        row?.showSettings()
                    }
                    trail = settings
                } else {
                    if row.phase == .saving { state = "Saving… · " + state }
                    if row.phase == .saved { state = "Saved · " + state }
                    note = status.mode == .off
                        ? "Off. Prevent idle sleep during chat turns and terminal commands. The screen can still lock."
                        : "It may still sleep when nothing runs. The screen can still lock."
                    let button = ProjectsSwitchButton()
                    button.identifier = NSUserInterfaceItemIdentifier("getStarted.sleep.switch")
                    button.isOn = status.mode == .whileWorkRuns
                    button.isEnabled = row.phase != .saving
                    button.focusRingType = .exterior
                    button.setAccessibilityLabel(title)
                    button.setAccessibilityHelp(state)
                    button.target = self
                    button.action = #selector(change(_:))
                    toggle = button
                    trail = button
                }
            }
        }
        let status = gsParagraph(state, 12.5, color: warning ? GS.warm : GS.mute, line: 18)
        status.identifier = NSUserInterfaceItemIdentifier("getStarted.sleep.status")
        var words: [NSView] = [gsParagraph(heading, 13.5, color: GS.text, line: 20, weight: .medium), status]
        if let note { words.append(gsParagraph(note, 12.5, color: GS.mute, line: 18)) }
        content = GSGroup([GSRow(lead: nil, words: words, trail: trail)])
        addSubview(content)
        needsLayout = true
        superview?.needsLayout = true
    }

    // A sheet or the command palette blocks clicks, without discarding the live report.
    private var canAct: Bool {
        guard !isHiddenOrHasHiddenAncestor, let window, window.attachedSheet == nil,
              let owner = window.windowController as? DockWindowController else { return false }
        return !owner.root.hasSheet && !owner.palette.isOpen
    }

    @objc private func change(_ sender: ProjectsSwitchButton) {
        guard let row, sender === toggle, sender.isEnabled, canAct, sender.window === window,
              let status = row.status, sender.isOn == (status.mode == .whileWorkRuns) else { return }
        row.change(from: status.mode, on: !sender.isOn)
    }

    func height(forWidth width: CGFloat) -> CGFloat { content.height(forWidth: width) }

    override func layout() {
        super.layout()
        content.frame = bounds
    }
}
