import BastionKit
import SwiftUI

@MainActor
enum PhoneIdeaDelete {
    static func machine(_ model: PhoneModel) -> PhoneMachineLink? {
        guard let host = model.hosts.first, host.state == .ready, host.row == nil, !host.catchingUp,
              host.work.supportsIdeaDeletion, let paired = host.record.firstHostID, BastionID.isValid(paired),
              let connection = model.connection(ofRecord: host.id),
              let link = PhoneMachineLink(host.id, hosts: model.hosts, connection: connection,
                                          generation: model.modelListsConnection[host.id, default: 0]),
              link.id.epoch != nil else { return nil }
        return link
    }
}

extension PhoneIdeaDelete {
    struct Owner: Equatable, Sendable {
        let machine: PhoneMachineLink.ID
        let hostVersion: Int
        let name: String
        let path: [IdeasRoute]
    }

    struct Target: Equatable, Sendable {
        let owner: Owner
        let visit: UUID
        let saved: PhoneIdea
        let request: BNDeleteIdea
    }

    struct Prompt: Identifiable {
        let id = UUID()
        let target: Target
    }

    @MainActor struct Source {
        let owner: Owner
        let model: PhoneModel
        let flow: IdeaFlow

        init?(_ model: PhoneModel, flow: IdeaFlow, path: [IdeasRoute]) {
            guard let machine = PhoneIdeaDelete.machine(model), flow.ideas.listMachine == machine.id,
                  flow.ideas.notices.active, flow.sheet == nil, flow.viewing == nil else { return nil }
            if let route = path.last {
                guard case .idea = route else { return nil }
            }
            let name = machine.host.record.name
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control || $0.properties.isBidiControl })
            else { return nil }
            self.owner = Owner(machine: machine.id, hostVersion: flow.ideas.x.hostVersion, name: name, path: path)
            self.model = model
            self.flow = flow
        }

        func target(_ idea: PhoneIdea, visit: UUID) -> Target? {
            guard owner.path.isEmpty || owner.path.last == .idea(idea.id),
                  !idea.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !idea.title.unicodeScalars.contains(where: { $0.properties.generalCategory == .control || $0.properties.isBidiControl }),
                  let request = BNDeleteIdea(savedID: idea.id, createdMs: idea.createdMs, editedMs: idea.editedMs),
                  flow.ideas.deletable(idea, on: owner.machine) else { return nil }
            return Target(owner: owner, visit: visit, saved: idea, request: request)
        }

        func current(_ target: Target) -> Connection? {
            guard target.owner == owner, Source(model, flow: flow, path: owner.path)?.owner == owner,
                  self.target(target.saved, visit: target.visit) == target,
                  let connection = model.connection(ofRecord: owner.machine.source.recordID),
                  ObjectIdentifier(connection) == owner.machine.source.connection else { return nil }
            return connection
        }
    }

    @MainActor @Observable final class Session {
        private(set) var visit = UUID()
        private(set) var pending: Prompt?
        private(set) var sending = false
        private(set) var failure: String?
        @ObservationIgnored private var command: Task<Void, Never>?

        func invalidate() {
            visit = UUID()
            pending = nil
            command?.cancel()
            command = nil
            sending = false
            failure = nil
        }

        func ask(_ target: Target, source: Source) {
            guard pending == nil, visit == target.visit, source.current(target) != nil else { return }
            pending = Prompt(target: target)
        }

        func confirm(_ prompt: Prompt, source: Source, close: @escaping @MainActor () -> Void) {
            let target = prompt.target
            guard visit == target.visit, pending?.id == prompt.id, !sending, failure == nil else { return }
            sending = true
            command = Task { [weak self] in
                guard let self, self.pending?.id == prompt.id, !Task.isCancelled else { return }
                defer {
                    if self.pending?.id == prompt.id { self.command = nil; self.sending = false }
                }
                let machine = target.owner.machine
                let ideas = source.flow.ideas
                guard let connection = source.current(target) else {
                    self.failure = "The idea or Mac changed. Review the saved idea again."
                    return
                }
                do {
                    try await connection.deleteIdea(target.request, generation: machine.commandGeneration,
                                                    expectedHostID: machine.source.hostID)
                } catch {
                    guard !Task.isCancelled, self.pending?.id == prompt.id else { return }
                    ideasLog.error("Delete idea failed: \(String(describing: error), privacy: .private)")
                    switch (error as? CommandError)?.code {
                    case .notFound: self.failure = "This idea is no longer on the Mac. Refresh Ideas."
                    case .failedPrecondition: self.failure = "The idea changed or a build is starting. Refresh Ideas."
                    default: self.failure = "The Mac did not confirm deletion. Refresh Ideas to check."
                    }
                    return
                }
                guard !Task.isCancelled, self.pending?.id == prompt.id else { return }
                guard source.current(target) != nil, ideas.forgetDeleted(target.saved, on: machine) else {
                    self.failure = "The Mac answered for an earlier version. Refresh Ideas to check."
                    return
                }
                self.pending = nil
                self.command = nil
                self.sending = false
                self.visit = UUID()
                if !target.owner.path.isEmpty { close() }
                ideas.notices.deleted(target.saved.id, owner: target.owner.hostVersion)
                await ideas.refresh()
            }
        }
    }

    @MainActor struct Access {
        let source: Source
        let session: Session
        let visit: UUID

        func action(_ idea: PhoneIdea) -> Action? {
            guard session.pending == nil, visit == session.visit, let target = source.target(idea, visit: visit) else { return nil }
            return Action(target: target) { session.ask(target, source: source) }
        }
    }

    struct Action: Sendable {
        let target: Target
        let ask: @MainActor @Sendable () -> Void
    }
}

