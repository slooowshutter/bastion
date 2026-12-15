import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

#if DEBUG || targetEnvironment(simulator)
private struct A3826Workspace {
    let project = BNProject.with {
        $0.projectID = BastionID.make()
        $0.kind = .git
        $0.settings.baseBranch = "main"
    }
    let space: BNWorkspace
    init() {
        let projectID = project.projectID
        space = .with {
            $0.workspaceID = BastionID.make()
            $0.projectID = projectID
            $0.branch = "work/café"
            $0.createdMs = FixtureContent.firstTurnMs
            $0.state = .ready
        }
    }
}

@MainActor @Test func a3826_historyShowsOnlyVerifiedCountsAndClearlyMarksAPrefix() throws {
    let work = A3826Workspace()
    let snapshot = BNHostSnapshot.with {
        $0.projects = [work.project]
        $0.workspaces = [work.space]
    }
    let request = try #require(BranchHistory.Request(workspace: work.space, project: work.project))
    var reply = try #require(FixtureChanges.history(request.target, in: snapshot))
    let owner = BastionID.make()
    let full = try #require(try BranchHistory(reply, request: request, hostID: owner))
    let text = PhoneBranchCommits.summary(full)
    #expect(text.contains("2 commits") && text.contains("Origin tracking base main · aaaaaaa"))
    #expect(text.contains("work/café · bbbbbbb") && !text.contains("Partial"))
    reply.cut = true
    reply.commits.removeLast()
    reply.commits[0].subject = "Unexpected\nmessage"
    let prefix = try #require(try BranchHistory(reply, request: request, hostID: owner))
    #expect(PhoneBranchCommits.summary(prefix).contains("1 commit shown · Partial history"))
    #expect(prefix.commits[0].subjectCut && prefix.commits[0].subject == "Commit subject unavailable")
    reply.commits = []
    reply.cut = false
    reply.remoteBase = false
    reply.head = reply.base
    let empty = try #require(try BranchHistory(reply, request: request, hostID: owner))
    let quiet = PhoneBranchCommits.summary(empty)
    #expect(quiet.contains("0 commits") && quiet.contains("Local base main · aaaaaaa"))
    reply.target.branch = "another"
    #expect(FixtureChanges.history(reply.target, in: snapshot) == nil)
}

@MainActor @Test func a3826_staleTargetsNeverReadAndAnUnsupportedReplyDoesNotRetryOrChangeTheWatch() async throws {
    let folder = try PhoneTempFolder().make()
    try folder.records.save([FixtureHost.record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer() },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    let work = A3826Workspace()
    let key = PhoneGitKey(recordID: FixtureHost.recordID, workspaceID: work.space.workspaceID)
    let review = PhoneReviewSource(model: model, key: key)
    await phoneEventually("Fixture connected") { review.shipLink?.id.epoch != nil }
    let live = try #require(review.shipLink)
    var host = live.host
    host.work.projects = [work.project]
    host.work.workspaces = [work.space]
    func make(_ edit: (inout PhoneHost) -> Void = { _ in }, watch: ObjectIdentifier? = nil,
              git: PhoneGit? = nil) -> PhoneBranchCheck? {
        var changed = host
        edit(&changed)
        guard let link = PhoneMachineLink(key.recordID, hosts: [changed], connection: live.connection,
                                          generation: live.id.source.generation) else { return nil }
        return PhoneBranchCheck(key, on: link, watch: watch, git: git)
    }
    let read = try #require(make())
    func entry(_ check: PhoneBranchCheck?) -> PhoneChangesEntry {
        PhoneChangesEntry(id: key) {
            PhoneChangesSource(key: key, connectionID: ObjectIdentifier(live.connection), machine: "Home",
                               history: { check }, list: { FixtureChanges.summary }, file: { _, _ in BNFileDiff() })
        }
    }
    let current = entry(make())
    #expect(read.current(in: current))
    #expect(!read.current(in: nil))
    #expect(!read.current(in: entry(make(watch: ObjectIdentifier(model)))))
    #expect(make(git: .init(state: .with { $0.branch = "other" }, ended: nil)) == nil)
    #expect(make { $0.catchingUp = true } == nil)
    #expect(make { $0.work.workspaces.append(work.space) } == nil)
    #expect(make { $0.work.projects.append(work.project) } == nil)
    #expect(make { $0.work.workspaces[0].archivedMs = 1 } == nil)
    let edits: [(inout PhoneHost) -> Void] = [
        { $0.record.deviceID = "different" },
        { $0.record.firstHostID = BastionID.make() },
        { $0.commandGeneration += 1 },
        { $0.host.epoch = ($0.host.epoch ?? 0) &+ 1 },
        { $0.work.projects[0].createdMs += 1 },
        { $0.work.projects[0].originURL = "other" },
        { $0.work.projects[0].settings.baseBranch = "develop" },
        { $0.work.workspaces[0].createdMs += 1 },
        { $0.work.workspaces[0].branch = "work/cafe\u{301}" }
    ]
    for edit in edits {
        let changed = entry(make(edit))
        #expect(!read.current(in: changed))
        await read.read(in: changed)
        #expect(read.load.result == nil)
    }
    #if os(macOS)
    let sheet = PhoneChangesSheet(entry: entry(read), title: "Workspace changes")
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { withExtendedLifetime(window) {} }
    await phoneEventually("Narrow sheet shows the files and commit button") {
        view.layoutSubtreeIfNeeded()
        let nodes = a3012Nodes(view).compactMap(\.id)
        return nodes.contains("changes.file.0") && nodes.contains("changes.commits")
    }
    #expect(read.load.result == nil)
    #endif
    await read.read(in: current)
    guard case .failure(let failure) = read.load.result else {
        Issue.record("An older Mac's unrecognized reply cannot establish empty history.")
        return
    }
    #expect(!failure.message.isEmpty)
    let date = read.load.started
    await read.read(in: current)
    #expect(read.load.started == date)
    #expect(model.chat == nil && model.gitWatchers.isEmpty)
}
#endif
