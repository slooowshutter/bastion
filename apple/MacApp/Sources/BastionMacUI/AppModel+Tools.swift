import AppKit
import BastionKit
import UserNotifications

// Fix wave "mac" (25 Nov 2026): part 4's tools, out of `AppModel.swift` as
// they were: the Tools drawer, the MCP servers and the tools of an
// organization, the sub-agents and the device tool (cards A402 to A408,
// A948, A949). The state they keep is `AppModel`'s.

// Card A408. The OAuth login of one outside server, from "Log in" of the
// MCP servers sheet (CONTRACTS-4.md 8.5). The browser opens here, in
// MacApp; the catcher is `OAuthCatcher` of BastionKit.
@MainActor
public enum McpLoginFlow {
    /// One login, in this order:
    /// 1. starts an `OAuthCatcher(wait:)` (`wait`: `Limits.oauthLoginWait`
    ///    in the app, a short one in a test) and takes its port;
    /// 2. sends `begin_mcp_login` with that port on `connection`;
    /// 3. reads `state` from the query of `authorize_url`, and calls `open`
    ///    with that URL only when `OAuthCatcher.mayOpen(_:serverURL:)` says
    ///    yes; else it stops the catcher and throws, and the sheet shows
    ///    "The server gave a login page that Bastion does not open.";
    /// 4. waits for the redirect of that `state`, then sends
    ///    `finish_mcp_login` with the `flow_id` and the `code`, `state` and
    ///    `error` of the redirect, and returns the server of its result.
    ///
    /// The catcher is stopped on every way out. `open` is
    /// `NSWorkspace.shared.open` in the app.
    public static func run(
        serverID: String, serverURL: URL, on connection: Connection, wait: TimeInterval, open: @escaping @MainActor (URL) -> Void
    ) async throws -> BNMcpServer {
        let (flowID, redirect) = try await authorize(serverURL: serverURL, wait: wait, begin: { port in
            try await connection.beginMcpLogin(serverID: serverID, redirectPort: port)
        }, open: open)
        return try await connection.finishMcpLogin(
            serverID: serverID, flowID: flowID, code: redirect.code, state: redirect.state, error: redirect.error)
    }

    /// The dashboard revalidates the live Mac before sending or opening anything.
    static func authorize(
        serverURL: URL, wait: TimeInterval, begin: @MainActor (UInt16) async throws -> BNMcpLogin,
        open: @MainActor (URL) throws -> Void
    ) async throws -> (String, OAuthRedirect) {
        let catcher = OAuthCatcher(wait: wait)
        defer { catcher.stop() }
        let port = try await catcher.start()
        let login = try await begin(port)
        guard let page = URL(string: normalized(login.authorizeURL)), OAuthCatcher.mayOpen(page, serverURL: serverURL) else {
            throw RefusedPage()
        }
        let state = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
        // Card A971c. The host may answer `begin_mcp_login` after the catcher's wait (it was offline): then the
        // catcher is closed, and a page opened now would send the owner's login to a port that no longer listens.
        guard catcher.isOpen else { throw LateHost() }
        try open(page)
        let redirect = try await withTaskCancellationHandler {
            try await catcher.redirect(forState: state)
        } onCancel: { catcher.stop() }
        return (login.flowID, redirect)
    }

    /// The URL with each percent-encoded unreserved character (`A-Z`,
    /// `a-z`, `0-9`, `-`, `.`, `_`, `~`) written as itself: the normal form
    /// of RFC 3986 6.2.2.2, the same address for every server. Every other
    /// escape stays as it is.
    static func normalized(_ url: String) -> String {
        var bytes = Array(url.utf8)
        var index = 0
        while index + 2 < bytes.count {
            if bytes[index] == UInt8(ascii: "%"), let value = UInt8(String(decoding: bytes[index + 1...index + 2], as: UTF8.self), radix: 16),
                isUnreserved(value)
            {
                bytes.replaceSubrange(index...index + 2, with: [value])
            }
            index += 1
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func isUnreserved(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"): true
        case UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "~"): true
        default: false
        }
    }

    /// Card A971c. The host answered `begin_mcp_login` after the catcher had closed: no page is opened.
    public struct LateHost: Error, CustomStringConvertible {
        public var description: String { "The host answered too late to log in. Try again." }
    }

    /// The host gave a login page that the app does not open (8.5 rule 2).
    public struct RefusedPage: Error, CustomStringConvertible {
        public var description: String { "The server gave a login page that Bastion does not open." }
    }
}

// Card A408. The wiring of part 4 in the window: the Tools drawer of the
// chat, the MCP servers sheet and its login, the "Tools" and "Sub-agents"
// tabs of the organization settings, and the device tool (CONTRACTS-4.md
// 6.1, 8.5, 11, 14.2, 14.4).
extension AppModel {
    // MARK: The Tools drawer

