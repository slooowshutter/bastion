import BastionKit
import SwiftUI

/// Keep the full record for equality only. Never display a repository URL or setup command here.
struct HomeProjectChoice: Equatable {
    let project: AgentsProject
    let repository: BNProject
    let addition: HomeRepositoryTarget?
    let connection: ObjectIdentifier
    let host: String?
    let filter: String?
    let selectedHost: String?
    let selectedWorkspace: String?
    let inHome: Bool
    let visit: Int

    var canCreate: Bool {
        repository.kind == .git && (filter == nil || (host == project.id.hostID && filter == project.id.projectID))
    }
}

/// Keep the same organization and GitHub account from the displayed choice through the first listing.
struct HomeRepositoryTarget: Equatable {
    let machine: LiveMachineTarget
    let generation: Int
    let epoch: UInt32
    let organization: BNOrganization?
    let login: BNGitLogin?

    @MainActor init?(_ project: BNProject, on host: WorkHost, in app: AppModel?) {
        self.init(organizationID: project.organizationID, on: host, in: app)
    }

    @MainActor init?(organizationID owner: String, on host: WorkHost, in app: AppModel?) {
        let id = host.chip.id
        let state = host.work
        guard let app, let machine = LiveMachineTarget.resolve(id, in: app),
              let generation = app.dashboardGeneration(id), let live = app.hosts[id],
              let epoch = live.state.epoch, live.work == state else { return nil }
        let owners = state.organizations.filter { $0.organizationID == owner }
        // An empty organization in a populated store would silently select its first record.
        if owner.isEmpty {
            guard state.organizations.isEmpty else { return nil }
        } else {
            guard !owner.contains(where: \.isWhitespace), owners.count == 1, let match = owners.first,
                  owner.utf8.elementsEqual(match.organizationID.utf8) else { return nil }
        }
        let chosen = AddProjectModel.chosenLogin(organizationID: owner, organizations: state.organizations, logins: state.gitLogins)
        let matches = state.gitLogins.filter { $0.gitLoginID == chosen }
        if chosen.isEmpty {
            guard !state.gitLogins.contains(where: { $0.state == .loggedIn }) else { return nil }
        } else {
            guard !chosen.contains(where: \.isWhitespace), matches.count == 1, let match = matches.first,
                  match.gitLoginID.utf8.elementsEqual(chosen.utf8) else { return nil }
        }
        self.machine = machine
        self.generation = generation
        self.epoch = epoch
        organization = owners.first
        login = matches.first
    }
}

struct HomeFirstRepositoryChoice: Equatable {
    let place: HomeOrganizationTarget
    let addition: HomeRepositoryTarget
    let appGeneration: Int
    let classicVisit: UUID?
    let classicPlacement: UUID?
}

struct HomeFirstRepository: View {
    @ObservedObject var controller: WorkController
    @ObservedObject var model: DashboardModel
    let owner: HomeOrganization
    let selected: @MainActor () -> Bool
    @State private var visible = false

    var body: some View {
        let choice = controller.firstRepository(owner, in: model)
        Button("Add repository…") {
            guard visible, selected(), let choice else { return }
            let showing = $visible
            controller.addFirstRepository(choice, for: owner, in: model) { showing.wrappedValue }
        }
        .buttonStyle(.bordered)
        .disabled(choice == nil)
        .accessibilityLabel(Text(verbatim: "Add repository. Clone from GitHub for \(owner.name) on \(owner.machine)"))
        .accessibilityIdentifier("home.organization.addRepository")
        .onAppear { visible = true }
        .onDisappear { visible = false }
        if choice == nil, !owner.unavailable, controller.sheet == nil {
            Text("Check the Mac and organization before adding a repository.")
        }
    }
}

struct HomeProjectActions: View {
    @ObservedObject var controller: WorkController
    @ObservedObject var model: DashboardModel
    let item: HomeProjectSummary
    let showAdd: Bool
    let selected: @MainActor () -> Bool
    @Environment(\.notionTokens) private var tokens

    @State private var composing: HomeWorkspaceStart?
    @State private var asking: HomeProjectChoice?
    @State private var generation: Int?
    @State private var visible = false

