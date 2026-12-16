import BastionKit
import Foundation

/// Home can show a project on another Mac. Select its exact Settings tab before revealing the row.
@MainActor
struct HomeProjectOrganization {
    private let model: DashboardModel
    private let keys: DashboardPageKeys
    private let choice: HomeProjectChoice
    private let scope: ProjectPreferenceScope
    private let organizations: [BNOrganization]

    init?(_ item: HomeProjectSummary, choice: HomeProjectChoice, in model: DashboardModel) {
        let project = choice.repository
        let ref = ProjectSettingsRef(hostID: item.id.hostID, projectID: item.id.projectID)
        guard !model.isFixture, !item.unavailable, !item.ambiguous, choice.project == item.project,
              item.projectKind == .git, project.kind == .git, !project.chief, project.createdMs == item.createdMs,
              project.projectID == item.id.projectID, project.organizationID == item.organizationID,
              project.originURL.utf8.elementsEqual(item.origin),
              let app = model.registeredApp(), app.work === model.owner?.work, app.work.creatingFromHome == nil,
              let scope = ProjectPreferenceScope(ref, app: app), ObjectIdentifier(scope.machine.connection) == choice.connection,
              let host = app.work.settingsHost(of: ref), host.project == project,
              host.organizations.count > 1, host.organizations.contains(scope.organization),
              host.organizations.allSatisfy({ BastionID.isValid($0.organizationID) && $0.createdMs > 0 &&
                  !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              Set(host.organizations.map(\.organizationID)).count == host.organizations.count,
              Set(host.organizations.map(\.name)).count == host.organizations.count else { return nil }
        self.model = model
        keys = DashboardPageKeys(model)
        self.choice = choice
        self.scope = scope
        organizations = host.organizations
    }

    func open(
        show: @MainActor (SettingsPageID, String) -> Void = { SettingsWindowController.open(page: $0, row: $1) },
        selected: @MainActor () -> Bool
    ) {
        guard let app = model.registeredApp() else { return }
        let work = app.work
        let source = ProjectsSource.of(app)
        @MainActor func current() -> Bool {
            keys.canPress && selected() && model.registeredApp() === app && work.creatingFromHome == nil &&
                work.homeProject(choice.project, in: model) == choice && ProjectPreferenceScope(scope.ref, app: app) == scope &&
                work.settingsHost(of: scope.ref)?.organizations == organizations && !work.isSaving(scope.ref)
        }
        guard current() else { return }
        guard !source.hasPendingEdits else {
            work.notice("Finish editing in Projects before opening this setting.")
            return
        }
        source.choose(scope.ref)
        guard work.settingsProject == scope.ref, current(), !source.hasPendingEdits else { return }
        show(.projects, ProjectSettingsID.organization)
    }
}
