import BastionKit
import SwiftUI

/// Keep the full record for equality only. Never display a repository URL or setup command here.
struct HomeProjectChoice: Equatable {
    let project: AgentsProject
    let repository: BNProject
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

struct HomeProjectActions: View {
    @ObservedObject var controller: WorkController
    @ObservedObject var model: DashboardModel
    let item: HomeProjectSummary
    let selected: @MainActor () -> Bool
    @Environment(\.notionTokens) private var tokens

    @State private var asking: HomeProjectChoice?
    @State private var generation: Int?
    @State private var visible = false

    var body: some View {
        let current = item.unavailable ? nil : controller.homeProject(item.project, in: model)
        let ready = controller.creatingFromHome == nil && current != nil
        let gap = HomeOverviewMetrics.lineGap
        VStack(alignment: .leading, spacing: gap) {
            if let asking {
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
                DashboardFlow(spacing: gap, lineSpacing: gap) {
                    if item.projectKind == .git {
                        Button(controller.creatingFromHome == item.id ? "Creating…" : "New workspace…") {
                            guard visible, selected(), let current, current.canCreate else { return }
                            generation = nil
                            asking = current
                        }
                        .disabled(!ready || current?.canCreate != true)
                        .accessibilityIdentifier("home.projects.create")
                    }
                    Button("Add repository…") {
                        guard visible, selected(), let current, ready else { return }
                        controller.addHomeRepository(current, in: model)
                    }
                    .disabled(!ready)
                    .help("Add a new project on \(item.project.machine)")
                    .accessibilityIdentifier("home.projects.add")
                }
                if item.projectKind == .folder {
                    Text("A folder has one workspace. Add a Git repository to create more.").foregroundStyle(Color(tokens.soft))
                } else if let current, current.repository.kind == .git, !current.canCreate {
                    Text("Choose this project or All projects in the Sidebar first.").foregroundStyle(Color(tokens.soft))
                }
            }
        }
        .buttonStyle(.bordered)
        .onAppear { visible = true }
        .onDisappear { visible = false; asking = nil }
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
