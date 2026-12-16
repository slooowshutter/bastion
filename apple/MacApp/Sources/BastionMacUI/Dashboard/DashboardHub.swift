import BastionKit
import Foundation

/// Only a live Tools page can offer an action. Its buttons carry a visit ID,
/// never a server's command, address or OAuth data.
@MainActor
final class DashboardHub {
    struct Row {
        let title: String?
        let progress: String?
        let problem: String?
        var browserVisit: UUID?
        let run: @MainActor () -> Void
    }

    private struct Target: Equatable {
        let mac: LiveMachineTarget
        let epoch: UInt32
        let visit: Int
    }

    private weak var app: AppModel?
    private weak var source: DashboardToolsSource?
    weak var owner: DashboardModel?
    private var selected: String?
    private var target: Target?
    private var generation: Int?
    private var version = UUID()
    private var servers: [BNMcpServer] = []
    private var pending: BNMcpServer?
    private var sawUpdate = false
    private var operation: Task<Void, Never>?
    private var problem: (name: String, text: String)?
    private var browser: UUID?
    private var project: (key: AgentsProject.ID, visit: UUID)?
    private var captured: ProjectMac?
    private var reveal: (target: Target, server: BNMcpServer)?
    var settingsApp: @MainActor () -> AppModel? = { SettingsWindowController.app }
    var openSettingsRow: @MainActor (SettingsPageID, String) -> Void = { SettingsWindowController.open(page: $0, row: $1) }

    init(app: AppModel, source: DashboardToolsSource) {
        self.app = app
        self.source = source
        app.followChanges { [weak self] in self?.refresh() }
    }

    func show(_ id: String?) {
        if id != reveal?.target.mac.record.id { reveal = nil }
        selected = id
        refresh()
    }

    private func live() -> Target? {
        guard owner?.page == .tools, let source, source.part == .servers, let id = selected else { return nil }
        let hosts = source.hosts()
        let picked = hosts.first { $0.chip.id == source.chosenHost } ?? hosts.first
        guard picked?.chip.id == id else { return nil }
        return verified(id)
    }

    private func verified(_ id: String) -> Target? {
        guard let app, let owner, !owner.isFixture, let source, source.currentApp(owner),
              DashboardToolsSource.of(owner) === source, owner.registeredApp() === app,
              let mac = LiveMachineTarget.resolve(id, in: app), source.hosts().count(where: { $0.chip.id == id }) == 1,
              let epoch = app.hosts[id]?.state.epoch else { return nil }
        if let window = owner.owner {
            guard window.work === app.work, let board = window.dashboard,
                  board.isInHome || board.isInFront else { return nil }
        }
        return Target(mac: mac, epoch: epoch, visit: owner.forward)
    }

    private func changed() {
        version = UUID()
        source?.objectWillChange.send()
    }

    // Home reads only the server stream for this Mac. A server's login
    // applies to the whole Mac, regardless of workspace overrides.
    private struct ProjectMac: Equatable {
        let target: Target
        let organization: String
        let created: UInt64
        let visit: UUID
        let overview: UUID
        let placement: UUID
    }

    struct Server: Identifiable {
        let id: String
        let name: String
        let state: BNMcpServerState
        let expired: Bool
        let review: (@MainActor () -> Void)?

        var status: (word: String, tone: DashboardToolsTone) {
            let label = DashboardToolsWords.state(state)
            return (expired ? "Login expired" : label.word, label.tone)
        }
    }

    func watchProject(_ id: AgentsProject.ID?, visit: UUID) {
        guard id != nil || project?.visit == visit else { return }
        project = id.map { ($0, visit) }
        refresh()
    }

    private func projectMac() -> ProjectMac? {
        guard let (key, visit) = project, let owner, owner.offersProjectTools,
              let board = owner.owner?.dashboard, owner.titleProject == nil || owner.titleProject == key,
              let target = verified(key.hostID), let work = app?.hosts[key.hostID]?.work,
              AgentsProject.ordered(source?.hosts() ?? []).contains(where: { $0.id == key }),
              let record = work.projects.first(where: { $0.projectID.utf8.elementsEqual(key.projectID.utf8) }),
              !record.chief else { return nil }
        return ProjectMac(target: target, organization: record.organizationID, created: record.createdMs,
                          visit: visit, overview: owner.overviewVisit, placement: board.placement)
    }

    private var canReviewProjectTools: Bool {
        guard let owner, !owner.needsYou.windowHidden, !owner.needsYou.cover.covered,
              let window = owner.owner, !window.root.hasSheet, !window.palette.isOpen, window.window?.attachedSheet == nil,
              let board = window.dashboard, board.allowsPresentationAction, board.presentationWindow != nil,
              !board.view.isHiddenOrHasHiddenAncestor else { return false }
        return true
    }

