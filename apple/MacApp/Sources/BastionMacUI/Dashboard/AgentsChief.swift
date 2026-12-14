import AppKit
import BastionKit

/// The Agents tree keeps Chief outside the project filter. Totals and Needs you
/// still come from the complete dashboard snapshot.
struct AgentsChief: Equatable {
    struct Thread: Equatable, Identifiable {
        let target: DashboardAgentTarget
        let session: Data
        let title: String
        let status: DashboardAgent.Status
        let through: UInt64?
        var id: String { target.shown.chatID }
    }

    struct Machine: Equatable, Identifiable {
        let record: HostRecord
        let welcome: Data
        let generation: Int
        let epoch: UInt32
        let name: String
        let threads: [Thread]
        var id: String { record.id }
    }

    var machines: [Machine] = []
    var status: DashboardAgent.Status? {
        machines.flatMap(\.threads).map(\.status).min { AgentsData.urgency($0) < AgentsData.urgency($1) }
    }

    static func ordinary(_ state: DashboardState) -> DashboardState {
        var result = state
        result.leads.removeAll(where: \.isChief)
        return result
    }

    /// Use the same host lists and rail dots that produced the tree. Never ask a
    /// Mac to open Chief, create a chat or follow another stream to populate it.
    @MainActor static func read(_ state: DashboardState, in model: DashboardModel) -> Self {
        guard state.leads.contains(where: \.isChief), !model.isFixture,
              let app = model.registeredApp(), let owner = model.owner,
              (app.host as? DockAppHost)?.controller === owner,
              owner.work === app.work, owner.chat === app.chat else { return Self() }
        let hosts = app.work.hosts()
        guard hosts == app.chat.hosts() else { return Self() }
        let rows = Dictionary(grouping: state.all, by: \.id)
        let chats = Dictionary(grouping: hosts.flatMap(\.work.chats), by: \.chatID)
        let names = hosts.map { $0.chip.name.isEmpty ? "Mac" : PairSheetModel.shown($0.chip.name) }
        var result = Self()
        for (index, host) in hosts.enumerated() {
            let id = host.chip.id
            let work = host.work
            guard let home = work.chief.home,
                  BastionID.isValid(home.projectID), BastionID.isValid(home.workspaceID),
                  let mac = LiveMachineTarget.resolve(id, in: app), !mac.welcome.isEmpty,
                  !mac.welcome.contains(where: \.isWhitespace), app.work.isConnected(id), app.chat.isReady(id),
                  app.hosts.values.count(where: { $0.welcomeHostID == mac.welcome }) == 1,
                  hosts.count(where: { $0.chip.id == id }) == 1, app.hosts[id]?.work == work,
                  let generation = app.dashboardGeneration(id), let epoch = app.hosts[id]?.state.epoch,
                  work.projects.count(where: \.chief) == 1,
                  work.projects.count(where: { $0.projectID == home.projectID }) == 1,
                  let project = work.projects.first(where: \.chief), project.kind == .folder,
                  project.projectID == home.projectID, project.createdMs > 0,
                  work.workspaces.count(where: { $0.projectID == project.projectID }) == 1,
                  work.workspaces.count(where: { $0.workspaceID == home.workspaceID }) == 1,
                  let space = work.workspaces.first(where: { $0.workspaceID == home.workspaceID }),
                  space.projectID == project.projectID, space.state == .ready, space.archivedMs == 0, space.createdMs > 0
            else { continue }
            let threads = work.chiefThreads.compactMap { chat -> Thread? in
                guard BastionID.isValid(chat.chatID), chats[chat.chatID]?.count == 1, chat.createdMs > 0,
                      chat.parentChatID.isEmpty, chat.state != .unspecified,
                      rows[chat.chatID]?.count == 1, let row = rows[chat.chatID]?.first, row.isChief,
                      row.hostID == id, row.workspaceID == space.workspaceID, row.parentID == nil else { return nil }
                if case .UNRECOGNIZED = chat.state { return nil }
                let target = DashboardAgentTarget(
                    shown: AgentsLink.shown(row), project: .init(hostID: id, projectID: project.projectID),
                    controller: ObjectIdentifier(app.chat), connection: ObjectIdentifier(mac.connection),
                    projectCreated: project.createdMs, workspaceCreated: space.createdMs, chatCreated: chat.createdMs,
                    kind: chat.agent, parent: chat.parentChatID, session: chat.nativeSessionID)
                // A waiting thread is still reachable while its approval stream catches up.
                // Navigation needs the host list and any held identities, never a live approval.
                if let slot = app.chat.slots[row.id], slot.chat != target.shown { return nil }
                if let held = app.chat.heldState(ofChat: row.id, onHost: id),
                   !target.matches(held.chat) || !held.chat.nativeSessionID.utf8.elementsEqual(target.session.utf8) { return nil }
                let canInspect = chat.lastSeq > 0 && chat.lastSeq < UInt64.max && chat.pendingApprovals == 0
                    && chat.state != .requiresAction && row.status != .needsYou && !app.chat.isBehind(ofChat: row.id, onHost: id)
                return Thread(target: target, session: Data(target.session.utf8),
                              title: chat.title.isEmpty ? "New thread" : PairSheetModel.shown(chat.title), status: row.status,
                              through: canInspect ? chat.lastSeq : nil)
            }
            guard !threads.isEmpty else { continue }
            let name = names[index]
            let label = names.count(where: { $0.lowercased() == name.lowercased() }) == 1 ? name : "\(name) · \(index + 1)"
            result.machines.append(Machine(record: mac.record, welcome: Data(mac.welcome.utf8), generation: generation,
                                           epoch: epoch, name: label, threads: threads))
        }
        return result
    }

    /// A window transfer, a different selection or a reconnect retires the button.
    struct Visit: Equatable {
        private let window: ObjectIdentifier
        private let placement: UUID
        private let selection: UUID
        private let forward: Int
        private let app: Int

        @MainActor init?(_ model: DashboardModel, link: AgentsLink) {
            guard model.page == .agents, link.showsChief, link.arming.onScreen, link.accessCover?.covered == false,
                  !model.needsYou.windowHidden, let owner = model.owner, link.chat === owner.chat, link.chat != nil,
                  let board = owner.dashboard, board.canOpenWindow, board.allowsPresentationAction,
                  board.isInHome || board.isInFront, let window = board.presentationWindow,
                  !board.view.isHiddenOrHasHiddenAncestor, !board.view.visibleRect.isEmpty else { return nil }
            self.window = ObjectIdentifier(window)
            placement = board.placement
            selection = link.accessVisit
            forward = model.forward
            app = model.appGeneration
        }

        @MainActor func open(_ thread: Thread, on machine: Machine, in model: DashboardModel) {
            let link = AgentsLink.of(model)
            guard self == Self(model, link: link), let owner = model.owner, let board = owner.dashboard,
                  !PageCover.isCovered(board.view), let chat = owner.chat, machine.threads.contains(thread),
                  model.chief.machines.contains(machine),
                  AgentsChief.read(model.state, in: model).machines.contains(machine),
                  let agent = AgentsData.agent(thread.id, in: model.state),
                  chat.movedReason(of: thread.target.shown) == nil,
                  chat.chats(ofWorkspace: agent.workspaceID, onHost: machine.id).contains(where: thread.target.matches)
            else { return }
            if board.isDetached { owner.window?.makeKeyAndOrderFront(nil) }
            // WorkController.show dispatches this workspace through its Chief place.
            DashboardController.openChat(agent, in: owner)
        }
    }
}
