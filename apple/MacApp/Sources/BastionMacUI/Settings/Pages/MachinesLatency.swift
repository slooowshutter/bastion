import AppKit
import BastionKit
import Combine
import Foundation

/// A visit belongs to one Settings list. Other surfaces can keep the feed
/// alive after the window closes, but must not keep this listener alive.
@MainActor
final class MachinesLatency: ObservableObject {
    private weak var feed: MachinesFeed?
    private weak var model: SettingsModel?
    private var found: Set<String>?
    private var changes: AnyCancellable?
    // Compare on app redraws. The row itself always reads the live connection.
    @Published private var previous: [Int?] = []

    func show(_ feed: MachinesFeed?, in model: SettingsModel, found: Set<String>? = nil) {
        self.found = found
        guard self.feed !== feed || self.model !== model else {
            if feed != nil { refresh(redraw: true) }
            return
        }
        self.feed?.latencyVisits.remove(self)
        changes = nil
        self.feed = feed
        self.model = model
        if let feed {
            feed.latencyVisits.add(self)
            changes = NotificationCenter.default.publisher(for: Connection.roundTripChanged).sink { [weak self] note in
                guard let source = note.object as? Connection else { return }
                self?.refresh(source: source)
            }
        }
        refresh()
    }

    func filter(_ found: Set<String>?) {
        guard feed != nil else { return }
        self.found = found
        refresh(redraw: true)
    }

    private var visible: Bool {
        guard let model, model.page == .machines || !model.query.isEmpty, NSApp?.isHidden != true else { return false }
        let window = NSApp?.windows.first { ($0.windowController as? SettingsWindowController)?.model === model }
        return window?.isMiniaturized != true && window?.isVisible != false
    }

    private func connection(for fact: AppModel.MachineFacts) -> Connection? {
        guard !fact.isLocal, !fact.failed, fact.connection == .ready,
              found?.contains(MachinesPageRows.host(fact.id)) != false,
              let app = feed?.app, model?.app === app,
              let target = LiveMachineTarget.resolve(fact.id, in: app),
              !target.record.isLocal, target.record.name.utf8.elementsEqual(fact.name.utf8) else { return nil }
        return target.connection
    }

    func refresh(source: Connection? = nil, redraw: Bool = false) {
        guard let feed else { previous = []; return }
        guard visible else { return }
        let links = feed.facts.map { connection(for: $0) }
        if let source, !links.contains(where: { $0 === source }) { return }
        let readings = links.map { $0?.roundTripMilliseconds }
        // A fresh answer may round to the same value as an expired one.
        if source != nil || redraw || readings != previous { previous = readings }
    }

    func time(for line: MachineEntry) -> String? {
        guard line.state == .connected, visible,
              let fact = feed?.facts.first(where: { $0.id.utf8.elementsEqual(line.id.utf8) }),
              line.name.utf8.elementsEqual(fact.name.utf8),
              let ms = connection(for: fact)?.roundTripMilliseconds else { return nil }
        return AppStatusState.Machine(id: line.id, name: line.name, pingMs: ms).latency
    }
}
