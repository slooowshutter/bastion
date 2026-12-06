import AppKit
import BastionKit

// Card A3003. Chief's items on the fixture's "Needs you" (`BastionApp --fixture
// --chief --dashboard needs-you`). Card A3000's sample (`ChiefFixture`) holds
// the three items of `ChiefSamples` on Home Mac and answers
// `answer_chief_item` as an engine would; here the page's source sends it
// there, after the moment the sample's other answers take, so "Sending…"
// shows. The workspaces that the items name (beijing and tokyo of the
// project Bastion, and lima, the workspace of the plan's lane) are not in the
// fixture's lists, so the page's source lists them on Home Mac while Chief's
// sample is on, as a host where Chief is at work would: each item then names
// its workspace, which opens from it. `--needs-you <what>` puts one in front
// for a picture:
//
//   --needs-you chief-question  the question with its three choices (the oldest, in front by itself)
//   --needs-you chief-result    the result of beijing, with what Chief decided there
//   --needs-you chief-note      that result, with a note typed: "Something is wrong" is on
//   --needs-you chief-test      the test of the lane "Ideas start a workspace", with its plan

enum NeedsYouChiefSample {
    /// The workspace of the plan's lane whose test waits (`ChiefSamples.plan`, Lane B).
    static let laneWorkspaceID = "ws-plan-ideas"

    /// `base` (card A1712's source of the fixture), with Chief's answers sent to the window's sample, and the places
    /// that the items name on Home Mac while the sample is on.
    @MainActor
    static func source(_ base: NeedsYouWorkSource, window: DockWindowController) -> NeedsYouWorkSource {
        var source = base
        let hosts = base.hosts
        let run = base.run
        source.hosts = { [weak window] in
            let list = hosts()
            guard window?.chiefSample?.isOn == true else { return list }
            return list.map(places)
        }
        source.run = { [weak window] hostID, command in
            guard NeedsYouWorkSource.isChief(command), let window else { return await run(hostID, command) }
            try? await Task.sleep(for: A1712Fixture.answerDelay)
            return await withCheckedContinuation { continuation in
                window.sendChief(command, toHost: hostID) { answer in
                    switch answer {
                    case .success: continuation.resume(returning: nil)
                    case .failure(let failure): continuation.resume(returning: failure.text)
                    }
                }
            }
        }
        return source
    }

    /// Puts the picture's choice in front, before the page is first drawn.
    @MainActor
    static func show(_ choice: String?, in store: NeedsYouWork, model: DashboardModel) {
        let itemID: String
        switch choice {
        case "chief-question": itemID = ChiefSamples.questionItemID
        case "chief-result", "chief-note": itemID = ChiefSamples.resultItemID
        case "chief-test": itemID = ChiefSamples.testItemID
        default: return
        }
        let key = NeedsYouKey.chief(Fixture.workHostID, itemID)
        model.needsYou.picked = key
        if choice == "chief-note" { store.notes[key] = "The login works, but it still drops the cookie on Safari after the redirect." }
    }

    /// Home Mac with the project Bastion and the three workspaces that the sample's items name, each at the level
    /// Chief has there. A place the host lists already stays as it is.
    static func places(_ host: WorkHost) -> WorkHost {
        guard host.chip.id == Fixture.workHostID else { return host }
        var work = host.work
        let now = ChiefSamples.nowMs
        if !work.projects.contains(where: { $0.projectID == ChiefSamples.workProjectID }) {
            var project = BNProject()
            project.projectID = ChiefSamples.workProjectID
            project.organizationID = work.organizations.first?.organizationID ?? ""
            project.name = "Bastion"
            project.kind = .git
            project.createdMs = now - 40 * 86_400_000
            work.projects.append(project)
        }
        let places: [(id: String, name: String, branch: String, level: BNWorkspaceLevel, thread: String)] = [
            (ChiefSamples.steeredWorkspaceID, "beijing", "bern/fix-the-login", .chiefSteers, ChiefSamples.threadID),
            (ChiefSamples.draftedWorkspaceID, "tokyo", "bern/billing-page", .chiefDrafts, ChiefSamples.threadID),
            (laneWorkspaceID, "lima", "bern/ideas-start-a-workspace", .chiefSteers, ChiefSamples.planThreadID),
        ]
        for (index, place) in places.enumerated() where !work.workspaces.contains(where: { $0.workspaceID == place.id }) {
            var workspace = BNWorkspace()
            workspace.workspaceID = place.id
            workspace.projectID = ChiefSamples.workProjectID
            workspace.name = place.name
            workspace.branch = place.branch
            workspace.state = .ready
            workspace.level = place.level
            workspace.chiefThreadID = place.thread
            workspace.createdMs = now - UInt64(3 - index) * 3_600_000
            work.workspaces.append(workspace)
        }
        return WorkHost(chip: host.chip, work: work)
    }
}