    func report(_ key: AgentsProject.ID, visit: UUID) -> [Server]? {
        guard project?.key == key, let captured, captured.visit == visit, captured == projectMac(),
              servers == app?.hosts[key.hostID]?.tools.servers,
              servers.allSatisfy({ matching($0, on: key.hostID) == $0 }) else { return nil }
        return Self.projectServers(servers) { name in
            guard eligible(name, on: key.hostID) != nil else { return nil }
            return { [weak self, version] in self?.review(name, key: key, visit: visit, version: version) }
        }
    }

    /// The agent detail needs only the public status. Only Projects can supply a recovery route.
    static func projectServers(_ servers: [BNMcpServer], review: (String) -> (@MainActor () -> Void)? = { _ in nil }) -> [Server]? {
        var ids = Set<String>(), names = Set<String>()
        var rows: [Server] = []
        for server in servers {
            let name = server.name
            guard BastionID.isValid(server.serverID), McpServerForm.isServerName(name),
                  ids.insert(server.serverID).inserted, names.insert(name).inserted else { return nil }
            rows.append(Server(id: server.serverID, name: name, state: server.state,
                               expired: server.state == .needsLogin && server.error == "The login expired. Log in again.",
                               review: review(name)))
        }
        return rows.sorted { $0.name < $1.name }
    }

    private struct Access: Equatable {
        let mac: ProjectMac
        let generation: Int
        let appGeneration: Int
        let window: ObjectIdentifier
        let project: BNProject
        let organization: BNOrganization
    }

    private func access(_ item: HomeProjectSummary, visit: UUID) -> Access? {
        let key = item.id
        guard let app, settingsApp() === app, let owner, let window = owner.owner,
              window.work === app.work, let work = NeedsYouWork.of(owner), item.current(in: work),
              !item.ambiguous, let ref = item.organizationKey, ref.hostID == key.hostID,
              ref.organizationID == item.organizationID, BastionID.isValid(ref.organizationID), BastionID.isValid(key.projectID),
              let mac = captured, report(key, visit: visit) != nil,
              let generation = app.dashboardGeneration(key.hostID), let host = app.hosts[key.hostID],
              host.record.name.utf8.elementsEqual(item.project.machine.utf8),
              let project = host.work.projects.first(where: { $0.projectID == key.projectID }),
              project.createdMs > 0, project.createdMs == item.createdMs, project.organizationID == ref.organizationID,
              project.kind == .git || project.kind == .folder, project.name.utf8.elementsEqual(item.project.name.utf8),
              host.work.organizations.count(where: { $0.organizationID == ref.organizationID }) == 1,
              app.work.settingsOrganizations.count(where: { $0 == ref }) == 1,
              let organization = host.work.organizations.first(where: { $0.organizationID == ref.organizationID }),
              organization.createdMs > 0, organization.name.utf8.elementsEqual(item.organization.utf8),
              OrganizationAccounts.display(organization.name) == organization.name,
              app.work.organizationHost(of: ref)?.organization == organization else { return nil }
        return Access(mac: mac, generation: generation, appGeneration: owner.appGeneration,
                      window: ObjectIdentifier(window), project: project, organization: organization)
    }

    /// The account picker normally falls back to the current workspace.
    /// A link from Projects must either open its precise organization or do nothing.
    func reviewAccess(_ item: HomeProjectSummary, visit: UUID) -> (@MainActor () -> Void)? {
        guard let target = access(item, visit: visit), let ref = item.organizationKey else { return nil }
        return { [weak self, version] in
            guard let self, self.version == version, let app = self.app, self.canReviewProjectTools,
                  self.access(item, visit: visit) == target else { return }
            app.work.send(OrganizationSettingsAction.choose(ref))
            guard app.work.settingsOrganization == ref, self.settingsApp() === app else { return }
            self.openSettingsRow(.account, OrganizationSettingsID.tools)
        }
    }

    func setupServers(_ item: HomeProjectSummary, visit: UUID) -> (@MainActor () -> Void)? {
        serverSettings(item, visit: visit, empty: true)
    }

    func addAnotherServer(_ item: HomeProjectSummary, visit: UUID) -> (@MainActor () -> Void)? {
        serverSettings(item, visit: visit, empty: false)
    }

