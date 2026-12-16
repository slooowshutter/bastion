import AppKit
import BastionKit
import SwiftUI

/// The comparison above the checklist can include checks of workspace accounts.
/// Only an explicit, default-account check on both Macs can supply a checklist.
@MainActor
final class DashboardSetupChecks: ObservableObject {
    private struct Mac: Equatable {
        let live: LiveMachineTarget
        let generation: Int
        let epoch: UInt32
        let clock: TimeInterval
        let registry: [String]
        let initial: DashboardCheckMac
    }

    private struct Target: Equatable {
        let first: Mac
        let second: Mac
        let visit: Int
        let placement: UUID
        let registration: Int
    }

    enum Action {
        case check, copy(String), move(String, up: Bool), skip(String), restore(String)
    }

    private weak var app: AppModel?
    private weak var source: DashboardToolsSource?
    private var pair: DashboardCheckPair?
    private var target: Target?
    private var generations: (Int, Int)?
    private var task: Task<Void, Never>?
    private var plan: AgentSetupPlan?
    private(set) var message: String?
    private(set) var checking = false
    @Published private(set) var revision = UUID()

    init(_ app: AppModel, source: DashboardToolsSource) {
        self.app = app
        self.source = source
    }

    private func current() -> Target? {
        guard let pair, let app, let source, source.part == .agents,
              let model = source.hub?.owner, model.page == .tools, !model.isFixture,
              source.currentApp(model), model.registeredApp() === app, DashboardToolsSource.of(model) === source,
              let window = model.owner, window.work === app.work, let board = window.dashboard,
              board.model === model, board.allowsPresentationAction, board.isInHome || board.isInFront,
              !model.needsYou.windowHidden, !model.needsYou.cover.covered else { return nil }

        func mac(_ id: String) -> Mac? {
            guard source.isReady(id), source.hasCurrentWork(id),
                  let live = LiveMachineTarget.resolve(id, in: app), BastionID.isValid(live.welcome),
                  let host = app.hosts[id], let epoch = host.state.epoch,
                  let generation = app.dashboardGeneration(id), let clock = host.verifiedClockOffset, clock.isFinite,
                  app.pairing.protocolVersion(ofHost: id) == Limits.protocolVersion,
                  let shown = source.checkMacs.first(where: { $0.id == id }),
                  shown.name.utf8.elementsEqual(live.record.name.utf8) else { return nil }
            let agents = host.work.agents
            let registry = agents.compactMap { AgentKinds.launchFingerprint($0) }
            guard registry.count == agents.count else { return nil }
            return Mac(live: live, generation: generation, epoch: epoch, clock: clock, registry: registry,
                       initial: DashboardCheckMac(id: id, name: shown.name, agents: agents))
        }
        guard let left = mac(pair.first), let right = mac(pair.second), left.live.welcome != right.live.welcome,
              left.live.connection !== right.live.connection else { return nil }
        return Target(first: left, second: right, visit: model.forward,
                      placement: board.placement, registration: model.appGeneration)
    }

    func select(_ pair: DashboardCheckPair?) {
        self.pair = pair
        refresh()
    }

    /// Pin both sockets before enabling the button. This does not send a command.
    func refresh() {
        let next = current()
        guard next != target || !warningsCurrent else { return }
        task?.cancel()
        task = nil
        target = next
        plan = nil
        generations = nil
        checking = false
        message = nil
        revision = UUID()
        guard let next else { return }
        task = Task { [weak self] in
            let left = await next.first.live.connection.chatActionGeneration
            let right = await next.second.live.connection.chatActionGeneration
            guard !Task.isCancelled, let self else { return }
            task = nil
            guard next == current() else { refresh(); return }
            if let left, let right { generations = (left, right) }
            revision = UUID()
        }
    }

    private var warningsCurrent: Bool {
        guard let plan else { return true }
        guard let work = app?.hosts[plan.second.id]?.work else { return false }
        return plan.second.withWorkspaceWarnings(in: work) == plan.second
    }

    var ready: Bool { generations != nil && target == current() && warningsCurrent }
    var report: AgentSetupPlan? { ready ? plan : nil }

