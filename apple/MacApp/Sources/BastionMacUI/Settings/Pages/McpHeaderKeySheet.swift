import BastionKit
import SwiftUI

@MainActor @Observable
final class McpHeaderSession: Identifiable {
    let id = UUID()
    let serverName: String
    let origin: String
    let machine: String
    private(set) var list: BNMcpHeaderList?
    private(set) var busy = false
    private(set) var problem: String?
    private weak var feed: AgentsFeed?
    private let source: LiveMachineTarget
    private let target: BNMcpHeaderTarget
    private let link: Int
    private var generation: Int?
    private var operation: Task<Void, Never>?

    init?(feed: AgentsFeed, hostID: String, server: BNMcpServer) {
        guard let source = LiveMachineTarget.resolve(hostID, in: feed.app),
              let link = feed.app?.dashboardGeneration(hostID),
              source.record.isLocal, !source.welcome.isEmpty,
              server.transport == .http, server.auth == .header, server.createdMs > 0,
              BastionID.isValid(server.serverID), McpServerForm.isServerName(server.name),
              McpServerForm(server: server).validate().isEmpty else { return nil }
        self.feed = feed
        self.source = source
        self.link = link
        machine = feed.facts.hostName
        serverName = server.name
        origin = McpServersModel.origin(of: server.url)
        target = .with {
            $0.serverID = server.serverID
            $0.createdMs = server.createdMs
            $0.url = server.url
            $0.headerName = server.headerName
        }
        guard current else { return nil }
    }

    var current: Bool {
        let id = source.record.id
        guard let feed, let app = feed.app, feed.facts.hostID == id, feed.servers.form == nil,
              app.dashboardGeneration(id) == link, LiveMachineTarget.resolve(id, in: app) == source,
              app.pairing.protocolVersion(ofHost: id) == Limits.protocolVersion else { return false }
        let visible = AgentsFeed.read(app)
        guard visible.hostID == id, visible.servers.form == nil else { return false }
        let matches = visible.servers.servers.filter { $0.serverID == target.serverID }
        guard matches.count == 1, let live = matches.first else { return false }
        return live.transport == .http && live.auth == .header && live.name == serverName
            && live.createdMs == target.createdMs && live.headerName == target.headerName
            && live.url.utf8.elementsEqual(target.url.utf8)
    }

    func close() {
        feed = nil
        operation?.cancel()
        operation = nil
        list = nil
        problem = nil
        busy = false
        generation = nil
    }

    func refresh() {
        guard !busy, current else { return }
        list = nil
        perform("", .read(.init()))
    }

    func submit(_ revision: String, _ action: BNMcpHeaderKeys.OneOf_Action) {
        guard current else { close(); return }
        guard !busy, generation != nil, let list, list.revision == revision else { return }
        switch action {
        case .read: return
        case .add: break
        case .replace(let value): guard list.keys.contains(where: { $0.keyID == value.keyID }) else { return }
        case .rename(let key): guard list.keys.contains(where: { $0.keyID == key.keyID }) else { return }
        case .removeID(let id): guard list.keys.contains(where: { $0.keyID == id }) else { return }
        case .order(let order):
            guard order.keyIds.count == list.keys.count, Set(order.keyIds) == Set(list.keys.map(\.keyID)) else { return }
        }
        perform(revision, action)
    }

    /// A valid revision alone doesn't tell us if a different entry disappeared.
    static func matches(_ action: BNMcpHeaderKeys.OneOf_Action, before: [BNMcpHeaderKey], after: [BNMcpHeaderKey]) -> Bool {
        var expected = before
        switch action {
        case .read: return false
        case .add(let add):
            guard let last = after.last, last.name.utf8.elementsEqual(add.name.utf8),
                  !before.contains(where: { $0.keyID == last.keyID }) else { return false }
            expected.append(last)
        case .rename(let key):
            guard let i = before.firstIndex(where: { $0.keyID == key.keyID }) else { return false }
            expected[i] = key
        case .replace(let value): guard before.contains(where: { $0.keyID == value.keyID }) else { return false }
        case .removeID(let id):
            guard let i = before.firstIndex(where: { $0.keyID == id }) else { return false }
            expected.remove(at: i)
        case .order(let order):
            guard Set(order.keyIds) == Set(before.map(\.keyID)), order.keyIds.count == before.count else { return false }
            expected = order.keyIds.compactMap { id in before.first { $0.keyID == id } }
        }
        return expected.elementsEqual(after) {
            $0.keyID == $1.keyID && $0.name.utf8.elementsEqual($1.name.utf8)
        }
    }

    private func perform(_ revision: String, _ action: BNMcpHeaderKeys.OneOf_Action) {
        let request = BNMcpHeaderKeys.with {
            $0.target = target
            $0.expectedRevision = revision
            $0.action = action
        }
        busy = true
        problem = nil
        operation = Task { [weak self, source] in
            guard let self else { return }
            defer {
                self.busy = false
                self.operation = nil
            }
            do {
                guard let ready = await source.connection.chatActionGeneration,
                      self.generation == nil || self.generation == ready,
                      !Task.isCancelled, self.current else { throw ConnectionError.stopped }
                self.generation = ready
                let result = try await source.connection.mcpHeaderKeys(
                    request, generation: ready, expectedHostID: source.welcome
                )
                guard await source.connection.chatActionGeneration == ready,
                      !Task.isCancelled, self.current else { throw ConnectionError.stopped }
                if let before = self.list, !Self.matches(action, before: before.keys, after: result.keys) {
                    throw CommandError(code: .failedPrecondition, message: "Header keys changed.")
                }
                self.list = result
            } catch {
                self.list = nil
                guard !Task.isCancelled, self.feed != nil else { return }
                self.problem = "Couldn’t confirm the header keys. Close and reopen the server before making another change."
            }
        }
    }
}

struct McpHeaderKeySheet: View {
    let session: McpHeaderSession
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Header keys").font(.title2.bold())
                Spacer()
                Button("Close", action: close)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("mcp.keys.close")
            }
            Text(verbatim: "\(session.machine) · \(session.serverName) · \(session.origin)")
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Divider()
            if let problem = session.problem {
                Text(verbatim: problem)
                Button("Refresh") { session.refresh() }
            } else if let list = session.list {
                ScrollView {
                    McpHeaderKeyEditor(list: list, busy: session.busy, submit: session.submit)
                        .padding(.trailing, 4)
                }
                .id(list.revision)
            } else {
                ProgressView("Reading keys…")
            }
            Spacer(minLength: 0)
        }
        .padding()
        .frame(width: 520, height: 440)
        .onAppear { if session.list == nil && session.problem == nil { session.refresh() } }
        .onDisappear { session.close() }
    }
}
