import BastionKit
import SwiftUI

/// The saved revision, its verified Mac and this particular presentation of Bookmarks.
struct DashboardIdeaDelete: Equatable {
    struct Mac: Equatable {
        let app: ObjectIdentifier
        let connection: ObjectIdentifier
        let welcome: Data
        let generation: Int
        let epoch: UInt32
        let name: String
    }

    struct Prompt: Identifiable {
        let id = UUID()
        let target: DashboardIdeaDelete
        let generation: Int
    }

    let row: DashboardIdeaRow
    let request: BNDeleteIdea
    let machine: LiveMachineTarget
    let mac: Mac
    let list: Int
    let detail: Int
    let visit: Int
    let registration: Int
    let placement: UUID
    let window: ObjectIdentifier
    let home: Bool
    let project: BNProject?
    let workspace: WorkSelection?

    static let changed = "The Mac or idea changed. Refresh and check the saved idea."
    static let unavailable = "Reconnect to this Mac and refresh before deleting."
    static let failed = "The Mac couldn’t confirm deletion. Refresh to check the saved idea."

    static func problem(_ error: Error) -> String {
        switch (error as? CommandError)?.code {
        case .failedPrecondition: "The idea changed or a build is starting. Refresh and check again."
        case .notFound: "This idea is no longer available on this Mac. Refresh the list."
        default: failed
        }
    }
}

extension DashboardIdeas {
    /// Remember the source with each read, without keeping retired connections alive.
    func deleteMac(_ id: String) -> DashboardIdeaDelete.Mac? {
        guard let model = dashboard, !model.isFixture, let app = model.registeredApp(),
              let owner = model.owner, (app.host as? DockAppHost)?.controller === owner,
              owner.chat === app.chat, owner.work === app.work, app.work.isConnected(id),
              let commands, commands.liveWork == ObjectIdentifier(app.work), commands.isReady(id),
              let mac = LiveMachineTarget.resolve(id, in: app), !mac.welcome.isEmpty,
              !mac.welcome.contains(where: \.isWhitespace),
              app.hosts.values.count(where: { $0.welcomeHostID == mac.welcome }) == 1,
              let host = app.hosts[id], host.work.supportsIdeaDeletion,
              let epoch = host.state.epoch, let generation = app.dashboardGeneration(id),
              commands.connectionID(id) == ObjectIdentifier(mac.connection) else { return nil }
        let chips = commands.hosts().map(\.chip)
        guard chips.count(where: { $0.id == id }) == 1, let chip = chips.first(where: { $0.id.utf8.elementsEqual(id.utf8) }) else { return nil }
        let name = PairSheetModel.shown(chip.name)
        guard !name.isEmpty, chips.count(where: { PairSheetModel.shown($0.name) == name }) == 1 else { return nil }
        return .init(app: ObjectIdentifier(app), connection: ObjectIdentifier(mac.connection), welcome: Data(mac.welcome.utf8),
                     generation: generation, epoch: epoch, name: name)
    }