    private func serverSettings(_ item: HomeProjectSummary, visit: UUID, empty: Bool) -> (@MainActor () -> Void)? {
        guard servers.isEmpty == empty, let target = access(item, visit: visit),
              let owner, let work = NeedsYouWork.of(owner),
              let window = owner.owner?.dashboard?.presentationWindow else { return nil }
        // The version changes with every inventory update. Access also checks the live report before refresh.
        return { [weak self, weak owner, weak work, weak window, version] in
            guard let self, self.version == version, self.canReviewProjectTools,
                  let owner, self.owner === owner, let work, NeedsYouWork.of(owner) === work,
                  let board = owner.owner?.dashboard, board.model === owner, board.canOpenWindow,
                  let window, board.presentationWindow === window,
                  !board.view.visibleRect.isEmpty, !PageCover.isCovered(board.view, in: board.view.visibleRect),
                  self.servers.isEmpty == empty, self.access(item, visit: visit) == target,
                  self.app?.chat.part5.openAgentsPage != nil else { return }
            self.source?.openServers(item.id.hostID)
        }
    }

    private func review(_ name: String, key: AgentsProject.ID, visit: UUID, version: UUID) {
        guard self.version == version, let owner, let source, let captured, canReviewProjectTools,
              report(key, visit: visit) != nil, let server = eligible(name, on: key.hostID) else { return }
        reveal = (captured.target, server)
        source.chosenHost = key.hostID
        source.part = .servers
        owner.page = .tools
    }

    func highlighted(on id: String) -> String? {
        guard let reveal, reveal.target.mac.record.id == id, reveal.target == live(),
              matching(reveal.server) != nil else { return nil }
        return reveal.server.name
    }

    /// The reply and the host stream can arrive in either order. The stream
    /// alone supplies the rows, including the final count of available tools.
    func refresh() {
        let current = live()
        let snapshot = projectMac()
        let latest = (current ?? snapshot?.target).flatMap { app?.hosts[$0.mac.record.id]?.tools.servers } ?? []
        let different = snapshot != captured
        captured = snapshot
        if current != target {
            operation?.cancel()
            operation = nil
            browser = nil
            pending = nil
            problem = nil
            generation = nil
            target = current
            servers = latest
            changed()
            guard let current else { return }
            Task { [weak self] in
                let ready = await current.mac.connection.chatActionGeneration
                guard let self, self.target == current, self.live() == current else { return }
                self.generation = ready
                self.changed()
            }
        } else if different || latest != servers {
            servers = latest
            problem = nil
            changed()
        }
        guard let pending else { return }
        guard let latest = matching(pending) else {
            operation?.cancel()
            operation = nil
            self.pending = nil
            changed()
            return
        }
        if latest != pending { sawUpdate = true }
        guard operation == nil, sawUpdate, latest.state != .connecting else { return }
        self.pending = nil
        if latest.state == .ready, let name = current?.mac.record.name {
            let count = DashboardToolsWords.count(Int(latest.toolCount), "tool")
            let text = "\(latest.name) is connected on \(PairSheetModel.shown(name)): \(count)"
            (app?.host as? DockAppHost)?.controller.palette.say(text)
        }
        changed()
    }

    private func matching(_ expected: BNMcpServer, on host: String? = nil) -> BNMcpServer? {
        guard let id = host ?? selected, let list = app?.hosts[id]?.tools.servers else { return nil }
        let matches = list.filter { $0.name == expected.name || $0.serverID == expected.serverID }
        guard matches.count == 1, let entry = matches.first else { return nil }
        var config = entry
        config.state = expected.state
        config.error = expected.error
        config.toolCount = expected.toolCount
        config.secretsSet = expected.secretsSet
        guard config == expected, config.url.utf8.elementsEqual(expected.url.utf8),
              config.command.elementsEqual(expected.command, by: { $0.utf8.elementsEqual($1.utf8) }) else { return nil }
        return entry
    }

    private func eligible(_ name: String, on host: String? = nil) -> BNMcpServer? {
        guard let server = servers.first(where: { $0.name == name }),
              BastionID.isValid(server.serverID), server.enabled,
              server.state == .failed || (server.state == .needsLogin && server.transport == .http && server.auth == .oauth),
              server.transport == .http || server.transport == .stdio,
              McpServerForm(server: server).validate().isEmpty,
              matching(server, on: host) == server else { return nil }
        return server
    }

