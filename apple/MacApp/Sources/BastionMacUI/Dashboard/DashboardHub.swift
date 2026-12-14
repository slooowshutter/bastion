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

    init(app: AppModel, source: DashboardToolsSource) {
        self.app = app
        self.source = source
        app.followChanges { [weak self] in self?.refresh() }
    }

    func show(_ id: String?) {
        selected = id
        refresh()
    }

    private func live() -> Target? {
        guard let app, let owner, owner.page == .tools, !owner.isFixture,
              let source, source.part == .servers, source.currentApp(owner),
              DashboardToolsSource.of(owner) === source, owner.registeredApp() === app,
              let id = selected, let mac = LiveMachineTarget.resolve(id, in: app),
              let epoch = app.hosts[id]?.state.epoch else { return nil }
        if let window = owner.owner {
            guard window.work === app.work, let board = window.dashboard,
                  board.isInHome || board.isInFront else { return nil }
        }
        let hosts = source.hosts()
        let picked = hosts.first { $0.chip.id == source.chosenHost } ?? hosts.first
        guard picked?.chip.id == id, hosts.filter({ $0.chip.id == id }).count == 1 else { return nil }
        return Target(mac: mac, epoch: epoch, visit: owner.forward)
    }

    private func changed() {
        version = UUID()
        source?.objectWillChange.send()
    }

    /// The reply and the host stream can arrive in either order. The stream
    /// alone supplies the rows, including the final count of available tools.
    func refresh() {
        let current = live()
        let latest = current.flatMap { app?.hosts[$0.mac.record.id]?.tools.servers } ?? []
        if current != target {
            operation?.cancel()
            operation = nil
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
        } else if latest != servers {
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

    private func matching(_ expected: BNMcpServer) -> BNMcpServer? {
        guard let id = selected, let list = app?.hosts[id]?.tools.servers else { return nil }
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

    private func eligible(_ name: String) -> BNMcpServer? {
        guard let server = servers.first(where: { $0.name == name }),
              BastionID.isValid(server.serverID), server.enabled,
              server.state == .failed || (server.state == .needsLogin && server.transport == .http && server.auth == .oauth),
              server.transport == .http || server.transport == .stdio,
              McpServerForm(server: server).validate().isEmpty,
              matching(server) == server else { return nil }
        return server
    }

    func row(_ item: DashboardToolsServer, on id: String) -> Row? {
        guard let target, target.mac.record.id == id, generation != nil, live() == target,
              item.inHub, McpServerForm.isServerName(item.name) else { return nil }
        if pending?.name == item.name, pending?.state == item.state {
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
            let (flow, redirect) = try await McpLoginFlow.authorize(serverURL: url, wait: Limits.oauthLoginWait) { port in
                try check()
                let start = BNBeginMcpLogin.with { $0.serverID = server.serverID; $0.redirectPort = UInt32(port) }
                let result = try await connection.runHubCommand(.beginMcpLogin(start), generation: generation, expectedHostID: pin)
                guard case .mcpLogin(let login) = result else { throw ConnectionError.stopped }
                return login
            } open: { page in
                try check()
                open(page)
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
