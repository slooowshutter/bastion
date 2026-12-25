import AppKit
import BastionKit
import Observation

/// An entry in history never grants access to the mic or chooses where it is sent.
@MainActor @Observable
final class MacTalkRoom {
    struct Choice: Identifiable, Equatable {
        let id: String
        let name: String
    }

    private struct Visit: Equatable {
        let target: LiveMachineTarget
        var epoch: UInt32?
        let generation: Int
        let registration: Int
        let forward: Int
        let placement: UUID
    }

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private weak var model: DashboardModel?
    @ObservationIgnored private weak var window: NSWindow?
    private var visit: Visit?
    private(set) var choices: [Choice] = []
    private(set) var selected: String?
    private(set) var session = MacTalkSession()
    var ready: Bool { visit != nil }
    var hasSnapshot: Bool { visit?.epoch != nil }

    func show(_ model: DashboardModel) {
        guard model.page == .talks, !model.isFixture, let app = model.registeredApp() else { close(); return }
        if self.app !== app {
            session.close()
            visit = nil
            selected = nil
            self.app = app
            app.followChanges { [weak self, weak app] in
                guard let self, self.model != nil, self.app === app else { return }
                self.refresh()
            }
        }
        self.model = model
        if selected == nil { selected = app.work.currentHostID }
        refresh()
    }

    func attach(_ sheet: NSWindow?) {
        guard sheet !== window else { return }
        guard let sheet else { close(); return }
        stopWatching()
        session.close()
        visit = nil
        window = sheet
        // SwiftUI can install its content before AppKit connects the sheet to its parent.
        NotificationCenter.default.addObserver(self, selector: #selector(gainedKey(_:)),
                                               name: NSWindow.didBecomeKeyNotification, object: sheet)
        if model != nil { refresh() }
    }

    func owns(_ sheet: NSWindow, on parent: NSWindow, in model: DashboardModel) -> Bool {
        self.model === model && model.page == .talks && !model.isFixture && window === sheet
            && parent.attachedSheet === sheet && sheet.sheetParent === parent
            && sheet.attachedSheet == nil && !sheet.isMiniaturized
    }

    @objc private func gainedKey(_ note: Notification) {
        guard let window, note.object as? NSWindow === window, model != nil else { return }
        refresh()
    }

    private func stopWatching() {
        if let window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: window)
        }
    }

    func choose(_ id: String) {
        guard selected != id, choices.contains(where: { $0.id == id }) else { return }
        selected = id
        refresh()
    }

    func refresh() {
        guard let app, let model, model.page == .talks, !model.isFixture, model.registeredApp() === app else {
            close()
            return
        }
        let rows = app.order.compactMap { id -> Choice? in
            guard let record = app.hosts[id]?.record, record.id.utf8.elementsEqual(id.utf8),
                  app.order.count(where: { $0 == id }) == 1 else { return nil }
            let name = record.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return Choice(id: id, name: PairSheetModel.shown(name.isEmpty ? record.shortName : name))
        }
        let nextChoices = rows.map { mac in
            let duplicate = rows.contains { $0.id != mac.id && $0.name == mac.name }
            return Choice(id: mac.id, name: HomeOrganization.label(mac.name, id: PairSheetModel.shown(mac.id), duplicate: duplicate))
        }
        if choices != nextChoices { choices = nextChoices }
        let next = live()
        if visit != next {
            // The first snapshot completes the same idle visit. Every later change retires its controls.
            var previous = visit
            if previous?.epoch == nil { previous?.epoch = next?.epoch }
            if previous != next {
                session.close()
                session = MacTalkSession()
            }
            visit = next
        }
    }

    private func live() -> Visit? {
        guard let app, let model, model.page == .talks, !model.isFixture, !model.needsYou.windowHidden,
              model.registeredApp() === app, let id = selected, choices.contains(where: { $0.id == id }),
              let target = LiveMachineTarget.resolve(id, in: app), !target.welcome.isEmpty,
              let host = app.hosts[id], let generation = app.dashboardGeneration(id),
              app.pairing.protocolVersion(ofHost: id) == Limits.protocolVersion,
              let owner = model.owner, owner.work === app.work, let board = owner.dashboard,
              board.allowsTalk(window) else { return nil }
        // A reconnect can retain the old epoch until this connection's first snapshot.
        let epoch = host.toolSnapshotGeneration == generation ? host.state.epoch : nil
        return Visit(target: target, epoch: epoch, generation: generation, registration: model.appGeneration,
                     forward: model.forward, placement: board.placement)
    }

    private func current(_ visit: Visit) -> Bool {
        guard visit.epoch != nil, let window, window.isKeyWindow, NSApp.isActive, window.isVisible, !window.isMiniaturized,
              window.occlusionState.contains(.visible), self.visit == visit else { return false }
        return live() == visit
    }

    func start(_ session: MacTalkSession, held: Bool) {
        guard self.session === session, let visit, current(visit) else { return }
        let valid: @MainActor () -> Bool = { [weak self, weak session] in
            guard let self, let session, self.session === session else { return false }
            return self.current(visit)
        }
        if held { session.press(on: visit.target, current: valid) }
        else { session.toggle(on: visit.target, current: valid) }
    }

    func openIdea(_ receipt: MacTalkSession.Receipt, from session: MacTalkSession) async {
        guard let visit, let model else { return }
        await session.openIdea(receipt, on: visit.target, current: {
            self.session === session && self.model === model && self.current(visit)
        }) { key in
            DashboardTalks.of(model).openIdea(key)
        }
    }

    func resign(_ sender: Any?) {
        if sender as? NSWindow === window { session.close() }
    }

    func close() {
        stopWatching()
        session.close()
        model = nil
        choices = []
        selected = nil
        visit = nil
        window = nil
    }
}