    func row(_ item: DashboardToolsServer, on id: String) -> Row? {
        guard let target, target.mac.record.id == id, generation != nil, live() == target,
              item.inHub, McpServerForm.isServerName(item.name) else { return nil }
        if pending?.name == item.name, pending?.state == item.state {
            if let browser {
                let message = "Waiting for \(item.name) in your browser"
                guard let pending, pending.state == .needsLogin, eligible(item.name) == pending,
                      DashboardToolsServer.make(servers: [pending], lists: []).first == item,
                      let owner, let board = owner.owner?.dashboard, let window = board.presentationWindow
                else { return Row(title: nil, progress: message, problem: nil, run: {}) }
                return Row(title: "Cancel", progress: message, problem: nil, browserVisit: browser) {
                    [weak self, weak owner, weak window, version, placement = board.placement] in
                    guard let self, self.version == version, self.browser == browser,
                          let owner, self.owner === owner, self.canReviewProjectTools,
                          let board = owner.owner?.dashboard, board.model === owner, board.placement == placement,
                          let window, board.presentationWindow === window, board.canOpenWindow,
                          !board.view.visibleRect.isEmpty, !PageCover.isCovered(board.view, in: board.view.visibleRect),
                          let target = self.target, self.live() == target, let operation = self.operation,
                          let server = self.pending, self.eligible(server.name) == server else { return }
                    // The browser visit ends before finish is sent. Only the login task
                    // releases the app-wide lock, once its catcher has stopped.
                    operation.cancel()
                    self.browser = nil
                    self.operation = nil
                    self.pending = nil
                    self.changed()
                }
            }
            return Row(title: nil, progress: item.state == .needsLogin ? "Logging in…" : "Connecting…", problem: nil, run: {})
        }
        guard let server = eligible(item.name), server.state == item.state,
              DashboardToolsServer.make(servers: [server], lists: []).first == item else { return nil }
        let name = item.name
        let title = server.state == .failed ? "Try again" : "Log in"
        return Row(title: pending == nil ? title : nil, progress: nil, problem: problem?.name == name ? problem?.text : nil) {
            [weak self, version] in self?.start(name, version: version)
        }
    }

    private func start(_ name: String, version: UUID) {
        guard self.version == version, pending == nil, let app, let target, let generation,
              live() == target, let server = eligible(name) else { return }
        let login = server.state == .needsLogin
        if login {
            guard !app.loginRunning else {
                problem = (name, "Finish the open login first.")
                changed()
                return
            }
            app.loginRunning = true
        }
        problem = nil
        sawUpdate = false
        pending = server
        operation = Task { [weak self, weak app] in
            defer { if login { app?.loginRunning = false } }
            guard let self, let app else { return }
            do {
                let reply = try await self.send(server, target: target, generation: generation, open: app.openLoginPage)
                guard !Task.isCancelled, self.pending == server else { return }
                self.operation = nil
                if reply.state != .connecting, reply.state != .ready { self.sawUpdate = true }
                self.refresh()
            } catch {
                guard !Task.isCancelled, self.pending == server else { return }
                self.pending = nil
                self.operation = nil
                let reason: String
                switch error {
                case is McpLoginFlow.RefusedPage: reason = McpLoginFlow.RefusedPage().description
                case is McpLoginFlow.LateHost: reason = McpLoginFlow.LateHost().description
                case is ConnectionError: reason = "The Mac changed or disconnected. Review the server in Settings."
                case is CommandError: reason = "The Mac did not confirm the action. Check the server in Settings."
                default: reason = "Login did not finish. Check the login page and try again."
                }
                self.refresh()
                if self.target == target { self.problem = (name, reason) }
                self.changed()
            }
        }
        changed()
    }

    private func send(
        _ server: BNMcpServer, target: Target, generation: Int, open: @MainActor (URL) -> Void
    ) async throws -> BNMcpServer {
        let connection = target.mac.connection
        let pin = target.mac.record.isLocal ? nil : target.mac.record.firstHostID
        @MainActor func check() throws {
            guard !Task.isCancelled, self.pending == server, self.live() == target,
                  self.generation == generation, self.matching(server) == server else { throw ConnectionError.stopped }
        }
        let request: BNCommand.OneOf_Body
        if server.state == .needsLogin {
            guard let url = URL(string: server.url) else { throw McpLoginFlow.RefusedPage() }
            let visit = UUID()
            defer {
                if browser == visit { browser = nil; changed() }
            }
            let (flow, redirect) = try await McpLoginFlow.authorize(serverURL: url, wait: Limits.oauthLoginWait) { port in
                try check()
                let start = BNBeginMcpLogin.with { $0.serverID = server.serverID; $0.redirectPort = UInt32(port) }
                let result = try await connection.runHubCommand(.beginMcpLogin(start), generation: generation, expectedHostID: pin)
                guard case .mcpLogin(let login) = result else { throw ConnectionError.stopped }
                return login
            } open: { page in
                try check()
                open(page)
                try check()
                self.browser = visit
                self.changed()
            }
            request = .finishMcpLogin(.with {
                $0.serverID = server.serverID
                $0.flowID = flow
                $0.code = redirect.code
                $0.state = redirect.state
                $0.error = redirect.error
            })
        } else {
            request = .reconnectMcpServer(.with { $0.serverID = server.serverID })
        }
        try check()
        let result = try await connection.runHubCommand(request, generation: generation, expectedHostID: pin)
        guard case .mcpServer(let reply) = result, reply.name == server.name,
              reply.serverID == server.serverID, !Task.isCancelled, live() == target,
              matching(server) != nil else { throw ConnectionError.stopped }
        return reply
    }
}
