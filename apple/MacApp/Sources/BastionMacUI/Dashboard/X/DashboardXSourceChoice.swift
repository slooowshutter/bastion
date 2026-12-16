import AppKit
import BastionKit

/// Each entry selects a different stored copy. Build it remains a separate
/// review of the projects and agents on the Mac that owns that copy.
struct DashboardXSourceChoice: Equatable {
    /// A connection object can receive a new welcome while older pages are
    /// still in the list. Record the session when requesting the page.
    struct Session: Equatable {
        let app: ObjectIdentifier
        let connection: ObjectIdentifier
        let welcome: Data
        let device: Data
        let generation: Int
        let epoch: UInt32

        @MainActor init?(_ id: String, in dashboard: DashboardModel?) {
            guard let model = dashboard?.registeredApp(),
                  let target = LiveMachineTarget.resolve(id, in: model), !target.welcome.isEmpty,
                  model.hosts.values.count(where: { $0.welcomeHostID == target.welcome }) == 1,
                  let generation = model.dashboardGeneration(id), let epoch = model.hosts[id]?.state.epoch else { return nil }
            app = ObjectIdentifier(model)
            connection = ObjectIdentifier(target.connection)
            welcome = Data(target.welcome.utf8)
            device = Data(target.record.deviceID.utf8)
            self.generation = generation
            self.epoch = epoch
        }
    }

    struct Copy: Equatable {
        let id: DashboardRowKey
        let name: String
        let session: Session
        let user: Data
        let json: Data
        let list: Int
    }

    let current: Copy
    let copies: [Copy]
    private let visit: UUID
    private let filters: UUID
    private let placement: UUID?
    private let forward: Int
    private let appGeneration: Int

    @MainActor init?(_ row: DashboardXRow, in ideas: DashboardIdeas) {
        guard let dashboard = ideas.dashboard, ideas.canOpenBuild,
              let app = dashboard.registeredApp(), let commands = ideas.commands,
              commands.liveWork == ObjectIdentifier(app.work), let x = ideas.x, x.manyMacs,
              x.naming == nil, !row.id.id.isEmpty else { return nil }
        let visible = ideas.items
        guard case .post(let front) = visible.first(where: { $0.id == ideas.selection }) ?? visible.first,
              front == row, front.post.json.utf8.elementsEqual(row.post.json.utf8) else { return nil }

        let names = commands.hosts().map(\.chip)
        let copies = visible.compactMap { item -> Copy? in
            guard case .post(let other) = item, other.id.id.utf8.elementsEqual(row.id.id.utf8) else { return nil }
            let host = other.id.hostID
            guard let list = x.hostReads[host], !x.listing.contains(host), x.errors[host] == nil,
                  let page = x.hosts[host], !page.readingOlder, page.olderError == nil,
                  page.filter == x.filter, page.filter.keeps(other.post),
                  page.filter.folderID.isEmpty || other.post.folderIds.contains(page.filter.folderID),
                  page.rows.count(where: { $0.id == other.id }) == 1,
                  page.account.signedIn, page.account.clientIDSet, page.account.problem.isEmpty,
                  !page.account.userID.isEmpty, let user = other.loadedUser,
                  user.elementsEqual(page.account.userID.utf8),
                  let session = other.loadedSession, Session(host, in: dashboard) == session,
                  commands.isReady(host), commands.connectionID(host) == session.connection,
                  let chip = names.first(where: { $0.id == host }), names.count(where: { $0.id == host }) == 1,
                  names.count(where: { $0.name.caseInsensitiveCompare(chip.name) == .orderedSame }) == 1, chip.name != host,
                  !session.welcome.elementsEqual(chip.name.utf8), !session.device.elementsEqual(chip.name.utf8),
                  !user.elementsEqual(chip.name.utf8), OrganizationAccounts.display(chip.name) == chip.name,
                  UUID(uuidString: chip.name) == nil, !ToolCallText.sensitive(chip.name) else { return nil }
            switch x.syncs[host] {
            case .running, .failed: return nil
            case .done, nil: break
            }
            return Copy(id: other.id, name: chip.name, session: session, user: user, json: Data(other.post.json.utf8), list: list)
        }
        guard copies.count > 1, Set(copies.map(\.session.welcome)).count == copies.count,
              let current = copies.first(where: { $0.id == row.id }) else { return nil }
        self.current = current
        self.copies = copies
        visit = ideas.buildVisit
        filters = ideas.postFilterVisit
        placement = ideas.placement
        forward = dashboard.forward
        appGeneration = dashboard.appGeneration
    }

    @MainActor func pick(_ key: DashboardRowKey, in ideas: DashboardIdeas) {
        guard key != current.id, let copy = copies.first(where: {
            $0.id.hostID.utf8.elementsEqual(key.hostID.utf8) && $0.id.id.utf8.elementsEqual(key.id.utf8)
        }),
              case .post(let row) = ideas.frontItem, Self(row, in: ideas) == self else { return }
        if let owner = ideas.dashboard?.owner, owner.root.hasSheet || owner.window?.attachedSheet != nil || owner.palette.isOpen { return }
        ideas.pickPost(copy.id)
    }
}