    func reorder(_ id: String, key: KeyEquivalent, modifiers: EventModifiers, revision shown: UUID) -> Bool {
        guard modifiers.intersection([.control, .command, .option, .shift]) == .option,
              key == .upArrow || key == .downArrow, task == nil, revision == shown, let steps = report?.steps,
              let index = steps.firstIndex(where: { $0.id == id }),
              steps.indices.contains(key == .upArrow ? index - 1 : index + 1) else { return false }
        perform(.move(id, up: key == .upArrow), revision: shown)
        return true
    }

    func perform(_ action: Action, revision shown: UUID) {
        guard shown == revision, task == nil, let target, let (left, right) = generations,
              ready, let app else { return }
        if case .check = action {
            checking = true
            plan = nil
        }
        message = nil
        revision = UUID()
        task = Task { [weak self] in
            guard let self else { return }
            defer {
                if !Task.isCancelled {
                    checking = false
                    task = nil
                    revision = UUID()
                }
            }
            @MainActor func valid() -> Bool { !Task.isCancelled && self.current() == target && self.warningsCurrent }
            @MainActor func connected() async -> Bool {
                guard valid(), await target.first.live.connection.chatActionGeneration == left,
                      await target.second.live.connection.chatActionGeneration == right else { return false }
                return valid()
            }
            @MainActor func invalidate() {
                guard !Task.isCancelled else { return }
                self.plan = nil
                self.generations = nil
                self.message = "The Macs changed. Select them again."
            }
            guard await connected() else { invalidate(); return }
            switch action {
            case .check:
                guard let first = await read(target.first, generation: left, current: valid),
                      let second = await read(target.second, generation: right, current: valid),
                      await connected(), let work = app.hosts[second.id]?.work else { invalidate(); return }
                plan = AgentSetupPlan(first: first, second: second.withWorkspaceWarnings(in: work))
                if plan == nil { message = "Couldn’t confirm this pair of Macs." }
            case .move(let id, let up): plan?.move(id, up: up)
            case .skip(let id): plan?.skip(id)
            case .restore(let id): plan?.restore(id)
            case .copy(let id):
                guard let plan, let step = plan.steps.first(where: { $0.id == id }),
                      AgentInstall.commands[id] == step.command else { return }
                let board = app.chat.pasteboard
                board.prepareForNewContents(with: .currentHostOnly)
                message = board.setString(step.command, forType: .string)
                    ? "Copied. Run the command on \(plan.second.name), then check again."
                    : "Couldn’t copy the install command."
            }
        }
    }

    private func read(_ mac: Mac, generation: Int, current: @MainActor () -> Bool) async -> DashboardCheckMac? {
        var checks = mac.initial.checks
        for kind in AgentKinds.all where checks[kind.builtInID] == .unchecked {
            let id = kind.builtInID
            guard current(), let agent = app?.hosts[mac.initial.id]?.work.agents.first(where: { $0.agentID == id })
            else { return nil }
            do {
                checks[id] = try await mac.live.connection.checkAgent(
                    agent, generation: generation, expectedHostID: mac.live.welcome)
            } catch {
                // A failed check cannot establish that an install is needed.
                checks[id] = .unknown
            }
            guard current() else { return nil }
        }
        return DashboardCheckMac(id: mac.initial.id, name: mac.initial.name, checks: checks)
    }
}

struct DashboardAgentSetupPlan: View {
    @ObservedObject var checks: DashboardSetupChecks
    @ObservedObject var model: DashboardModel
    let pair: DashboardCheckPair
    let name: String

