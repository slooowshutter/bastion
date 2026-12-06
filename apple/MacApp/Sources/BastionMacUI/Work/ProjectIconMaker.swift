import AppKit
import BastionKit
import OSLog

// Card A3202 (CONTRACTS-32.md 5.1 and 8). The faces of the projects for the views that know only a project's ID,
// and the Mac's look by itself: for a project with no pick that no Mac looked at yet (or whose `bastion.json` names
// another file), the first found icon that draws becomes its image.

private let iconLogger = Logger(subsystem: "bastion", category: "work.project-icons")

/// The face of each project of every host, by project ID (a host makes each ID, a UUID, so two hosts never share
/// one). `WorkController.render` takes the hosts' projects before it draws, so the Sidebar's rows, Home and the
/// menus draw the face of now.
@MainActor
enum ProjectFaces {
    /// Signals SwiftUI views (Home's Overview) whenever a project's face changes.
    @MainActor
    final class Observed: ObservableObject {
        @Published fileprivate(set) var revision = 0
    }

    static let observed = Observed()
    private static var faces: [String: ProjectFace] = [:]

    /// The face of the project `projectID` (`ProjectFace.of`); nil for nil, or when no host has the project.
    static func face(of projectID: String?) -> ProjectFace? {
        projectID.flatMap { faces[$0] }
    }

    /// Takes the projects of `hosts`: the faces from now on. A project that no host has any more has none.
    static func update(_ hosts: [WorkHost]) {
        var next: [String: ProjectFace] = [:]
        for project in hosts.flatMap(\.work.projects) {
            next[project.projectID] = ProjectFace.of(project)
        }
        guard next != faces else { return }
        faces = next
        observed.revision &+= 1
    }
}

/// Section 5.1: looks by itself for each project of a connected host that needs it, once per project and connection
/// at a time. A look lists the found icons, reads the candidates in order (`file_pick` first, then each one with
/// `by_itself`), draws each with `ProjectIconRender.png(from:)`, and sends what drew first, or nothing found, with
/// `set_project_icon` (`looked` true). A failed command is tried again only after its host was seen not connected
/// and then connected again. A refusal because the owner picked meanwhile is not shown.
@MainActor
final class ProjectIconMaker {
    /// Sends a command to a host and waits for its result: `WorkController.runIcon`, or a test's.
    typealias Run = @MainActor (BNCommand.OneOf_Body, String) async -> Result<BNCommandResult.OneOf_Result, CommandFailure>

    private struct Key: Hashable {
        let hostID: String
        let projectID: String
    }

    private let run: Run
    /// The looks that run now.
    private var looks: [Key: Task<Void, Never>] = [:]
    /// The icon each project showed when its look started: it is not looked at again while its host still shows
    /// that one, as the host may not have published the result yet.
    private var started: [Key: BNProjectIcon] = [:]
    /// The looks that failed on this connection of their host.
    private var failed: Set<Key> = []

    init(run: @escaping Run) {
        self.run = run
    }

    /// Starts a look for each project of each connected host of `hosts` that needs one: its pick is empty and either
    /// `looked_ms` is 0, or `file_pick` is set and differs from `source`. A project whose look runs, or failed on
    /// this connection, is left alone.
    func check(_ hosts: [WorkHost], isConnected: (String) -> Bool) {
        for host in hosts {
            let hostID = host.chip.id
            guard isConnected(hostID) else {
                // Seen away: its next connection tries again what failed.
                failed = failed.filter { $0.hostID != hostID }
                continue
            }
            for project in host.work.projects {
                let key = Key(hostID: hostID, projectID: project.projectID)
                if let shown = started[key], shown != project.icon { started[key] = nil }
                guard Self.needsLook(project.icon), started[key] == nil, looks[key] == nil, !failed.contains(key) else { continue }
                started[key] = project.icon
                looks[key] = Task {
                    if !(await self.look(project, onHost: hostID)) {
                        self.started[key] = nil
                        self.failed.insert(key)
                    }
                    self.looks[key] = nil
                }
            }
        }
    }

    /// Returns when no look runs. For tests and pictures.
    func settled() async {
        while let task = looks.values.first {
            await task.value
        }
    }

    private static func needsLook(_ icon: BNProjectIcon) -> Bool {
        icon.pick.isEmpty && (icon.lookedMs == 0 || (!icon.filePick.isEmpty && icon.filePick != icon.source))
    }

    /// One look, to its `set_project_icon`. False when a command failed: the reason is logged.
    private func look(_ project: BNProject, onHost hostID: String) async -> Bool {
        let projectID = project.projectID
        var list = BNListProjectIcons()
        list.projectID = projectID
        let found: [BNFoundIcon]
        switch await run(.listProjectIcons(list), hostID) {
        case .success(.projectIcons(let answer)):
            found = answer.icons
        case .success:
            iconLogger.error("Project \(projectID, privacy: .public): list_project_icons gave an answer of another kind")
            return false
        case .failure(let failure):
            iconLogger.error("Project \(projectID, privacy: .public): list_project_icons failed: \(failure.message, privacy: .public)")
            return false
        }
        var paths = project.icon.filePick.isEmpty ? [] : [project.icon.filePick]
        for icon in found where icon.byItself && !paths.contains(icon.path) {
            paths.append(icon.path)
        }
        var winner: (path: String, image: Data)?
        for path in paths {
            guard let data = await read(path, of: projectID, onHost: hostID) else { continue }
            // Drawing an SVG or a large bitmap takes a while: never on the main actor's time.
            if let image = await Task.detached(operation: { ProjectIconRender.png(from: data) }).value {
                winner = (path, image)
                break
            }
            iconLogger.info("Project \(projectID, privacy: .public): macOS cannot draw \(path, privacy: .public)")
        }
        var set = BNSetProjectIcon()
        set.projectID = projectID
        set.source = winner?.path ?? ""
        set.image = winner?.image ?? Data()
        set.looked = true
        if case .failure(let failure) = await run(.setProjectIcon(set), hostID) {
            // Also the owner's pick made meanwhile: not shown, as the contract says.
            iconLogger.error("Project \(projectID, privacy: .public): set_project_icon failed: \(failure.message, privacy: .public)")
            return false
        }
        return true
    }

    /// The bytes of one candidate. nil when the host gives none: it is passed over, as a file that does not draw.
    private func read(_ path: String, of projectID: String, onHost hostID: String) async -> Data? {
        var read = BNReadProjectIconFile()
        read.projectID = projectID
        read.path = path
        switch await run(.readProjectIconFile(read), hostID) {
        case .success(.projectIconFile(let file)):
            return file.data
        case .success:
            iconLogger.error("Project \(projectID, privacy: .public): reading \(path, privacy: .public) gave an answer of another kind")
        case .failure(let failure):
            iconLogger.error("Project \(projectID, privacy: .public): reading \(path, privacy: .public) failed: \(failure.message, privacy: .public)")
        }
        return nil
    }
}
