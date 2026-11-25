import AppKit
import PitwallKit

// Card A1603. "Add a project" on the fixture's dock window, for the pictures
// (`PitwallApp --fixture --add-project <state> --screenshot out.png`): the
// sheet as the app shows it, on Home Mac with the login "GitHub on this
// machine" (CONTRACTS-16.md 4.1) and the steps of a clone as the engine sends
// them (`PWCommandSteps`, 3.2). Sample texts only: no host, no tool, no token.

extension DockWindowController {
    /// `--add-project <state>` of the program's arguments: the sheet over the window in that state. Nothing without
    /// the flag.
    func showAddProjectSampleFromArguments(_ arguments: [String] = CommandLine.arguments) {
        guard let index = arguments.firstIndex(of: "--add-project") else { return }
        let next = index + 1 < arguments.count ? arguments[index + 1] : nil
        showAddProjectSample(next.flatMap { $0.hasPrefix("--") ? nil : $0 })
    }

    /// "Add a project" over the window. `state`: "clone" (the default: the login chosen by itself and the
    /// repositories listed), "cloning" (the steps of a clone that runs), "clone-failed" (a step that failed, its cause
    /// in red, "Try again"), "no-login" (no login works on Home Mac: "Log in to GitHub on Home Mac"), "added" (the
    /// clone worked: "Create first workspace" and "Done"), "open" (the folders of Home Mac), "create" (a new
    /// project) or "created" (the new project is there).
    public func showAddProjectSample(_ state: String?) {
        guard let work else { return }
        let hosts = work.hosts
        let noLogin = state == "no-login"
        work.hosts = {
            hosts().map { host in
                var work = host.work
                if host.chip.id == Fixture.workHostID {
                    work.organizations = A1603Sample.organizations(home: true)
                    work.gitLogins = noLogin ? [A1603Sample.machineLogin(loggedIn: false)] : [A1603Sample.machineLogin(loggedIn: true), A1603Sample.fitfightLogin]
                } else {
                    work.organizations = A1603Sample.organizations(home: false)
                    work.gitLogins = [A1603Sample.machineLogin(loggedIn: true)]
                }
                return WorkHost(chip: host.chip, work: work)
            }
        }
        let now = A1603Sample.now
        work.now = { now }
        let steps = A1603Sample.steps(state ?? "clone")
        work.commandSteps = { hostID in
            guard hostID == Fixture.workHostID, let steps else { return [:] }
            return [A1603Sample.commandID: steps]
        }
        work.open(.addProject(A1603Sample.model(state ?? "clone")), onHost: Fixture.workHostID)
    }
}

/// The sample data of the pictures of card A1603.
@MainActor
enum A1603Sample {
    /// The fixture's moment, as the chat's sample has it.
    static let now = Date(timeIntervalSince1970: 1_794_493_380)
    /// The `command_id` of the sample clone.
    static let commandID = "c0ffee00-0000-4000-8000-00000000a163"
    /// The login of the machine's own `gh` (CONTRACTS-16.md 4.1).
    static let machineLoginID = "00000000-0000-4000-8000-00000000c1a0"
    /// "Personal": the same ID on every machine (CONTRACTS-2.md 2).
    static let personalID = "00000000-0000-4000-8000-000000000001"
    static let repo = "fitfight/fitfight-site"

    static func machineLogin(loggedIn: Bool) -> PWGitLogin {
        var login = PWGitLogin()
        login.gitLoginID = machineLoginID
        login.name = "GitHub on this machine"
        login.account = loggedIn ? "marc-dev" : ""
        login.state = loggedIn ? .loggedIn : .loggedOut
        return login
    }

    static var fitfightLogin: PWGitLogin {
        var login = PWGitLogin()
        login.gitLoginID = "l2"
        login.name = "Fitfight"
        login.account = "fitfight-team"
        login.state = .loggedIn
        return login
    }

    static func organizations(home: Bool) -> [PWOrganization] {
        var personal = PWOrganization()
        personal.organizationID = personalID
        personal.name = "Personal"
        personal.gitLoginID = machineLoginID
        personal.createdMs = 1
        guard home else { return [personal] }
        var fitfight = PWOrganization()
        fitfight.organizationID = "o2"
        fitfight.name = "Fitfight"
        fitfight.gitLoginID = "l2"
        fitfight.createdMs = 2
        return [personal, fitfight]
    }

