import AppKit
import PitwallKit

// Card A1704. The empty state of the list on the fixture's dock window, for
// the picture (`PitwallApp --fixture --empty-project`): a git project that
// was just added and has no workspace yet shows the row "New workspace"
// under its heading. Sample texts only: no host, no tool, no token.

extension DockWindowController {
    /// The fixture's states of card A1704 that `arguments` ask for:
    /// `--empty-project` adds the project "landing-page", with no workspace,
    /// to the organization "Personal" of Home Mac.
    func showA1704Samples(_ arguments: [String]) {
        if arguments.contains("--empty-project") { showEmptyProjectSample() }
    }

    /// The list with "landing-page" in "Personal", a git project with no workspace.
    public func showEmptyProjectSample() {
        guard let work else { return }
        let hosts = work.hosts
        work.hosts = {
            hosts().map { host in
                guard host.chip.id == Fixture.workHostID else { return host }
                var state = host.work
                state.projects.append(A1704Sample.emptyProject)
                state.projects.sort { ($0.name.lowercased(), $0.projectID) < ($1.name.lowercased(), $1.projectID) }
                return WorkHost(chip: host.chip, work: state)
            }
        }
        workShell?.render()
    }
}

/// The sample of card A1704.
enum A1704Sample {
    /// A git project of "Personal" that was just added: no workspace yet.
    static var emptyProject: PWProject {
        var project = PWProject()
        project.projectID = "p-landing"
        project.name = "landing-page"
        project.folderName = "landing-page"
        project.organizationID = "o1"
        project.kind = .git
        project.settings.baseBranch = "main"
        project.originURL = "https://github.com/fitfight/landing-page.git"
        return project
    }
}