    /// A text for the owner. The error of a host is its message; one of the
    /// connection reads as a sentence, never as its case.
    static func text(of error: any Error) -> String {
        switch error {
        case let error as CommandError: error.message
        case AppError.noSuchHost: "it is not one of the machines of this app"
        case AppError.host(let message): message
        case ConnectionError.tooManyCommands: "Too many requests are waiting for this machine. Try again when it is connected."
        case ConnectionError.stopped: "the connection to this machine closed"
        case ConnectionError.handshakeTimeout: "this machine did not answer in time"
        case ConnectionError.badHandshake: "this machine answered in a way Bastion does not understand"
        case is CancellationError: "it was cancelled"
        default: "\(error)"
        }
    }

    func organizationID(ofWorkspace workspaceID: String, onHost hostID: String) -> String? {
        guard let work = hosts[hostID]?.work, let workspace = work.workspaces.first(where: { $0.workspaceID == workspaceID }) else { return nil }
        return work.projects.first { $0.projectID == workspace.projectID }?.organizationID
    }

    struct ToolSource: Equatable {
        let shown: ShownChat
        let machine: LiveMachineTarget
        let welcome: Int
        let epoch: UInt32
        let organization: OrganizationRef
        let organizationCreated: UInt64
        let projectID: String
        let projectCreated: UInt64
        let workspaceCreated: UInt64
        let workspaceState: BNWorkspaceState
        let chatCreated: UInt64
        let agent: String
    }

    @MainActor final class ToolVisit {
        let source: ToolSource
        var reading = false
        var again = false
        var reply: (tools: BNChatTools, generation: Int, id: UUID)?
        var changing = Set<String>()
        var changed = ChangedToolKeys()

        init(_ source: ToolSource) { self.source = source }
    }

    private func toolSource(_ shown: ShownChat) -> ToolSource? {
        let id = shown.hostID
        guard let machine = LiveMachineTarget.resolve(id, in: self), !machine.welcome.isEmpty,
              let welcome = dashboardGeneration(id), let host = hosts[id],
              host.toolSnapshotGeneration == welcome, let epoch = host.state.epoch else { return nil }
        func one<Row>(_ rows: [Row], _ key: KeyPath<Row, String>, _ id: String) -> Row? {
            guard !id.isEmpty, !id.contains(where: \.isWhitespace) else { return nil }
            let matches = rows.filter { $0[keyPath: key] == id }
            guard matches.count == 1, let row = matches.first, row[keyPath: key].utf8.elementsEqual(id.utf8) else { return nil }
            return row
        }
        let state = host.work
        guard let chat = one(state.chats, \.chatID, shown.chatID), chat.workspaceID.utf8.elementsEqual(shown.workspaceID.utf8),
              let workspace = one(state.workspaces, \.workspaceID, shown.workspaceID),
              let project = one(state.projects, \.projectID, workspace.projectID),
              let owner = one(state.organizations, \.organizationID, project.organizationID) else { return nil }
        return ToolSource(
            shown: shown, machine: machine, welcome: welcome, epoch: epoch,
            organization: OrganizationRef(hostID: id, organizationID: owner.organizationID),
            organizationCreated: owner.createdMs, projectID: project.projectID, projectCreated: project.createdMs,
            workspaceCreated: workspace.createdMs, workspaceState: workspace.state, chatCreated: chat.createdMs, agent: chat.agent)
    }

    private var visibleTools: ToolSource? {
        host.shownDrawers.contains(.tools) ? selectedToolsSource : nil
    }

    /// The composer can offer to open the drawer without starting its read.
    var selectedToolsSource: ToolSource? {
        guard let shown = chat.shown, let selected = work.selected,
              selected.hostID == shown.hostID, selected.workspace.workspaceID == shown.workspaceID,
              let source = toolSource(shown), source.chatCreated > 0, source.workspaceCreated > 0,
              selected.workspace.createdMs == source.workspaceCreated,
              selected.workspace.projectID == source.projectID, selected.project?.organizationID == source.organization.organizationID,
              source.workspaceState == .ready || source.workspaceState == .moving || source.workspaceState == .moved
        else { return nil }
        return source
    }

    func followChatTools() {
        let source = visibleTools
        guard drawerTools?.source != source else { return }
        drawerTools = source.map { ToolVisit($0) }
        if let drawerTools { readTools(drawerTools) }
    }

    func toolsDrawerModel() -> ToolsDrawerModel? {
        guard let visit = drawerTools, let reply = visit.reply, visibleTools == visit.source,
              let host = hosts[visit.source.shown.hostID] else { return nil }
        let agent = AgentKinds.name(ofAgent: visit.source.agent, in: host.work.agents)
        var model = ToolsDrawerModel(tools: reply.tools, agentName: agent, servers: host.tools.servers)
        model.readingID = reply.id
        model.changedKeys = visit.changed.keys(of: visit.source.shown.chatID)
        return model
    }

    private func current(_ visit: ToolVisit) -> Bool {
        if drawerTools === visit { return visibleTools == visit.source }
        return accountTools === visit && organizationToolsShown == visit.source.organization
            && toolSource(visit.source.shown) == visit.source
    }