    var body: some View {
        let current = item.unavailable ? nil : controller.homeProject(item.project, in: model)
        let ready = controller.creatingFromHome == nil && current != nil
        let gap = HomeOverviewMetrics.lineGap
        VStack(alignment: .leading, spacing: gap) {
            if let composing {
                HomeWorkspaceComposer(start: composing, model: model, controller: controller, settings: composing.settings) {
                    guard self.composing === composing else { return }
                    composing.dismiss()
                    self.composing = nil
                }
            } else if let asking {
                let unchanged = current == asking
                if unchanged {
                    Text(verbatim: "Create a workspace in \(item.project.name) on \(item.project.machine)? Approved setup commands will run automatically.")
                } else {
                    Text("The Mac or project changed. Cancel and review the selection.").foregroundStyle(Color(tokens.soft))
                }
                DashboardFlow(spacing: gap, lineSpacing: gap) {
                    Button("Create workspace") {
                        self.asking = nil
                        guard unchanged, ready, visible, selected(), let generation else { return }
                        if !controller.createHomeWorkspace(asking, generation: generation, in: model,
                                                           stillSelected: { visible && selected() }) {
                            controller.notice("The Mac or project changed. No workspace was requested.")
                        }
                    }
                    .disabled(!ready || !unchanged || generation == nil)
                    .accessibilityIdentifier("home.projects.confirm")
                    Button("Cancel") { self.asking = nil }
                }
            } else {
                let organization = current.flatMap { HomeProjectOrganization(item, choice: $0, in: model) }
                DashboardFlow(spacing: gap, lineSpacing: gap) {
                    if !Quiet.on, item.projectKind == .git {
                        Button(controller.creatingFromHome == item.id ? "Creating…" : "New workspace…") {
                            guard visible, selected(), let current, current.canCreate else { return }
                            generation = nil
                            asking = current
                        }
                        .disabled(!ready || current?.canCreate != true)
                        .accessibilityIdentifier("home.projects.create")
                        if let current, current.canCreate, current.addition != nil, !model.isFixture, !item.ambiguous {
                            Button("What should we build?") {
                                guard visible, selected(), asking == nil, composing == nil, controller.creatingFromHome == nil,
                                      controller.homeProject(item.project, in: model) == current else { return }
                                let mounted = $visible
                                let currentSelection = selected
                                composing = HomeWorkspaceStart(item, controller: controller, model: model) {
                                    mounted.wrappedValue && currentSelection()
                                }
                                if composing == nil { controller.notice("Check the selected Mac, project and organization first.") }
                            }
                            .disabled(!ready)
                            .accessibilityHint("Write and review a first message for a new workspace.")
                            .accessibilityIdentifier("home.projects.compose")
                        }
                    }
                    if showAdd {
                        Button("Add repository…") {
                            guard visible, selected(), let current, ready else { return }
                            controller.addHomeRepository(current, in: model)
                        }
                        .disabled(!ready || current?.addition == nil)
                        .help("Add a new project on \(item.project.machine)")
                        .accessibilityIdentifier("home.projects.add")
                    }
                    if let organization {
                        Button("Change organization…") {
                            organization.open(selected: { visible && selected() })
                        }
                        .accessibilityIdentifier("home.projects.organization")
                        .accessibilityHint("Opens the Organization setting for this project.")
                    }
                }
                if organization != nil {
                    Text("Workspaces stay with this project. Its organization determines the Git identity, GitHub login and account choices.")
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(Color(tokens.soft))
                }
                if item.projectKind == .folder {
                    Text("A folder has one workspace. Add a Git repository to create more.").foregroundStyle(Color(tokens.soft))
                } else if !Quiet.on, let current, current.repository.kind == .git, !current.canCreate {
                    Text("Choose this project or All projects in the Sidebar first.").foregroundStyle(Color(tokens.soft))
                }
            }
        }
        .buttonStyle(.bordered)
        .onAppear { visible = true }
        .onDisappear { visible = false; asking = nil; composing?.dismiss(); composing = nil }
        .task(id: asking) {
            guard let asking, let link = controller.connection(asking.project.id.hostID),
                  ObjectIdentifier(link) == asking.connection else { return }
            let currentGeneration = await link.chatActionGeneration
            guard !Task.isCancelled, self.asking == asking else { return }
            generation = currentGeneration
            if generation == nil {
                self.asking = nil
                controller.notice("The Mac disconnected. No workspace was requested.")
            }
        }
    }
}
