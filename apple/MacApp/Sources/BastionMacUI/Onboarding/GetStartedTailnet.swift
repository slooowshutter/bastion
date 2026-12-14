import AppKit
import BastionKit

extension BNTailnetDevice {
    var setupProblem: String? {
        guard online else { return "Offline" }
        var model = AddMachineModel()
        model.sshName = address
        return model.nameProblem.isEmpty ? nil : "Add manually using an SSH name"
    }
}

extension GetStartedController {
    fileprivate var tailnetTarget: GetStartedTailnet.Target? {
        guard let app, app.getStarted === self, !app.stopping,
              let dock = dock as? DockAppHost, (app.host as? DockAppHost) === dock,
              let window = view.window, dock.window === window, !view.isHiddenOrHasHiddenAncestor,
              dock.controller.dock.panel(Self.panelID)?.view === view,
              dock.controller.dock.model.group(holding: Self.panelID)?.active == Self.panelID,
              !dock.controller.root.isHome, dock.controller.root.chiefHost == nil,
              model.progress.current == .machine, view.model.progress.current == .machine,
              view.model.chosen == model.chosen, source.machines() == model.facts.machines,
              view.model.facts.machines == model.facts.machines,
              let local = model.facts.machines.first(where: { $0.isLocal }), local.isReady,
              app.hosts.values.filter({ $0.record.isLocal }).count == 1,
              let live = LiveMachineTarget.resolve(local.id, in: app), live.record.isLocal,
              !live.welcome.isEmpty, !live.welcome.contains(where: \.isWhitespace),
              live.record.firstHostID.map({ $0.utf8.elementsEqual(live.welcome.utf8) }) != false,
              let host = app.hosts[local.id], host.welcomeOS == "macos",
              let epoch = host.state.epoch, let generation = app.dashboardGeneration(local.id) else { return nil }
        return .init(live: live, epoch: epoch, generation: generation, chosen: model.chosen,
                     machines: model.facts.machines, records: app.order.compactMap { app.hosts[$0]?.record })
    }

    func refreshTailnet() {
        let target = tailnetTarget
        guard target != tailnet?.target else { return }
        tailnet?.cancel()
        tailnet = target.map { GetStartedTailnet(owner: self, target: $0) }
        view.updateTailnet()
    }

    func clearTailnet() {
        tailnet?.cancel()
        tailnet = nil
        view.updateTailnet()
    }
}

@MainActor
final class GetStartedTailnet {
    struct Target: Equatable {
        let live: LiveMachineTarget
        let epoch: UInt32
        let generation: Int
        let chosen: GetStartedFacts.Machine?
        let machines: [GetStartedFacts.Machine]
        let records: [HostRecord]
    }

    enum Phase {
        case idle, reading, unavailable(String)
        case ready([BNTailnetDevice], generation: Int)
    }

    private weak var owner: GetStartedController?
    let target: Target
    private(set) var phase: Phase = .idle
    private(set) var selected: Int?
    private var request: Task<Void, Never>?

    init(owner: GetStartedController, target: Target) {
        self.owner = owner
        self.target = target
    }

    func cancel() {
        request?.cancel()
        phase = .idle
        selected = nil
    }

    private var current: Bool {
        guard let owner, owner.tailnet === self else { return false }
        owner.refreshTailnet()
        return owner.tailnet === self
    }

    private var canAct: Bool {
        guard current, let window = owner?.view.window, window.attachedSheet == nil,
              let dock = window.windowController as? DockWindowController,
              let app = owner?.app, !app.addMachineSheetIsOpen, !app.anySheetOpen() else { return false }
        return !dock.root.hasSheet && !dock.palette.isOpen
    }

    func read() {
        guard canAct else { return }
        if case .reading = phase { return }
        cancel()
        phase = .reading
        owner?.view.updateTailnet()
        let live = target.live
        request = Task { [weak self] in
            let generation = await live.connection.chatActionGeneration
            guard let self, !Task.isCancelled, self.current else { return }
            if let generation {
                do {
                    let peers = try await live.connection.tailnetMacs(generation: generation, expectedHostID: live.welcome)
                    guard !Task.isCancelled, current else { return }
                    let choices = peers.filter { Pairing.machineRecord(address: $0.address, in: target.records) == nil }
                    phase = .ready(choices, generation: generation)
                } catch {
                    guard !Task.isCancelled, current else { return }
                    let reason = (error as? CommandError)?.message ?? "The connection to this Mac was interrupted."
                    phase = .unavailable(reason)
                }
            } else {
                phase = .unavailable("This Mac is reconnecting.")
            }
            owner?.view.updateTailnet()
        }
    }

    func select(_ index: Int) {
        guard canAct, case .ready(let peers, _) = phase, peers.indices.contains(index), peers[index].setupProblem == nil else { return }
        selected = index
    }

    func continueToAdd() {
        guard canAct, case .ready(let peers, let generation) = phase, let selected else { return }
        request?.cancel()
        let connection = target.live.connection
        request = Task { [weak self] in
            let active = await connection.chatActionGeneration
            guard let self, !Task.isCancelled, self.canAct, self.selected == selected else { return }
            guard active == generation else {
                cancel()
                owner?.view.updateTailnet()
                return
            }
            // Only the existing Check button may initiate a probe.
            owner?.send(.addMachine)
            owner?.app?.addMachine?.controller.setName(peers[selected].address)
        }
    }
}
