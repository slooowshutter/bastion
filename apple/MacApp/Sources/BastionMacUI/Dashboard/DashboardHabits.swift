import BastionKit
import Foundation
import Observation

@MainActor @Observable
final class DashboardHabits {
    struct Mac: Identifiable, Equatable {
        let id: String
        let name: String
    }

    struct Visit: Equatable {
        let machine: LiveMachineTarget
        let name: String
        let epoch: UInt32
        let stream: Int
        let forward: Int
        let registration: Int
        let placement: UUID
        let projects: [BNProject]

        var target: HabitBook.Target {
            let record = machine.record
            return .init(recordID: record.id, connection: machine.connection,
                         expectedHostID: record.isLocal ? nil : record.firstHostID, epoch: epoch)
        }

        func matches(_ other: Self?) -> Bool {
            guard let other, self == other else { return false }
            // Swift string equality also accepts differently encoded names.
            return zip(projects, other.projects).allSatisfy { $0.name.utf8.elementsEqual($1.name.utf8) }
        }
    }

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private weak var model: DashboardModel?
    private(set) var macs: [Mac] = []
    private(set) var selected: String?
    private(set) var visit: Visit?
    private(set) var book: HabitBook?

    func show(_ model: DashboardModel) {
        guard model.page == .habits, !model.isFixture, let app = model.registeredApp() else { close(); return }
        if self.app !== app {
            close()
            self.app = app
            app.followChanges { [weak self, weak app] in
                guard let self, self.model != nil, self.app === app else { return }
                self.refresh()
            }
        }
        self.model = model
        refresh()
    }

    func close() {
        model = nil
        selected = nil
        macs = []
        retire()
    }

    private func retire() {
        book?.close()
        book = nil
        visit = nil
    }

    func choose(_ mac: Mac) {
        guard macs.contains(mac), model?.needsYou.windowHidden == false else { return }
        selected = mac.id
        refresh()
    }

    func refresh() {
        guard let app, let model, model.page == .habits, model.registeredApp() === app else { close(); return }
        let rows = app.order.compactMap { id -> Mac? in
            guard let record = app.hosts[id]?.record, record.id.utf8.elementsEqual(id.utf8),
                  app.order.count(where: { $0 == id }) == 1 else { return nil }
            let name = record.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return Mac(id: id, name: PairSheetModel.shown(name.isEmpty ? record.shortName : name))
        }
        let choices = rows.map { mac in
            let duplicate = rows.contains { $0.id != mac.id && $0.name == mac.name }
            return Mac(id: mac.id, name: HomeOrganization.label(mac.name, id: PairSheetModel.shown(mac.id), duplicate: duplicate))
        }
        if macs != choices { macs = choices }
        // A removed or disconnected selection must never open another Mac's book.
        if selected == nil { selected = app.work.currentHostID }
        let next = live()
        guard next != nil || visit != nil, visit?.matches(next) != true else { return }
        retire()
        guard let next else { return }
        visit = next
        book = HabitBook()
    }

    private func live() -> Visit? {
        guard let app, let model, model.page == .habits, !model.isFixture, !model.needsYou.windowHidden,
              model.registeredApp() === app, let id = selected, let mac = macs.first(where: { $0.id == id }),
              let machine = LiveMachineTarget.resolve(id, in: app), let host = app.hosts[id],
              !machine.welcome.isEmpty, let stream = app.dashboardGeneration(id), let epoch = host.state.epoch,
              app.pairing.protocolVersion(ofHost: id) == Limits.protocolVersion,
              let owner = model.owner, owner.work === app.work, let board = owner.dashboard,
              board.allowsPresentationAction, board.isInHome || board.isInFront else { return nil }
        return Visit(machine: machine, name: mac.name, epoch: epoch, stream: stream, forward: model.forward,
                     registration: model.appGeneration, placement: board.placement, projects: host.work.projects)
    }

    func current(_ book: HabitBook) -> HabitBook.Target? {
        guard self.book === book, let visit, visit.matches(live()) else { return nil }
        return visit.target
    }
}
