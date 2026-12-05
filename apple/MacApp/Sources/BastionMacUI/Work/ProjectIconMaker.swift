import AppKit
import BastionKit

// Card A3202 (CONTRACTS-32.md 5.1 and 8). The faces of the projects for the views that know only a project's ID,
// and the Mac's look by itself: for a project with no pick that no Mac looked at yet (or whose `bastion.json` names
// another file), the first found icon that draws becomes its image.

/// The face of each project of every host, by project ID (a host makes each ID, a UUID, so two hosts never share
/// one). `WorkController.render` takes the hosts' projects before it draws, so the Sidebar's rows, Home and the
/// menus draw the face of now.
@MainActor
enum ProjectFaces {
    /// The face of the project `projectID` (`ProjectFace.of`); nil for nil, or when no host has the project.
    static func face(of projectID: String?) -> ProjectFace? {
        notBuilt("A3202")
    }

    /// Takes the projects of `hosts`: the faces from now on. A project that no host has any more has none.
    static func update(_ hosts: [WorkHost]) {
        notBuilt("A3202")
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

    init(run: @escaping Run) {
        notBuilt("A3202")
    }

    /// Starts a look for each project of each connected host of `hosts` that needs one: its pick is empty and either
    /// `looked_ms` is 0, or `file_pick` is set and differs from `source`. A project whose look runs, or failed on
    /// this connection, is left alone.
    func check(_ hosts: [WorkHost], isConnected: (String) -> Bool) {
        notBuilt("A3202")
    }

    /// Returns when no look runs. For tests and pictures.
    func settled() async {
        notBuilt("A3202")
    }
}