    /// Coalesce refreshes only within this visit. A late response cannot request
    /// another read on behalf of the newly selected Mac.
    private func readTools(_ visit: ToolVisit) {
        guard !visit.reading else {
            visit.again = true
            return
        }
        visit.reading = true
        let source = visit.source
        let link = source.machine.connection
        Task { [weak self] in
            defer {
                visit.reading = false
                if visit.again, self?.current(visit) == true {
                    visit.again = false
                    self?.readTools(visit)
                }
            }
            do {
                guard let generation = await link.chatActionGeneration else { throw ConnectionError.stopped }
                guard self?.current(visit) == true else { return }
                let tools = try await link.listChatTools(
                    source.shown.chatID, generation: generation, expectedHostID: source.machine.welcome)
                guard self?.current(visit) == true else { return }
                guard tools.chatID.utf8.elementsEqual(source.shown.chatID.utf8) else {
                    throw CommandError(code: .failedPrecondition, message: "The tool list belongs to another chat.")
                }
                if !visit.again {
                    visit.reply = (tools, generation, UUID())
                    self?.organizationTools[source.organization] = (source, tools)
                }
            } catch {
                guard self?.current(visit) == true else { return }
                visit.reply = nil
                self?.notice("The tools of the chat were not read: \(Self.text(of: error))")
            }
            self?.render()
        }
    }

    /// A switch or a menu of the Tools drawer: for the workspace of the chat (11.2).
    func changeTool(_ action: ToolsDrawerAction) {
        guard case .set(let key, let state) = action, let visit = drawerTools, let reply = visit.reply,
              !visit.reading, visit.source.workspaceState == .ready, let model = toolsDrawerModel(),
              model.permits(action), visit.changing.insert(key).inserted else { return }
        let source = visit.source
        Task { [weak self] in
            defer { visit.changing.remove(key) }
            guard let self, self.drawerTools === visit, !visit.reading, !self.review.otherSheetIsOpen(),
                  self.toolsDrawerModel() == model else { return }
            do {
                try await source.machine.connection.setToolState(
                    organizationID: source.organization.organizationID, workspaceID: source.shown.workspaceID,
                    key: key, state: state, generation: reply.generation, expectedHostID: source.machine.welcome)
                guard self.current(visit) else { return }
                visit.changed.changed(key, in: source.shown.chatID)
                self.render()
            } catch {
                self.notice("The change on \(source.machine.record.name) could not be confirmed: \(Self.text(of: error))")
            }
        }
    }

    func setToolState(
        organizationID: String, workspaceID: String, key: String, state: BNToolState, onHost hostID: String, failed: (@MainActor () -> Void)? = nil
    ) {
        guard let connection = hosts[hostID]?.connection else {
            notice("The tool \(key) was not changed: the host is not connected.")
            failed?()
            return
        }
        Task { [weak self] in
            do {
                try await connection.setToolState(organizationID: organizationID, workspaceID: workspaceID, key: key, state: state)
            } catch {
                self?.notice("The tool \(key) was not changed: \(AppModel.text(of: error))")
                failed?()
            }
        }
    }

    /// `session_started` of a chat.
    func sessionStarted(_ chatID: String) {
        guard let drawerTools, drawerTools.source.shown.chatID == chatID, current(drawerTools) else { return }
        readTools(drawerTools)
    }

    /// An event of the `host` stream changed the tools of a host (11.3).
    func toolsChanged(_ change: ToolsChange, onHost hostID: String) {
        if let drawerTools, drawerTools.source.shown.hostID == hostID, current(drawerTools),
           change.asksForChat(
            organizationID: drawerTools.source.organization.organizationID, workspaceID: drawerTools.source.shown.workspaceID) {
            readTools(drawerTools)
        }
        // The tools of the Account page are the list of the last chat of its
        // organization: it is read again (card A949), while they show (A949b).
        if let page = organizationToolsShown, page.hostID == hostID,
           change.asksForChat(organizationID: page.organizationID, workspaceID: ""),
           let source = organizationTools[page]?.source ?? accountTools?.source,
           let live = toolSource(source.shown), live.organization == page {
            readAccountTools(live)
        }
    }

    // MARK: The menu of the host chip

    /// The menu of the host chip: "Connect again" (card A977), "Screen
    /// Sharing" for a host on the tailnet, "MCP servers…", and the two
    /// switches of the device tool for a host on the tailnet (14.2 rule 1).
    /// Card A806: the move items of the selected workspace, or the items of
    /// a `MOVED` one.
    ///
    /// Card A926. `hostID`: the machine of a chip at the top of the tab
    /// Workspaces, whose menu is this one too; `nil`, the host of the title
    /// bar's chip.
    func fullHostChipMenu(forHost chosen: String? = nil) -> NSMenu? {
        guard let hostID = chosen ?? host.model.headerHostID, let record = hosts[hostID]?.record else { return nil }
        var menu = HostChipMenu.make(endpoint: record.endpoint) { [weak self] url in self?.openScreenSharing(url) }
        menu = HostChipMenu.addServersItem(to: menu) { [weak self] in self?.openServersSheet(onHost: hostID) }
        if !record.isLocal {
            menu = HostChipMenu.addDeviceItems(to: menu, hostName: record.name, switches: record.deviceTool ?? DeviceToolSwitches()) {
                [weak self] switches in self?.setDeviceSwitches(switches, ofHost: hostID)
            }
        }
        menu = pairing.addItem(to: menu, hostID: hostID)
        // Card A806b: "Add a machine…", always on (it runs the tool of this Mac).
        let full = HostChipMenu.addMachineItem(to: addMoveItems(to: menu, hostID: hostID)) { [weak self] in self?.openAddMachine() }
        // Card A977: "Connect again", first, on while the host is not connected.
        return HostChipMenu.addConnectAgainItem(to: full, enabled: Self.canConnectAgain(hosts[hostID]?.connectionState)) { [weak self] in
            self?.connectAgain(hostID)
        }
    }

