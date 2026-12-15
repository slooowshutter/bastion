import BastionKit
import SwiftUI
import os

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

/// A separate snapshot of the tool profile, read only on the owner's tap.
struct PhoneToolAccess: View {
    struct Source {
        enum ID: Hashable {
            case watched(PhoneAgentCalls.ID)
            case agent(PhoneAgentFamily.ID)

            var chatID: String {
                switch self {
                case .watched(let watch): watch.ref.chatID
                case .agent(let agent): agent.target.id.chatID
                }
            }

            var connection: ObjectIdentifier {
                switch self {
                case .watched(let watch): watch.connection
                case .agent(let agent): agent.target.connection
                }
            }
        }

        let id: ID
        let connection: Connection
        let history: @MainActor () -> PhoneAgentCalls?
        let current: @MainActor () -> Bool

        init(id: PhoneAgentCalls.ID, connection: Connection, history: @escaping @MainActor () -> PhoneAgentCalls? = { nil },
             current: @escaping @MainActor () -> Bool) {
            self.id = .watched(id)
            self.connection = connection
            self.history = history
            self.current = current
        }

        init(agent: PhoneAgentFamily.ID, connection: Connection, history: @escaping @MainActor () -> PhoneAgentCalls? = { nil },
             current: @escaping @MainActor () -> Bool) {
            id = .agent(agent)
            self.connection = connection
            self.history = history
            self.current = current
        }

        /// A checked profile can be viewed without a watch. Only an exact current one supplies activity.
        @MainActor func loaded() -> PhoneAgentCalls? {
            guard current(), let watch = history(), connection === watch.connection else { return nil }
            switch id {
            case .watched(let owner): return owner == watch.id ? watch : nil
            case .agent(let family): return watch.matches(family) ? watch : nil
            }
        }

        @MainActor func read() async -> Result<ChatToolAccess, PhoneCreateError>? {
            let result = await checked()
            return result?.map(\.report)
        }

        @MainActor func checked() async -> Result<Profile, PhoneCreateError>? {
            guard !Task.isCancelled, ObjectIdentifier(connection) == id.connection, current() else { return nil }
            do {
                guard let generation = await connection.chatActionGeneration else { throw ConnectionError.stopped }
                guard !Task.isCancelled, current() else { return nil }
                let result = try await connection.checkToolAccess(chatID: id.chatID, generation: generation)
                guard !Task.isCancelled, current() else { return nil }
                return .success(Profile(report: result, generation: generation))
            } catch {
                guard !Task.isCancelled, current() else { return nil }
                Logger(subsystem: "com.marclamy.bastion", category: "phone-tool-access")
                    .error("Tool access failed: \(String(describing: error), privacy: .private)")
                return .failure(PhoneCreateError(message: "Couldn’t check tool access. Check the Mac’s connection and try again."))
            }
        }
    }

    let source: Source
    @Binding var showing: Bool
    var agentName = "Agent"
    var detail = "Selected chat"
    struct Profile: Sendable {
        let id = UUID()
        let report: ChatToolAccess
        let generation: Int
    }

    struct Selection: Equatable {
        // A second visit to the same tool must not consume the first visit's return.
        let visit = UUID()
        let owner: Source.ID
        let profile: UUID
        let watch: PhoneAgentCalls.ID
        let tool: Int

        func row(in map: AgentToolMap, source: Source, check: Profile, watched: PhoneAgentCalls.ID?) -> AgentToolMap.Tool? {
            guard owner == source.id, profile == check.id, watch == watched else { return nil }
            return map.rows.first { $0.id == tool && $0.access.available && $0.calls != nil }
        }

        @MainActor func canReturn(to id: Int, on source: Source, check: Profile) async -> Bool {
            guard tool == id, owner == source.id, profile == check.id, !Task.isCancelled,
                  await source.connection.chatActionGeneration == check.generation,
                  !Task.isCancelled, let current = source.loaded(), watch == current.id else { return false }
            return row(in: current.map(check.report), source: source, check: check, watched: current.id) != nil
        }
    }
    @State private var selection: Selection?
    @State private var pending: Selection?
    @State private var response: Result<Profile, PhoneCreateError>?
    @State private var task: Task<Void, Never>?
    @Environment(\.scenePhase) private var phase
    @State private var visible = false

