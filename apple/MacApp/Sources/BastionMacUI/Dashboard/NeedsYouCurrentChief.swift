import AppKit
import BastionKit

/// The displayed capability belongs to one snapshot. In particular, an absent or stale
/// snapshot must never turn an already checked answer into an unchecked one.
struct NeedsYouCurrentChief: Equatable, Sendable {
    let machine: LiveMachineTarget
    let welcomeGeneration: Int
    let epoch: UInt32
    let checked: Bool
    let workspaceCreated: UInt64?
    let projectID: String?

    @MainActor init?(_ chief: NeedsYouChief, in app: AppModel?, allowingRemoval: Bool = false) {
        let id = chief.hostID
        guard let app, let machine = LiveMachineTarget.resolve(id, in: app),
              !machine.welcome.isEmpty, !machine.welcome.contains(where: \.isWhitespace),
              machine.record.name.utf8.elementsEqual(chief.hostName.utf8),
              let host = app.hosts[id], let epoch = host.state.epoch, let generation = app.dashboardGeneration(id),
              host.toolSnapshotGeneration == generation, !chief.item.itemID.isEmpty else { return nil }
        let items = host.work.chief.items.filter { $0.itemID == chief.item.itemID }
        guard (allowingRemoval && items.isEmpty)
                || (items.count == 1 && CheckedChiefAnswer.matches(items[0], chief.item)),
              !host.work.supportsCheckedChiefAnswers
                || (BastionID.isValid(machine.welcome) && CheckedChiefAnswer.eligible(chief.item)) else { return nil }
        let spaces = host.work.workspaces.filter { $0.workspaceID == chief.item.workspaceID && NeedsYouWorkState.counts($0) }
        guard spaces.count <= 1 else { return nil }
        if let space = spaces.first {
            let name = space.name.isEmpty ? "New workspace" : space.name
            let projects = host.work.projects.filter { $0.projectID == space.projectID }
            guard name.utf8.elementsEqual(chief.workspace.utf8), projects.count <= 1,
                  (projects.first?.name ?? "").utf8.elementsEqual(chief.project.utf8) else { return nil }
        } else if chief.opensWorkspace {
            return nil
        }
        self.machine = machine
        welcomeGeneration = generation
        self.epoch = epoch
        checked = host.work.supportsCheckedChiefAnswers
        workspaceCreated = spaces.first?.createdMs
        projectID = spaces.first?.projectID
    }
}

extension NeedsYouChief {
    var canReviewOnHome: Bool {
        guard let current, current.checked, hasQuestionKeys, !item.choices.isEmpty,
              NeedsYouTestReceipt.safe(hostName) else { return false }
        return item.workspaceID.isEmpty || (opensWorkspace && (current.workspaceCreated ?? 0) > 0
            && NeedsYouTestReceipt.safe(workspace))
    }
}

/// One click in one presentation. The host publishes a removal before returning its reply,
/// so the final check permits absence, but never a replacement with the same item ID.
@MainActor
struct NeedsYouChiefSubmission {
    static let unconfirmed = "The Mac didn’t confirm this answer. Check Needs you before trying again."

    let chief: NeedsYouChief
    let target: NeedsYouCurrentChief
    let command: BNCommand.OneOf_Body
    private let generation: Int
    private let shown: NeedsYouModel.Shown
    private let note: String
    private let placement: UUID
    private let selection: UUID
    private let overview: UUID
    private let registration: Int
    private let forward: Int
    private let layout: PageLayout

    init?(_ chief: NeedsYouChief, choice: String, note: String, homeToken: UUID?, in model: DashboardModel) {
        guard let target = chief.current, let placement = model.owner?.dashboard?.placement,
              let shown = model.needsYou.shown[chief.id], let generation = shown.chiefGeneration,
              shown.card == .chief(chief.card) else { return nil }
        if let homeToken {
            guard shown.workPage == .overview, shown.token == homeToken, chief.canReviewOnHome,
                  note.isEmpty, !choice.isEmpty else { return nil }
        } else {
            guard shown.workPage == .needsYou, model.needsYou.picked == chief.id else { return nil }
        }
        if target.checked {
            guard let request = CheckedChiefAnswer.request(chief.item, choiceID: choice, note: note) else { return nil }
            command = .answerCurrentChiefItem(request)
        } else {
            var request = BNAnswerChiefItem()
            request.itemID = chief.item.itemID
            request.choiceID = choice
            request.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
            command = .answerChiefItem(request)
        }
        self.chief = chief
        self.target = target
        self.generation = generation
        self.shown = shown
        self.note = note
        self.placement = placement
        selection = model.needsYou.failureVisit
        overview = model.overviewVisit
        registration = model.appGeneration
        forward = model.forward
        layout = model.layout()
    }

    func visible(in model: DashboardModel, work: NeedsYouWork) -> Bool {
        guard model.page == shown.workPage, model.overviewVisit == overview, model.forward == forward,
              model.appGeneration == registration, model.layout() == layout,
              model.owner?.dashboard?.placement == placement, model.artifacts == nil,
              model.activeAtWorkMenu == nil, !model.needsYou.windowHidden, !model.needsYou.cover.covered,
              NeedsYouWork.of(model) === work else { return false }
        if shown.workPage == .overview {
            return shown.homeProjectVisit == model.needsYou.projectVisit && model.acceptsOverviewAction(overview)
        }
        return model.needsYou.picked == chief.id && model.needsYou.failureVisit == selection
            && work.answerPlacement(in: model) == placement
    }

    func current(in model: DashboardModel, work: NeedsYouWork, afterReply: Bool = false) -> Bool {
        guard let app = work.source.testApp?(), model.registeredApp() === app,
              model.owner?.work === app.work, model.appGeneration == registration,
              NeedsYouCurrentChief(chief, in: app, allowingRemoval: afterReply) == target else { return false }
        if afterReply { return true }
        return app.appIsActive() && visible(in: model, work: work) && model.needsYou.shown[chief.id] == shown
            && model.needsYouArmed(chief.id, card: shown.card)
            && !model.needsYou.tooTall.contains(chief.id)
            && (work.notes[chief.id] ?? "").utf8.elementsEqual(note.utf8)
    }

    func send() async -> String? {
        let machine = target.machine
        do {
            switch command {
            case .answerCurrentChiefItem(let request):
                let reply = try await machine.connection.answerCurrentChiefItem(
                    request, generation: generation, expectedHostID: machine.welcome)
                guard CheckedChiefAnswer.accepts(reply, for: request) else { return Self.unconfirmed }
            case .answerChiefItem(let request):
                let reply = try await machine.connection.answerChiefItem(
                    request, generation: generation, expectedHostID: machine.welcome)
                guard NeedsYouWorkSource.matches(reply, command) else { return Self.unconfirmed }
            default: return NeedsYouWork.changed
            }
            return nil
        } catch {
            return Self.unconfirmed
        }
    }
}