extension EnvironmentValues {
    @Entry var phoneDeleteIdea: PhoneIdeaDelete.Access?
}

struct PhoneIdeaDeleteHost: ViewModifier {
    let source: PhoneIdeaDelete.Source?
    @Binding var path: [IdeasRoute]
    @State private var session = PhoneIdeaDelete.Session()

    func body(content: Content) -> some View {
        let access = source.map { PhoneIdeaDelete.Access(source: $0, session: session, visit: session.visit) }
        content
            .environment(\.phoneDeleteIdea, access)
            .onChange(of: source?.owner) { session.invalidate() }
            .onDisappear { session.invalidate() }
            .sheet(item: Binding(get: { session.pending }, set: { if $0 == nil { session.invalidate() } })) { prompt in
                if let source {
                    PhoneDeleteConfirmation(prompt: prompt, session: session) {
                        session.confirm(prompt, source: source) {
                            if path == prompt.target.owner.path, path.last == .idea(prompt.target.saved.id) { path.removeLast() }
                        }
                    }
                }
            }
    }
}

private struct PhoneDeleteConfirmation: View {
    let prompt: PhoneIdeaDelete.Prompt
    let session: PhoneIdeaDelete.Session
    let confirm: () -> Void

    var body: some View {
        let idea = prompt.target.saved
        ScrollView {
            VStack(alignment: .leading, spacing: PhoneTheme.Metric.side) {
                Text(verbatim: "Delete “" + idea.title + "” from " + prompt.target.owner.name + "?")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("idea.delete.title")
                Text("This permanently removes the saved idea and its photos. The original talk, existing builds and pending edits on other devices stay unchanged.")
                    .foregroundStyle(PhoneTheme.Color.soft)
                if let failure = session.failure {
                    Text(verbatim: failure).foregroundStyle(PhoneTheme.Color.del)
                        .accessibilityIdentifier("idea.delete.failure")
                }
                Button(session.failure == nil ? "Cancel" : "Close", role: .cancel) { session.invalidate() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("idea.delete.cancel")
                    .disabled(session.sending)
                if session.failure == nil {
                    Button(session.sending ? "Deleting…" : "Delete idea", role: .destructive, action: confirm)
                        .disabled(session.sending)
                        .accessibilityIdentifier("idea.delete.confirm")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(PhoneTheme.Metric.side)
        }
        .background(PhoneTheme.Color.bg.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(session.sending)
    }
}