    var body: some View {
        let revision = checks.revision
        let plan = checks.report
        VStack(alignment: .leading, spacing: DashboardToolsMetrics.gap) {
            Divider()
            Text("Set up \(name)").font(model.look.ui(DashboardMetrics.bodyFont, .semibold))
                .foregroundStyle(model.look.strong)
            Text("Check both Macs’ built-in agents with their default accounts. Results may be cached.")
            Button(checks.checking ? "Checking both Macs…" : plan == nil ? "Check both Macs" : "Check again") {
                checks.perform(.check, revision: revision)
            }
            .disabled(!checks.ready || checks.checking)
            .accessibilityIdentifier("dashboard.setup.check")
            if let message = checks.message {
                Text(verbatim: message)
            } else if !checks.ready {
                Text("Choose two connected Macs with distinct names and verified connections.")
            }
            if let plan {
                list(plan, revision: revision)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: pair, initial: true) { _, next in checks.select(next) }
        .onChange(of: model.forward) { _, _ in checks.refresh() }
        .onChange(of: model.appGeneration) { _, _ in checks.refresh() }
        .onChange(of: model.needsYou.windowHidden) { _, _ in checks.refresh() }
        .onChange(of: model.needsYou.cover.covered) { _, _ in checks.refresh() }
        .onDisappear { checks.select(nil) }
    }

    @ViewBuilder private func list(_ plan: AgentSetupPlan, revision: UUID) -> some View {
        let rows = DashboardCheckRow.rows(plan.first, plan.second)
        let incomplete = rows.isEmpty || rows.contains { !$0.first.complete || !$0.second.complete }
        if incomplete {
            Text("Some checks are unconfirmed. Check again to verify them.").foregroundStyle(model.look.amber)
        }
        if !plan.steps.isEmpty {
            Text("Copy each command here and run it on \(plan.second.name). Copying does not install anything.")
            ForEach(plan.steps) { step in
                if let index = plan.steps.firstIndex(where: { $0.id == step.id }) {
                    row(step, index: index, plan: plan, revision: revision)
                }
            }
        } else if !plan.skipped.isEmpty {
            Text("All remaining installs are skipped.")
        } else if !incomplete {
            Text("No missing built-in agents to install from this comparison.")
        }
        ForEach(plan.skipped) { step in
            Button("Restore \(step.name)") { checks.perform(.restore(step.id), revision: revision) }
                .accessibilityIdentifier("dashboard.setup.restore.\(step.id)")
        }
        ForEach(plan.loggedOut, id: \.self) { agent in
            Text("Sign in separately to \(agent) on \(plan.second.name) for the default account.")
        }
    }

    private func row(_ step: AgentSetupPlan.Step, index: Int, plan: AgentSetupPlan, revision: UUID) -> some View {
        let id = step.id
        let canMoveUp = index > plan.steps.startIndex
        let canMoveDown = index + 1 < plan.steps.endIndex
        return VStack(alignment: .leading) {
            Text("\(index + 1). Install \(step.name)").foregroundStyle(model.look.strong)
            if let warning = step.warning { Text(verbatim: warning).foregroundStyle(model.look.amber) }
            DashboardFlow(spacing: DashboardToolsMetrics.gap, lineSpacing: DashboardToolsMetrics.gap) {
                Button("Copy command") { checks.perform(.copy(id), revision: revision) }
                    .accessibilityLabel("Copy \(step.name) install command for \(plan.second.name)")
                    .accessibilityIdentifier("dashboard.setup.copy.\(id)")
                Button("Move up", systemImage: "arrow.up") { checks.perform(.move(id, up: true), revision: revision) }
                    .labelStyle(.iconOnly).disabled(!canMoveUp)
                    .accessibilityLabel("Move \(step.name) up")
                    .accessibilityIdentifier("dashboard.setup.up.\(id)")
                Button("Move down", systemImage: "arrow.down") { checks.perform(.move(id, up: false), revision: revision) }
                    .labelStyle(.iconOnly).disabled(!canMoveDown)
                    .accessibilityLabel("Move \(step.name) down")
                    .accessibilityIdentifier("dashboard.setup.down.\(id)")
                Button("Skip") { checks.perform(.skip(id), revision: revision) }
                    .accessibilityLabel("Skip \(step.name)")
                    .accessibilityIdentifier("dashboard.setup.skip.\(id)")
            }
        }
        .onKeyPress(keys: [.upArrow, .downArrow]) { key in
            checks.reorder(id, key: key.key, modifiers: key.modifiers, revision: revision) ? .handled : .ignored
        }
        .help("Use Option and the up or down arrow to move this step.")
    }
}