    static var repos: [PWRepo] {
        [
            ("fitfight/fitfight", "Fitfight: the app, its API and its jobs", true, true),
            ("fitfight/fitfight-site", "The marketing site of fitfight.app", true, false),
            ("fitfight/standings-api", "Standings and tie-break rules, as a service", true, false),
            ("marc-dev/pitlane", "F1 timing, live", false, true),
            ("marc-dev/dotfiles", "Shell, git and editor settings", false, false),
            ("marc-dev/voice-lab", "Experiments with voice agents", false, false),
            ("marc-dev/notes", "", true, false),
        ].map { name, description, isPrivate, isProject in
            var repo = PWRepo()
            repo.nameWithOwner = name
            repo.description_p = description
            repo.private = isPrivate
            repo.isProject = isProject
            return repo
        }
    }

    /// The sheet in `state` (`showAddProjectSample`).
    static func model(_ state: String) -> AddProjectModel {
        var model = AddProjectModel()
        model.mode = .clone
        model.organizationID = personalID
        model.loginID = state == "no-login" ? "" : machineLoginID
        model.repos = state == "no-login" ? [] : repos
        model.selectedRepo = state == "no-login" ? nil : repo
        let request = AddProjectRequest.clone(gitLoginID: machineLoginID, repo: repo, organizationID: personalID)
        var clone = AddProjectClone(request: request, repo: repo, startedAt: now.addingTimeInterval(-12.8), known: [])
        clone.commandID = commandID
        // The clone step began 0.4 s after the click: it runs for 12.4 s now.
        clone.began = ["check": clone.startedAt, "clone": now.addingTimeInterval(-12.4)]
        switch state {
        case "open", "create", "created":
            var folders = Fixture.addProjectModel(WorkState())
            folders.organizationID = personalID
            folders.loginID = machineLoginID
            folders.mode = state == "open" ? .open : .create
            folders.newName = state == "open" ? "" : "fitfight-admin"
            if state == "created" { folders.added = AddedProject(projectID: "p-fitfight-admin", name: "fitfight-admin") }
            return folders
        case "cloning":
            model.busy = true
            model.clone = clone
        case "clone-failed":
            clone.steps = steps(state)
            clone.failure = failure
            clone.ended = true
            model.clone = clone
        case "added":
            clone.steps = steps(state)
            clone.ended = true
            model.clone = clone
            model.added = AddedProject(projectID: "p-fitfight-site", name: "fitfight-site")
        default:
            break
        }
        return model
    }

    /// The cause of the failed clone: the engine's error of `gh repo clone` (CONTRACTS-16.md 3.2 rule 4).
    static let failure =
        "gh repo clone failed with status 128: fatal: unable to access 'https://github.com/fitfight/fitfight-site.git/': Could not resolve host: github.com"

    /// The steps of the clone in `state`, as E1603 sends them; `nil` with no clone.
    static func steps(_ state: String) -> PWCommandSteps? {
        func step(_ id: String, _ state: PWStartStepState, _ detail: String = "", ms: UInt64? = nil) -> PWCommandStep {
            var step = PWCommandStep()
            step.id = id
            step.state = state
            step.detail = detail
            if let ms { step.durationMs = ms }
            return step
        }
        var steps = PWCommandSteps()
        steps.commandID = commandID
        switch state {
        case "cloning":
            steps.steps = [
                step("check", .done, ms: 412), step("clone", .running, "Receiving objects:  42% (1204/2866), 18.40 MiB | 9.21 MiB/s"),
                step("open", .pending),
            ]
        case "clone-failed":
            steps.steps = [step("check", .done, ms: 412), step("clone", .failed, failure, ms: 3_120), step("open", .pending)]
            steps.done = true
        case "added":
            steps.steps = [step("check", .done, ms: 412), step("clone", .done, ms: 41_230), step("open", .done, ms: 188)]
            steps.done = true
        default:
            return nil
        }
        return steps
    }
}
