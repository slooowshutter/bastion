import AppKit
import BastionKit
import SwiftUI

struct HomeOrganizationTarget: Hashable, Identifiable {
    let id: String
    let machine: String
    let connection: ObjectIdentifier
    let host: String?
    let selectedHost: String?
    let workspace: String?
    let filter: String?
    let opened: AgentsProject.ID?
    let home: Bool
    let visit: Int

    func duplicate(_ name: String, hosts: [WorkHost]) -> CommandFailure? {
        let matches = hosts.filter { $0.chip.id == id }
        guard matches.count == 1, let host = matches.first else {
            return CommandFailure(message: "Choose an available Mac.")
        }
        guard host.work.organizations.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
        return CommandFailure(message: "\(machine) already has an organization named \(name). Choose another name.")
    }

    func request(_ name: String, hosts: [WorkHost]) -> Result<BNCreateOrganization, CommandFailure> {
        let form = OrganizationForm(organization: .with { $0.name = name })
        switch form.update() {
        case .failure(let problem):
            return .failure(CommandFailure(message: problem.message))
        case .success(let update):
            let clean = update.organization.name
            if let problem = duplicate(clean, hosts: hosts) { return .failure(problem) }
            return .success(.with { $0.organizationID = BastionID.make(); $0.name = clean })
        }
    }
}

/// Check inside the actor so a disconnect cannot queue the first send.
/// The connection still owns the stored command's ID across reconnects.
func submitHomeOrganization(_ command: BNCreateOrganization, on link: isolated Connection, generation: Int) async throws -> BNCommandResult {
    guard !Task.isCancelled, link.chatActionGeneration == generation else { throw ConnectionError.stopped }
    return try await link.run(.createOrganization(command))
}

struct HomeOrganizationReceipt: Equatable {
    let id: OrganizationRef
    let name: String
    let target: HomeOrganizationTarget
    let generation: Int

    func matches(_ owners: [HomeOrganization]) -> Bool {
        owners.contains { $0.id == id && !$0.unavailable && $0.name.utf8.elementsEqual(name.utf8) }
    }
}

struct HomeOrganizationCreate: View {
    @ObservedObject var controller: WorkController
    @ObservedObject var model: DashboardModel
    let organizations: [HomeOrganization]
    let select: @MainActor (OrganizationRef) -> Void
    @State private var draft: HomeOrganizationTarget?
    @State private var receipt: HomeOrganizationReceipt?
    @State private var name = ""
    @State private var problem = ""
    @State private var generation: Int?
    @State private var visit = UUID()
    @State private var visible = false
    @FocusState private var typing: Bool
    @Environment(\.notionTokens) private var tokens

    private var ready: HomeOrganizationReceipt? {
        guard let receipt, receipt.matches(organizations) else { return nil }
        return receipt
    }

    var body: some View {
        let targets = controller.homeOrganizationTargets(in: model)
        let gap = HomeOverviewMetrics.lineGap
        VStack(alignment: .leading, spacing: gap) {
            if let draft {
                let current = targets.contains(draft)
                Text(verbatim: "New organization on \(draft.machine)")
                    .foregroundStyle(Color(tokens.text)).fixedSize(horizontal: false, vertical: true)
                TextField("Organization name", text: $name)
                    .focused($typing)
                    .disabled(!current || generation == nil)
                    .onSubmit { submit() }
                    .onExitCommand { cancel() }
                    .onChange(of: name) { problem = "" }
                    .accessibilityIdentifier("home.organization.name")
                DashboardFlow(spacing: gap, lineSpacing: gap) {
                    Button("Create") { submit() }
                        .disabled(!current || generation == nil || controller.creatingHomeOrganization != nil)
                        .accessibilityIdentifier("home.organization.create")
                    Button("Cancel") { cancel() }
                }
                if !current || !problem.isEmpty {
                    Text(verbatim: current ? problem : "The Mac or selection changed. Cancel and choose a Mac again.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if let receipt {
                Text(verbatim: "\(receipt.name) was created on \(receipt.target.machine). Waiting for the updated list.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Close") { cancel() }
            } else if controller.creatingHomeOrganization != nil {
                Text("Creating organization…")
            } else if targets.count > 1 {
                Menu("New organization") {
                    ForEach(targets) { target in
                        Button(target.machine) { begin(target) }
                    }
                }
                .fixedSize()
            } else {
                Button("New organization") { if let target = targets.first { begin(target) } }
                    .disabled(targets.isEmpty)
                    .help(targets.first.map { "Create on \($0.machine)" } ?? "Choose a connected Mac.")
            }
        }
        .buttonStyle(.bordered)
        .font(tokens.ui(HomeOverviewMetrics.nameFont))
        .foregroundStyle(Color(tokens.soft))
        .onAppear { visible = true }
        .onDisappear { visible = false; cancel() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in cancel() }
        .task(id: draft) {
            guard let draft, let link = controller.connection(draft.id), ObjectIdentifier(link) == draft.connection else { return }
            let current = await link.chatActionGeneration
            guard !Task.isCancelled, draft == self.draft else { return }
            generation = current
            typing = current != nil
            if current == nil { problem = "The Mac disconnected. Cancel and choose a Mac again." }
        }
        .task(id: ready) {
            guard let ready, let link = controller.connection(ready.target.id),
                  ObjectIdentifier(link) == ready.target.connection,
                  await link.chatActionGeneration == ready.generation,
                  !Task.isCancelled, visible, self.receipt == ready,
                  controller.homeOrganizationTargets(in: model).contains(ready.target),
                  ready.matches(HomeOrganization.make(hosts: controller.hosts(), machines: [])) else { return }
            cancel()
            select(ready.id)
        }
    }

    private func begin(_ target: HomeOrganizationTarget) {
        guard visible, controller.creatingHomeOrganization == nil, controller.homeOrganizationTargets(in: model).contains(target) else { return }
        cancel()
        draft = target
    }

    private func submit() {
        guard let draft, visible, let generation else { return }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { cancel(); return }
        let pass = visit
        if let failure = controller.createHomeOrganization(name, on: draft, generation: generation, in: model,
            current: { visible && visit == pass }, confirmed: { receipt = $0 }) {
            problem = failure.message
            return
        }
        self.draft = nil
        self.generation = nil
        name = ""
    }

    private func cancel() {
        visit = UUID()
        draft = nil
        receipt = nil
        generation = nil
        name = ""
        problem = ""
        typing = false
    }
}
