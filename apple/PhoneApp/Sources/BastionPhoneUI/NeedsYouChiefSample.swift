import BastionKit
import Foundation

// Card A3012. Chief's three items of `ChiefSamples` on the phone's "Needs
// you", for the pictures and the tests: the question about tokyo, the result
// of beijing and the test of the lane of lima, on Home Mac, whose project
// Bastion lists those three workspaces at the levels Chief has there, as a
// Mac where Chief is at work would. One agent waits on an approval too, so
// the picture shows Chief's items first.
//
// With `--fixture --chief`, the fixture's Mac lists the same three
// workspaces, in its own project bastion (`places`), so that each item names
// its workspace and opens it.

@MainActor
enum NeedsYouChiefSample {
    static let recordID = "sample-home"

    /// The three workspaces that the items name: their IDs, names, branches,
    /// levels and threads (the Mac's `NeedsYouChiefSample.places`).
    nonisolated static let places: [(id: String, name: String, branch: String, level: BNWorkspaceLevel, thread: String)] = [
        (ChiefSamples.steeredWorkspaceID, "beijing", "bern/fix-the-login", .chiefSteers, ChiefSamples.threadID),
        (ChiefSamples.draftedWorkspaceID, "tokyo", "bern/billing-page", .chiefDrafts, ChiefSamples.threadID),
        ("ws-plan-ideas", "lima", "bern/ideas-start-a-workspace", .chiefSteers, ChiefSamples.planThreadID),
    ]

    /// Home Mac with Chief's sample: its items, its plans, and the places
    /// they name.
    static var host: PhoneHost {
        var work = WorkState()
        var project = BNProject()
        project.projectID = ChiefSamples.workProjectID
        project.name = "Bastion"
        project.kind = .git
        work.projects = [project]
        work.workspaces = workspaces(projectID: project.projectID, nowMs: ChiefSamples.nowMs)
        work.chief = ChiefSamples.state()
        let record = HostRecord(
            id: recordID, name: "Home Mac", shortName: "Home", colorHex: "#4ade80", endpoint: .local(socketPath: ""), deviceID: "sample-phone")
        return PhoneHost(record: record, state: .ready, row: nil, host: HostState(), work: work, catchingUp: false)
    }

    /// The moment of the sample, as the phone's clock.
    static var now: Date { Date(timeIntervalSince1970: Double(ChiefSamples.nowMs) / 1000) }

    /// The tab with Chief's three items and one agent that waits on an
    /// approval, with the answers `answers`.
    static func values(answers: NeedsYouAnswerState = NeedsYouAnswerState()) -> NeedsYouValues {
        var values = NeedsYouValues.of(hosts: [host], facts: [:], answers: answers, now: now)
        values.asks = [
            NeedsYouAsk(
                recordID: recordID, workspaceID: "ws-tie", chatID: "chat-tie", workspace: "Standings tie-break", chat: "Tie-break rules",
                line: "Approve or deny: Bash", age: "4m", machine: .home)
        ]
        return values
    }

    /// The three places, in the project `projectID`, made an hour or so
    /// before `nowMs`.
    nonisolated static func workspaces(projectID: String, nowMs: UInt64) -> [BNWorkspace] {
        places.enumerated().map { index, place in
            var workspace = BNWorkspace()
            workspace.workspaceID = place.id
            workspace.projectID = projectID
            workspace.name = place.name
            workspace.branch = place.branch
            workspace.state = .ready
            workspace.level = place.level
            workspace.chiefThreadID = place.thread
            workspace.createdMs = nowMs - UInt64(3 - index) * 3_600_000
            return workspace
        }
    }
}

#if DEBUG || targetEnvironment(simulator)
extension NeedsYouFixture {
    /// `--fixture --chief`: a snapshot that holds Chief's items lists the
    /// workspaces they name, in the fixture's project bastion. One that the
    /// snapshot lists already stays as it is.
    static func addChiefPlaces(to snapshot: inout BNHostSnapshot, nowMs: UInt64) {
        guard !snapshot.chiefItems.isEmpty else { return }
        let listed = Set(snapshot.workspaces.map(\.workspaceID))
        let project = snapshot.projects.first { $0.name == "bastion" }?.projectID ?? snapshot.projects.first { !$0.chief }?.projectID ?? ""
        snapshot.workspaces += NeedsYouChiefSample.workspaces(projectID: project, nowMs: nowMs).filter { !listed.contains($0.workspaceID) }
    }
}
#endif