    // MARK: The MCP servers of a host (11.4): the Agents page (card A948)

    /// "MCP servers…" of a host's menu: the Settings window's Agents page,
    /// with this host, scrolled to its servers.
    public func openServersSheet(onHost hostID: String) {
        guard hosts[hostID] != nil else { return }
        serversFocus += 1
        chat.openAgentsSheet(onHost: hostID)
    }

    /// The servers and organizations of a host, with the form and the error
    /// of the Agents page when it shows that host.
    func serversModel(onHost hostID: String) -> McpServersModel {
        var model = serversPage.flatMap { $0.hostID == hostID ? $0.model : nil } ?? McpServersModel()
        guard let host = hosts[hostID] else { return model }
        model.servers = host.tools.servers
        model.organizations = host.work.organizations
        // The form of a server takes its new `secrets_set`: "Set" after a save.
        if var form = model.form, !form.isNew, let server = model.servers.first(where: { $0.serverID == form.serverID }) {
            form.secretsSet = server.secretsSet
            model.form = form
        }
        return model
    }

    private func setServersModel(onHost hostID: String, _ change: (inout McpServersModel) -> Void) {
        var model = serversPage.flatMap { $0.hostID == hostID ? $0.model : nil } ?? McpServersModel()
        change(&model)
        serversPage = (hostID, model)
        render()
    }

    /// Card A948b. What a command of the servers gave, once it came back:
    /// dropped when the Agents page shows another host now, so a slow reply
    /// never lands on another machine's page.
    private func serversReply(onHost hostID: String, _ change: (inout McpServersModel) -> Void) {
        guard chat.part5.agentsHost == hostID else { return }
        setServersModel(onHost: hostID, change)
    }

    /// What the owner did to the MCP servers of a host in the Agents page.
    func serversAction(_ action: McpServersAction, onHost hostID: String) {
        guard let host = hosts[hostID] else { return }
        switch action {
        case .add:
            // Card A948c: an open form is never replaced; it is saved or cancelled first.
            guard serversModel(onHost: hostID).form == nil else { return }
            serversFormNumber += 1
            // "On in": by default the organization of the open chat (6.1).
            let organizations = host.work.organizations.map(\.organizationID)
            let ofChat = chat.shown.flatMap { organizationID(ofWorkspace: $0.workspaceID, onHost: $0.hostID) }
            let onIn = ofChat.flatMap { organizations.contains($0) ? $0 : nil } ?? organizations.first ?? ""
            setServersModel(onHost: hostID) {
                $0.form = McpServerForm(onIn: onIn)
                $0.error = ""
            }
        case .edit(let serverID):
            guard serversModel(onHost: hostID).form == nil, let server = host.tools.servers.first(where: { $0.serverID == serverID }) else { return }
            serversFormNumber += 1
            setServersModel(onHost: hostID) {
                $0.form = McpServerForm(server: server)
                $0.error = ""
            }
        case .cancel:
            serversFormNumber += 1
            setServersModel(onHost: hostID) {
                $0.form = nil
                $0.error = ""
            }
        case .upsert(let server):
            serversCommand("The server was not saved", onHost: hostID, save: serversFormNumber) { _ = try await $0.upsertMcpServer(server) }
        case .setSecret(let serverID, let slot, let value, let seenTarget):
            // The value lives in this closure only, until the command is sent (11.4). A server that changed on
            // another device is refused: the page shows the host's words, and its row the server as it is now.
            serversCommand("The secret \(slot) was not saved", onHost: hostID, afterSave: true) {
                try await $0.setMcpSecret(serverID: serverID, slot: slot, value: value, seenTarget: seenTarget)
            }
        case .setToolState(let organizationID, let key, let state):
            serversCommand("The server was not turned off in another organization", onHost: hostID, afterSave: true) {
                try await $0.setToolState(organizationID: organizationID, workspaceID: "", key: key, state: state)
            }
        case .remove(let serverID):
            serversCommand("The server was not removed", onHost: hostID) { try await $0.removeMcpServer(serverID) }
        case .reconnect(let serverID):
            serversCommand("The server was not connected again", onHost: hostID) { _ = try await $0.reconnectMcpServer(serverID) }
        case .logIn(let serverID):
            logIn(serverID, onHost: hostID)
        }
    }

