import AppKit
import BastionKit
import SwiftUI

/// The Machines page owns this visit. Merely showing the picker reads no file.
@MainActor final class DashboardArtifacts: ObservableObject {
    struct Machine: Equatable, Identifiable {
        let id: String
        let name: String
        let target: LiveMachineTarget?
        let generation: Int?
        let epoch: UInt32?

        @MainActor init?(_ id: String, app: AppModel) {
            guard let host = app.hosts[id] else { return nil }
            self.id = id
            name = PairSheetModel.shown(host.record.name)
            generation = app.dashboardGeneration(id)
            epoch = host.state.epoch
            if generation != nil, epoch != nil, app.pairing.protocolVersion(ofHost: id) == Limits.protocolVersion,
               let mac = LiveMachineTarget.resolve(id, in: app), !mac.welcome.isEmpty,
               !mac.welcome.contains(where: \.isWhitespace),
               app.hosts.values.count(where: { $0.welcomeHostID == mac.welcome }) == 1 {
                target = mac
            } else {
                target = nil
            }
        }
    }

    /// The socket can reconnect between two reads without changing its object identity.
    @MainActor final class Selection: Identifiable {
        let machine: Machine
        let placement: UUID
        let forward: Int
        let registration: Int
        let generation: Task<Int?, Never>

        init(machine: Machine, board: DashboardController, connection: Connection) {
            self.machine = machine
            placement = board.placement
            forward = board.model.forward
            registration = board.model.appGeneration
            generation = Task { await connection.chatActionGeneration }
        }
    }

    private weak var model: DashboardModel?
    private weak var app: AppModel?
    private let cover = PageCover()
    @Published private(set) var machines: [Machine] = []
    @Published private(set) var selected: Selection?

    init(_ model: DashboardModel) {
        self.model = model
        app = model.registeredApp()
        cover.restart = { [weak self] in
            guard let self, let selected, self.current(selected, hitTest: true) == nil else { return }
            self.close()
        }
    }

    func refresh() {
        var seen = Set<String>()
        var next: [Machine] = []
        if let model, model.artifacts === self, !model.isFixture,
           let app, !app.stopping, model.registeredApp() === app {
            next = app.order.compactMap { seen.insert($0).inserted ? Machine($0, app: app) : nil }
        }
        if next != machines { machines = next }
        if let selected {
            if current(selected) == nil { close() } else { objectWillChange.send() }
        }
    }

    private func presentation(_ machine: Machine, hitTest: Bool) -> DashboardController? {
        guard let model, model.page == .machines, model.artifacts === self, !model.isFixture,
              let app, !app.stopping, model.registeredApp() === app,
              let owner = model.owner, owner.work === app.work, owner.chat === app.chat,
              let board = owner.dashboard, board.model === model, board.isInHome || board.isInFront,
              board.canOpenWindow, board.allowsPresentationAction, selected == nil || !cover.covered,
              !board.view.isHiddenOrHasHiddenAncestor, !board.view.visibleRect.isEmpty,
              machine.target != nil, machine == Machine(machine.id, app: app),
              !hitTest || !PageCover.isCovered(board.view) else { return nil }
        return board
    }

    func open(_ machine: Machine) {
        guard selected == nil, machines.contains(machine), let target = machine.target,
              let board = presentation(machine, hitTest: true) else { return }
        cover.watch(board.view)
        selected = Selection(machine: machine, board: board, connection: target.connection)
    }

    func close() {
        cover.stop()
        selected?.generation.cancel()
        if selected != nil { selected = nil }
    }

    private func current(_ choice: Selection, hitTest: Bool = false) -> WorkState? {
        guard selected === choice, !choice.generation.isCancelled,
              let board = presentation(choice.machine, hitTest: hitTest),
              board.placement == choice.placement, board.model.forward == choice.forward,
              board.model.appGeneration == choice.registration else { return nil }
        return app?.hosts[choice.machine.id]?.work
    }

    func active(_ choice: Selection) -> Bool { current(choice) != nil }

    func library(_ choice: Selection) -> SavedArtifactAccess? {
        guard let target = choice.machine.target, active(choice) else { return nil }
        return SavedArtifactAccess(connection: target.connection, host: target.welcome, archives: { [weak self] in
            guard let work = self?.current(choice) else { return [] }
            return ArchivedArtifactWorkspace.eligible(in: work)
        }, resolve: { [weak self] id in
            guard let work = self?.current(choice) else { return nil }
            return WorkspaceArtifactsSheet.resolve(id, in: work)
        }, ready: { [weak self] in
            guard self?.current(choice, hitTest: true) != nil,
                  let generation = await choice.generation.value, !Task.isCancelled,
                  await target.connection.chatActionGeneration == generation,
                  self?.current(choice, hitTest: true) != nil else { throw ConnectionError.stopped }
            return generation
        })
    }
}

struct DashboardArtifactsPage: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var page: DashboardArtifacts

    var body: some View {
        Group {
            if let choice = page.selected, let library = page.library(choice) {
                WorkspaceArtifactsView(machineName: choice.machine.name, window: model.look.tokens.window,
                                       library: library, current: { page.active(choice) }) {
                    if page.selected === choice { page.close() }
                }
                .id(choice.id)
                .privacySensitive()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Artifacts").font(.title2.bold()).foregroundStyle(model.look.strong)
                        Text("Choose a Mac to browse its saved pages and archived workspaces.")
                            .foregroundStyle(model.look.body)
                        if page.machines.isEmpty {
                            Text("No Macs available.").foregroundStyle(model.look.muted)
                        }
                        ForEach(page.machines) { machine in
                            Button { page.open(machine) } label: {
                                HStack {
                                    Label(machine.name, systemImage: "desktopcomputer")
                                        .lineLimit(2).truncationMode(.middle)
                                    Spacer()
                                    if machine.target == nil { Text("Unavailable") }
                                    else { Image(systemName: "chevron.right") }
                                }
                                .padding(12)
                                .background(model.look.card, in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(machine.target == nil)
                            .accessibilityIdentifier("dash-artifacts-mac." + machine.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .dashboardColumn()
                }
                .accessibilityIdentifier("dash-artifacts")
            }
        }
        .onDisappear { page.close() }
    }
}