    /// Hit testing while SwiftUI is laying out the page would re-enter layout.
    func deleteTarget(_ row: DashboardIdeaRow, hitTest: Bool = false) -> DashboardIdeaDelete? {
        let key = row.id, id = key.hostID
        guard let model = dashboard, model.page == .ideas, let app = model.registeredApp(),
              let owner = model.owner, let board = owner.dashboard, board.model === model,
              board.isInHome || board.isInFront, board.allowsPresentationAction, board.canOpenWindow,
              let window = board.presentationWindow, !model.needsYou.windowHidden,
              !board.view.isHiddenOrHasHiddenAncestor, !board.view.visibleRect.isEmpty,
              !hitTest || !PageCover.isCovered(board.view),
              newIdea == nil, !quickIdea.sending, !quickIdea.confirming,
              !lists.waiting.contains(id), lists.errors[id] == nil, reading != key, readError?.key != key,
              lists.lists[id]?.count(where: { $0.ideaID == key.id }) == 1,
              case .idea(let shown) = frontItem, shown == row, key.id == row.idea.ideaID,
              let whole = current(row), let mac = deleteMac(id), listedOn[id] == mac, readOn[key] == mac,
              let machine = LiveMachineTarget.resolve(id, in: app),
              let request = BNDeleteIdea(savedID: key.id, createdMs: row.idea.createdMs, editedMs: row.idea.editedMs)
        else { return nil }
        // list_ideas omits the transcript. A newer read_idea cannot authorize deleting an older row.
        var listed = whole.idea
        listed.transcript = ""
        guard listed == row.idea, listed.title.utf8.elementsEqual(row.idea.title.utf8),
              listed.body.utf8.elementsEqual(row.idea.body.utf8), listed.summary.utf8.elementsEqual(row.idea.summary.utf8)
        else { return nil }
        let asks = DashboardAsks.of(model)
        if case .starting = asks.builds[.idea(key)] { return nil }
        guard !asks.rows.contains(where: { $0.item == .idea(key) && ($0.ask.state == "starting" || asks.retries[$0.id] == .sending) })
        else { return nil }
        var project: BNProject?
        if let scope = model.titleProject {
            let projects = app.hosts[id]?.work.projects.filter { $0.projectID == scope.projectID } ?? []
            guard scope.hostID.utf8.elementsEqual(id.utf8), projects.count == 1, let current = projects.first,
                  current.projectID.utf8.elementsEqual(scope.projectID.utf8), !current.chief else { return nil }
            project = current
        }
        return DashboardIdeaDelete(row: row, request: request, machine: machine, mac: mac,
                                   list: lists.read, detail: readNumber, visit: model.forward, registration: model.appGeneration,
                                   placement: board.placement, window: ObjectIdentifier(window), home: board.isInHome,
                                   project: project, workspace: app.work.selected)
    }

    func deleteHint(_ row: DashboardIdeaRow) -> String? {
        let id = row.id.hostID
        guard let model = dashboard, !model.isFixture, let app = model.registeredApp(),
              commands?.liveWork == ObjectIdentifier(app.work), !lists.waiting.contains(id),
              BNDeleteIdea(savedID: row.id.id, createdMs: row.idea.createdMs, editedMs: row.idea.editedMs) != nil else { return nil }
        guard LiveMachineTarget.resolve(id, in: app) != nil else { return DashboardIdeaDelete.unavailable }
        guard app.hosts[id]?.work.supportsIdeaDeletion == true else { return "Update this Mac to delete saved ideas." }
        guard reading != row.id, let whole = current(row) else { return nil }
        if deleteMac(id) == nil || listedOn[id] != readOn[row.id] || whole.idea.editedMs != row.idea.editedMs {
            return DashboardIdeaDelete.changed
        }
        return nil
    }
}

struct DashboardIdeaDeleteDialog: View {
    @ObservedObject var ideas: DashboardIdeas
    let prompt: DashboardIdeaDelete.Prompt
    let look: DashboardLook
    @FocusState private var cancelFocused: Bool

    var body: some View {
        let target = prompt.target
        let sending = ideas.sendingDelete != nil
        ZStack {
            look.shade(0.45).contentShape(Rectangle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 14) {
                Text("Delete “\(target.row.title)” from \(target.mac.name)?")
                    .font(look.ui(16, .semibold)).foregroundStyle(look.strong)
                    .lineLimit(4).truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("ideas.delete.title")
                Text("This permanently removes the saved idea and its photos from that Mac. Talks and existing builds stay intact. You can’t undo this.")
                    .font(look.ui(13)).foregroundStyle(look.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ideas.delete.scope")
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { ideas.cancelDelete(prompt.id) }
                        .keyboardShortcut(.defaultAction)
                        .focused($cancelFocused)
                        .accessibilityIdentifier("ideas.delete.cancel")
                    Button(sending ? "Deleting…" : "Delete idea", role: .destructive) { ideas.confirmDelete(prompt.id) }
                        .tint(look.red)
                        .accessibilityIdentifier("ideas.delete.confirm")
                }
                .disabled(sending)
            }
            .padding(20)
            .frame(maxWidth: 420)
            .background(look.card, in: RoundedRectangle(cornerRadius: look.innerRadius))
            .padding()
            .accessibilityElement(children: .contain)
            .onExitCommand { ideas.cancelDelete(prompt.id) }
        }
        .onAppear {
            ideas.presentedDelete(prompt.id)
            cancelFocused = true
        }
        .onChange(of: ideas.deleteTarget(target.row)) { _, current in
            if current != target, ideas.deletePrompt?.id == prompt.id { ideas.retireDelete() }
        }
        .onDisappear {
            if ideas.deletePrompt?.id == prompt.id { ideas.retireDelete() }
        }
    }
}