    private var agent: Bool {
        if case .agent = source.id { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: H.gap) {
            if showing {
                HStack {
                    if let selection {
                        Button("Back to access") {
                            guard self.selection == selection else { return }
                            self.selection = nil
                            pending = selection
                        }
                            .frame(minHeight: M.tap)
                            .accessibilityIdentifier("access.calls.back")
                    } else {
                        Button(agent ? "Back to agent" : "Back to calls") { close() }
                            .frame(minHeight: M.tap)
                            .accessibilityIdentifier("access.back")
                        Spacer(minLength: 0)
                        Button("Refresh") { request() }
                            .frame(minHeight: M.tap)
                            .disabled(task != nil)
                            .accessibilityIdentifier("access.refresh")
                    }
                }
                .phoneFont(H.rowSize, .medium).foregroundStyle(C.accent)
                switch response {
                case .success(let report):
                    if visible, phase == .active, source.current() {
                        listing(report)
                    } else {
                        Text("This tool check is no longer available.")
                    }
                case .failure(let issue):
                    Text(verbatim: issue.message)
                        .phoneFont(H.rowSize).foregroundStyle(C.del)
                        .accessibilityIdentifier("access.failure")
                    Spacer(minLength: 0)
                case nil:
                    ProgressView("Checking tool access…")
                    Spacer(minLength: 0)
                }
            } else {
                Button {
                    request()
                } label: {
                    Label("Check tool access", systemImage: "list.bullet.clipboard")
                        .phoneFont(H.rowSize, .medium).foregroundStyle(C.accent)
                        .frame(minHeight: M.tap)
                }
                .accessibilityIdentifier(agent ? "inspect.access" : "calls.access")
            }
        }
        .onChange(of: source.id) { close() }
        .onChange(of: showing && source.current()) { _, available in
            if !available {
                pending = nil
                selection = nil
            }
        }
        .onChange(of: phase) { if phase != .active { close() } }
        .onAppear { visible = true }
        .onDisappear { visible = false; close() }
    }

    private func request() {
        guard task == nil, visible, phase == .active, source.current() else { return }
        showing = true
        selection = nil
        pending = nil
        response = nil
        task = Task {
            let result = await source.checked()
            guard !Task.isCancelled else { return }
            task = nil
            response = result
            if result == nil { showing = false }
        }
    }

    private func close() {
        task?.cancel()
        task = nil
        response = nil
        selection = nil
        pending = nil
        showing = false
    }

    private func listing(_ check: Profile) -> some View {
        let report = check.report
        let watch = source.loaded()
        let map = watch?.map(report) ?? AgentToolMap(access: report, state: nil)
        let selected = selection?.row(in: map, source: source, check: check, watched: watch?.id)
        let restore = pending?.row(in: map, source: source, check: check, watched: watch?.id) == nil ? nil : pending
        return Group {
            if let selected, let calls = selected.calls {
                PhoneAgentCallsSheet(calls: calls, tool: selected.access.name, clock: watch?.clock,
                                     activityDescription: selected.activityDescription)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: H.gap) {
                            Text("Snapshot reported by this Mac")
                                .phoneFont(H.detailSize).foregroundStyle(C.soft)
                            Text(verbatim: report.summary)
                                .phoneFont(H.rowSize, .medium)
                                .foregroundStyle(report.incomplete ? C.amber : C.text)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("access.summary")
                            AgentToolDiagram(
                                map: map, agentName: safe(watch?.agentName ?? agentName, fallback: "Agent"),
                                detail: safe(watch?.modelName ?? detail, fallback: "Selected chat"),
                                accent: C.accent, rowPrefix: "access.row", restore: restore?.tool,
                                acceptRestore: { id in
                                    guard let restore, pending == restore else { return false }
                                    let valid = await restore.canReturn(to: id, on: source, check: check)
                                    guard !Task.isCancelled, pending == restore else { return false }
                                    pending = nil
                                    guard valid, visible, showing, phase == .active, selection == nil, task == nil,
                                          case .success(let current) = response else { return false }
                                    return current.id == check.id
                                }
                            ) { [id = watch?.id] tool in
                                guard visible, showing, phase == .active, task == nil, case .success(let current) = response,
                                      current.id == check.id, tool.access.available, tool.calls != nil,
                                      let id, source.loaded()?.id == id else { return }
                                pending = nil
                                selection = Selection(owner: source.id, profile: check.id, watch: id, tool: tool.id)
                            }
                        }
                    }
                    .onAppear {
                        if let restore {
                            reader.scrollTo("access.row.\(restore.tool)", anchor: .center)
                        }
                    }
                }
            }
        }
        .onChange(of: selected?.id) { if selected == nil { selection = nil } }
        .onChange(of: pending != nil && restore == nil, initial: true) { _, expired in
            if expired { pending = nil }
        }
    }

    private func safe(_ value: String, fallback: String) -> String {
        guard !value.isEmpty, !ToolCallText.sensitive(value), DeviceRequests.escaped(value) == value else { return fallback }
        return value
    }
}