    /// One command of the servers, after the ones before it. `save`: the
    /// upsert of "Save" of the form of that number, which closes it when it
    /// worked (card A948c: that form only). `afterSave`: a secret or a
    /// setting that follows it, sent only when that upsert worked.
    private func serversCommand(
        _ what: String, onHost hostID: String, save: Int? = nil, afterSave: Bool = false,
        _ run: @escaping @MainActor (Connection) async throws -> Void
    ) {
        guard let connection = hosts[hostID]?.connection else { return }
        let previous = serversQueue
        serversQueue = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            if afterSave, self.lastSaveFailed { return }
            do {
                try await run(connection)
                if let save {
                    self.lastSaveFailed = false
                    guard save == self.serversFormNumber else { return }
                    self.serversFormNumber += 1
                    self.serversReply(onHost: hostID) {
                        $0.form = nil
                        $0.error = ""
                    }
                }
            } catch {
                if save != nil { self.lastSaveFailed = true }
                let text = "\(what): \(Self.text(of: error))"
                // The refusal of a form that the owner closed shows in the notice alone.
                if save == nil || save == self.serversFormNumber { self.serversReply(onHost: hostID) { $0.error = text } }
                self.notice(text)
            }
        }
    }

    /// "Log in" of a server (8.5). One login at a time.
    func logIn(_ serverID: String, onHost hostID: String) {
        guard let host = hosts[hostID], let server = host.tools.servers.first(where: { $0.serverID == serverID }) else { return }
        guard !loginRunning else {
            NSSound.beep()
            return
        }
        guard let serverURL = URL(string: server.url) else {
            setServersModel(onHost: hostID) { $0.error = "The URL of \(server.name) is not a URL." }
            return
        }
        loginRunning = true
        let connection = host.connection
        let open = openLoginPage
        Task { [weak self] in
            do {
                _ = try await McpLoginFlow.run(serverID: serverID, serverURL: serverURL, on: connection, wait: Limits.oauthLoginWait, open: open)
                self?.serversReply(onHost: hostID) { $0.error = "" }
            } catch {
                let text = AppModel.text(of: error)
                self?.serversReply(onHost: hostID) { $0.error = text }
                self?.notice("The login of \(server.name) did not finish: \(text)")
            }
            self?.loginRunning = false
        }
    }

    // MARK: The tools of an organization: the Account page (11.2, card A949)

    /// The tools of an organization of a host, for the Account page: the list
    /// of the last chat of the organization that was read, at the scope of the
    /// organization (`organizationToolsModel`). Nil for a host the app does
    /// not know.
    func organizationTools(of ref: OrganizationRef) -> ToolsDrawerModel? {
        guard let host = hosts[ref.hostID] else { return nil }
        let tools = organizationTools[ref].flatMap { listed in
            toolSource(listed.source.shown) == listed.source ? listed.tools : nil
        }
        return Self.organizationToolsModel(listed: tools, servers: host.tools.servers)
    }

    /// The Account page shows the tools of `ref` (nil: none, it left or its
    /// window closed). A new one is read: the list of one of its chats (the
    /// first of the host's list that is in it). With no chat, the page shows
    /// the servers alone.
    func showOrganizationTools(_ ref: OrganizationRef?) {
        guard ref != organizationToolsShown else { return }
        accountTools = nil
        organizationToolsShown = ref
        guard let ref, let host = hosts[ref.hostID],
            let chat = host.work.chats.first(where: { organizationID(ofWorkspace: $0.workspaceID, onHost: ref.hostID) == ref.organizationID }),
            let source = toolSource(ShownChat(hostID: ref.hostID, workspaceID: chat.workspaceID, chatID: chat.chatID)),
            source.organization == ref
        else { return }
        readAccountTools(source)
    }

    private func readAccountTools(_ source: ToolSource) {
        if let drawerTools, drawerTools.source == source, drawerTools.reading {
            accountTools = drawerTools
            return
        }
        if accountTools?.source != source { accountTools = ToolVisit(source) }
        if let accountTools { readTools(accountTools) }
    }

    /// A switch or a menu of the Account page's tools: for the organization,
    /// with no workspace (11.2), as the sheet's "Tools" tab sent it.
    func setOrganizationTool(_ key: String, to state: BNToolState, of ref: OrganizationRef) {
        setToolState(organizationID: ref.organizationID, workspaceID: "", key: key, state: state, onHost: ref.hostID)
    }

    /// The "Tools" tab of an organization (11.2): the keys of the last chat
    /// read for it, at the scope of the organization. A row whose state
    /// came from the workspace of that chat does not show that state, and
    /// does not guess the one of the organization either, which the app
    /// does not know: its key is in `unknownKeys`, so it shows no state and
    /// says why, and its items (on, off, and "Always" for a tool that asks)
    /// still set the organization. Its entry is left as the default (`ON`,
    /// scope `DEFAULT`, `asks` as in 10.4), with no "Use the setting of the
    /// organization". Every known server has its `server:<name>` row, also
    /// when no chat was read, so a new organization can turn a server off (6.1).
    static func organizationToolsModel(listed: BNChatTools?, servers: [BNMcpServer]) -> ToolsDrawerModel {
        var tools = listed ?? BNChatTools()
        tools.chatID = ""
        var unknown: Set<String> = []
        for index in tools.tools.indices where tools.tools[index].scope == .workspace {
            let entry = tools.tools[index]
            unknown.insert(entry.key)
            tools.tools[index].state = .on
            tools.tools[index].scope = .default
            // In state ON, a hub tool of a server and `run_agent` ask (10.4).
            tools.tools[index].asks = (entry.origin == .outside && entry.key.hasPrefix("hub:")) || entry.key == "hub:run_agent"
        }
        for server in servers where !tools.tools.contains(where: { $0.key == "server:\(server.name)" }) {
            var entry = BNToolEntry()
            entry.key = "server:\(server.name)"
            entry.name = server.name
            entry.origin = .outside
            entry.server = server.name
            entry.state = .on
            entry.scope = .default
            entry.offered = true
            tools.tools.append(entry)
        }
        if listed == nil { tools.builtinKnown = true }
        var model = ToolsDrawerModel(tools: tools, agentName: "", servers: servers)
        model.unknownKeys = unknown
        return model
    }

    /// `expected`: the host, the organization and the form that a command was
    /// sent for (cards A948b, A948c); its reply is dropped when the Agents
    /// page shows another one now, so a slow reply never lands on another
    /// organization's page or form. (Card A949: the organization's sheet,
    /// which had a list of its own, is gone.)
    private func setSubAgents(expected: (hostID: String, organizationID: String, form: Int)? = nil, _ change: (inout SubAgentsModel) -> Void) {
        guard var page = subAgentsPage else { return }
        if let expected,
            page.hostID != expected.hostID || page.model.organizationID != expected.organizationID || chat.part5.agentsHost != expected.hostID
                || subAgentsFormNumber != expected.form
        {
            return
        }
        change(&page.model)
        subAgentsPage = page
        render()
    }

    private func subAgentsAction(_ action: SubAgentsAction, onHost hostID: String) {
        guard let connection = hosts[hostID]?.connection else { return }
        // Card A948c: an open form of the page is never replaced; it is saved or cancelled first.
        let formIsOpen = subAgentsPage?.hostID == hostID && subAgentsPage?.model.form != nil
        switch action {
        case .add:
            guard !formIsOpen else { return }
            subAgentsFormNumber += 1
            setSubAgents {
                $0.form = SubAgentForm(organizationID: $0.organizationID)
                $0.error = ""
            }
        case .cancel:
            subAgentsFormNumber += 1
            setSubAgents {
                $0.form = nil
                $0.error = ""
            }
        case .read(let subagentID):
            guard !formIsOpen else { return }
            subAgentsFormNumber += 1
            subAgentsCommand("The sub-agent was not read", on: connection, onHost: hostID) { connection in
                let subagent = try await connection.readSubAgent(subagentID)
                return { $0.form = SubAgentForm(subagent: subagent) }
            }
        case .upsert(let subagent):
            subAgentsCommand("The sub-agent was not saved", on: connection, onHost: hostID) { connection in
                _ = try await connection.upsertSubAgent(subagent)
                return { $0.form = nil }
            }
        case .remove(let subagentID):
            subAgentsCommand("The sub-agent was not removed", on: connection, onHost: hostID) { connection in
                try await connection.removeSubAgent(subagentID)
                return { $0.form = nil }
            }
        }
    }

    /// Runs a command of a list of sub-agents, then changes its model with
    /// what the command gave, or shows the error.
    private func subAgentsCommand(
        _ what: String, on connection: Connection, onHost hostID: String,
        _ run: @escaping @MainActor (Connection) async throws -> @MainActor (inout SubAgentsModel) -> Void
    ) {
        // The list the command is for: its reply goes there only.
        let expected = subAgentsPage.map { (hostID: hostID, organizationID: $0.model.organizationID, form: subAgentsFormNumber) }
        Task { [weak self] in
            do {
                let change = try await run(connection)
                self?.setSubAgents(expected: expected) {
                    change(&$0)
                    $0.error = ""
                }
            } catch {
                let text = "\(what): \(AppModel.text(of: error))"
                self?.setSubAgents(expected: expected) { $0.error = text }
                self?.notice(text)
            }
        }
    }

    // MARK: The sub-agents of the Agents page (card A948)

    /// The sub-agents of one organization of a host, for the Agents page:
    /// the organization chosen there, else the one of the selected
    /// workspace, else the first, as the organization settings show one.
    /// Nil for a host with no organization.
    func subAgentsModel(onHost hostID: String) -> SubAgentsModel? {
        guard let host = hosts[hostID] else { return nil }
        let organizations = host.work.organizations.map(\.organizationID)
        guard let first = organizations.first else { return nil }
        let chosen = subAgentsPage.flatMap { $0.hostID == hostID && organizations.contains($0.model.organizationID) ? $0.model : nil }
        let ofWorkspace = work.selected.flatMap { $0.hostID == hostID ? organizationID(ofWorkspace: $0.workspace.workspaceID, onHost: hostID) : nil }
        var model = chosen ?? SubAgentsModel(organizationID: ofWorkspace.flatMap { organizations.contains($0) ? $0 : nil } ?? first)
        model.subagents = host.tools.subagents
        return model
    }

    /// The Agents page shows the sub-agents of another organization: its
    /// form closes.
    func chooseSubAgentsOrganization(_ organizationID: String, onHost hostID: String) {
        guard hosts[hostID]?.work.organizations.contains(where: { $0.organizationID == organizationID }) == true else { return }
        subAgentsPage = (hostID, SubAgentsModel(organizationID: organizationID))
        subAgentsFormNumber += 1
        render()
    }

    /// What the owner did to the sub-agents of the Agents page: the same
    /// commands as the tab of the organization settings.
    func subAgentsPageAction(_ action: SubAgentsAction, onHost hostID: String) {
        guard let model = subAgentsModel(onHost: hostID) else { return }
        if subAgentsPage?.hostID != hostID || subAgentsPage?.model.organizationID != model.organizationID {
            subAgentsPage = (hostID, model)
        }
        subAgentsAction(action, onHost: hostID)
    }

    // MARK: The device tool (14.2, 14.4)

    /// The name of this Mac for `register_device`: its computer name, with
    /// no control character, at most `Limits.deviceNameMax` characters.
    static let deviceName: String = {
        let scalars = (Foundation.Host.current().localizedName ?? "").unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let name = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
        return String((name.isEmpty ? "Mac" : name).prefix(Limits.deviceNameMax))
    }()

    /// The requests of the device tool, with the allow list of this Mac
    /// beside the host file. With no allow list the device tool stays off.
    /// `start` calls it; a test with hosts in memory calls it itself.
    func startDeviceRequests() {
        guard devices == nil else { return }
        let file = config.hostsFile.deletingLastPathComponent().appendingPathComponent("device-allow.json")
        do {
            let requests = DeviceRequests(wait: Limits.deviceApprovalWait, allowList: try DeviceAllowList(file: file), clock: { Date() })
            requests.onTimeout = { [weak self] actions in self?.performTimeout(actions) }
            devices = requests
        } catch {
            notice("The allow list of the device tool was not read (\(file.path)): \(error). The device tool is off.")
        }
    }

    /// The switches that a connection uses: off while there is no allow list.
    func deviceSwitches(of record: HostRecord) -> DeviceToolSwitches {
        devices == nil ? DeviceToolSwitches() : record.deviceTool ?? DeviceToolSwitches()
    }

    /// The first `welcome` of a record gives its first host ID, which the
    /// records file keeps; every next connection is checked against it (14.2 rule 6).
    func firstWelcome(_ welcome: BNWelcome, of host: Host) -> HostRecord {
        var record = host.record
        guard !record.isLocal, record.firstHostID == nil, !welcome.hostID.isEmpty else { return record }
        record.firstHostID = welcome.hostID
        saveRecord(record)
        let connection = host.connection
        let switches = deviceSwitches(of: record)
        Task { await connection.setDeviceTool(switches, name: Self.deviceName, expectedHostID: welcome.hostID) }
        return record
    }

    /// Writes the part 4 fields of a record into the host file. The other
    /// records and fields stay as the file has them. Card A952b: the reason
    /// when it was not written, else nil.
    @discardableResult
    private func saveRecord(_ record: HostRecord) -> String? {
        let file = HostRecordFile(url: config.hostsFile)
        do {
            var records = try file.load()
            guard let index = records.firstIndex(where: { $0.id == record.id }) else {
                let text = "\(record.name) is not in the host file: its device tool settings were not saved."
                notice(text)
                return text
            }
            records[index].firstHostID = record.firstHostID
            records[index].deviceTool = record.deviceTool
            try file.save(records)
            return nil
        } catch {
            let text = "The host file was not saved: \(error)"
            notice(text)
            return text
        }
    }

    /// A switch of the device tool in the menu of a host. Card A952b: the
    /// reason when the host file was not written (the switch holds in this
    /// run of the app), else nil.
    @discardableResult
    func setDeviceSwitches(_ switches: DeviceToolSwitches, ofHost hostID: String) -> String? {
        guard var host = hosts[hostID] else { return nil }
        host.record.deviceTool = switches
        hosts[hostID] = host
        let saved = saveRecord(host.record)
        guard let devices else {
            notice("The device tool is off: its allow list was not read.")
            return saved ?? "The device tool is off: its allow list was not read."
        }
        let connection = host.connection
        let expected = host.record.firstHostID ?? ""
        Task { await connection.setDeviceTool(switches, name: Self.deviceName, expectedHostID: expected) }
        perform(devices.setSwitches(switches, hostRecord: hostID), host: hostID)
        // Card A952: the Approvals page shows the switches.
        render()
        return saved
    }

    /// What the `device` stream of a host told.
    func handle(_ event: DeviceStreamEvent, from hostID: String) {
        guard let devices, let record = hosts[hostID]?.record else { return }
        switch event {
        case .reset(let pending, let hostOffset):
            perform(devices.reset(hostRecord: record, pending: pending, hostOffset: hostOffset), host: hostID)
        case .event(let event):
            perform(devices.receive(hostRecord: record, event: event), host: hostID)
        case .disconnected:
            devices.disconnected(hostRecord: hostID)
        case .otherHost(let other):
            notice("\(record.name): This host says it is another host. The device tool is off for it. (It says \(other).)")
            chat.showNotice("This host says it is another host. The device tool is off for it.")
        case .ended(let code, let message):
            notice("\(record.name): the device tool stopped (\(code)): \(message)")
        }
    }

    /// The actions of a wait that passed: they are of the host of the card.
    private func performTimeout(_ actions: [DeviceAction]) {
        for action in actions {
            guard case .remove(let requestID) = action else { continue }
            guard let hostID = devicePanels[requestID]?.card.hostRecord else {
                log("A device card that timed out has no panel: request \(requestID)")
                return
            }
            perform(actions, host: hostID)
            return
        }
    }

    /// Does the actions of one host: every action of one call of
    /// `DeviceRequests` is of the host that the call was about, and the
    /// answers go to that host only (14.4 rule 11, section 15).
    func perform(_ actions: [DeviceAction], host hostID: String) {
        for action in actions {
            switch action {
            case .show(let card):
                showCard(card)
            case .remove(let requestID):
                devicePanels.removeValue(forKey: requestID)?.close()
            case .run(let request, let decision):
                runOnThisMac(request, decision, host: hostID)
            case .answer(let requestID, let decision, let result):
                answerDevice(requestID, decision, result, host: hostID)
            case .notify(let text):
                postDeviceNotice(text)
            }
        }
    }

    /// The card: a panel above the other windows, also when the app is not
    /// in front, and a notification (14.4 rule 7). A card that shows again
    /// (its "Always" changed) is made again.
    func showCard(_ card: DeviceCard) {
        let requestID = card.request.requestID
        let isNew = devicePanels[requestID] == nil
        devicePanels.removeValue(forKey: requestID)?.close()
        let panel = DeviceCardPanel(card: card)
        let hostID = card.hostRecord
        panel.onDecision = { [weak self] decision in
            guard let self, let devices = self.devices else { return }
            self.perform(devices.answer(requestID: requestID, decision: decision), host: hostID)
            // Card A952: "Always" adds to the list that the Approvals page shows.
            if decision == .always { self.render() }
        }
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let frame = screen.visibleFrame
            // Each card a little lower than the one before, so all show.
            let step = CGFloat(devicePanels.count) * Theme.Sheet.padding
            panel.setFrameTopLeftPoint(NSPoint(x: frame.maxX - panel.frame.width - Theme.Sheet.padding - step, y: frame.maxY - Theme.Sheet.padding - step))
        }
        presentDeviceCard(panel)
        devicePanels[requestID] = panel
        if isNew { postDeviceNotice("\(card.hostShortName) asks to run a command on this Mac.") }
    }

    /// `run_device_command` on the Local engine of this Mac (14.4 rule 11).
    private func runOnThisMac(_ request: BNDeviceRunRequest, _ decision: BNDeviceDecision, host hostID: String) {
        let local = hosts.values.first { $0.record.isLocal }?.connection
        Task { [weak self] in
            var result: BNDeviceRunResult?
            if let local {
                do {
                    result = try await local.runDeviceCommand(request.command, cwd: request.cwd, timeoutS: request.timeoutS)
                } catch {
                    // The log never holds the command (14.4, 15).
                    NSLog("Bastion: the Local engine did not run a device command: %@", AppModel.text(of: error))
                }
            } else {
                NSLog("Bastion: no Local engine to run a device command")
            }
            guard let self, let devices = self.devices else { return }
            self.perform(devices.ran(requestID: request.requestID, decision: decision, result: result), host: hostID)
        }
    }

    /// `answer_device_run` to the host that sent the request.
    private func answerDevice(_ requestID: String, _ decision: BNDeviceDecision, _ result: BNDeviceRunResult?, host hostID: String) {
        guard let host = hosts[hostID] else {
            log("An answer of the device tool has no host: request \(requestID)")
            return
        }
        let connection = host.connection
        let name = host.record.name
        Task { [weak self] in
            do {
                try await connection.answerDeviceRun(requestID: requestID, decision: decision, result: result)
            } catch {
                self?.notice("The answer of the device tool was not sent to \(name): \(AppModel.text(of: error))")
            }
        }
    }

    /// A notification of macOS. A program with no bundle identifier
    /// (`swift run`) only logs it: the notification center stops such a
    /// program. The delegate of the center stays the one of `Notifier`.
    static func postSystemNotice(_ text: String) {
        NSLog("Bastion: %@", text)
        guard let bundle = Bundle.main.bundleIdentifier, !bundle.isEmpty else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error {
                NSLog("Bastion notifications: permission error %@", "\(error)")
                return
            }
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = text
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) { error in
                if let error { NSLog("Bastion notifications: post error %@", "\(error)") }
            }
        }
    }
}

/// The rows that the owner changed in the Tools drawer since it opened, for
/// one chat: "Counts from the next prompt." (11.1) shows only in the chat
/// where the change was made, and only for a change that the host took.
struct ChangedToolKeys: Equatable {
    var chatID = ""
    var keys: Set<String> = []

    /// A change of `key` was sent in `chatID`. A change in another chat
    /// starts the set again.
    mutating func changed(_ key: String, in chatID: String) {
        if self.chatID != chatID { self = ChangedToolKeys(chatID: chatID, keys: []) }
        keys.insert(key)
    }

    /// The change of `key` in `chatID` failed.
    mutating func failed(_ key: String, in chatID: String) {
        guard self.chatID == chatID else { return }
        keys.remove(key)
    }

    /// The changed keys to show in the drawer of `chatID`.
    func keys(of chatID: String) -> Set<String> {
        self.chatID == chatID ? keys : []
    }
}
