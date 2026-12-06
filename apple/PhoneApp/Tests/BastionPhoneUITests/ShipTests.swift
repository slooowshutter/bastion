import AppKit
import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// The Ship sheet (CONTRACTS-6.md 5.2, 5.3, 5.7): its rules, the model on the fixture host's `git:` stream and PR
// commands, and its pictures in Light and Dark. What only a tap shows is in `ShipSimTests` (the Simulator).

private func pullRequest(
    state: BNPullRequestState = .open, failed: UInt32 = 0, pending: UInt32 = 0, conflicts: Bool = false, mergeState: String = "CLEAN",
    review: String = ""
) -> BNPullRequest {
    var pr = PhoneShipSample.pullRequest(7, state: state, review: review, mergeState: mergeState, conflicts: conflicts)
    pr.checksFailed = failed
    pr.checksPending = pending
    return pr
}

@Test func ship_mergeIsOffInTheOrderOfTheHost() {
    let clean = PhoneShipSample.git(ahead: 1)
    #expect(PhoneShip.mergeOff(pullRequest(), git: clean, base: "main") == nil)
    #expect(PhoneShip.mergeOff(pullRequest(mergeState: "UNSTABLE"), git: clean, base: "main") == nil)
    #expect(PhoneShip.mergeOff(pullRequest(mergeState: ""), git: nil, base: "main") == nil, "a state GitHub did not give: the host decides")
    // 5.7.1 rule 4: a draft first, then conflicts, then checks, then the merge state.
    let all = pullRequest(state: .draft, failed: 1, pending: 1, conflicts: true, mergeState: "BLOCKED")
    #expect(PhoneShip.mergeOff(all, git: clean, base: "main")?.hasPrefix("A draft") == true)
    #expect(PhoneShip.mergeOff(pullRequest(failed: 1, conflicts: true), git: clean, base: "dev")?.contains("conflicts with dev") == true)
    #expect(PhoneShip.mergeOff(pullRequest(mergeState: "DIRTY"), git: clean, base: "main")?.contains("conflicts") == true)
    #expect(PhoneShip.mergeOff(pullRequest(failed: 2, pending: 1), git: clean, base: "main") == "2 checks failed.")
    #expect(PhoneShip.mergeOff(pullRequest(pending: 1), git: clean, base: "main") == "Checks are still running.")
    // Rule 5: a commit that is not pushed.
    #expect(PhoneShip.mergeOff(pullRequest(), git: PhoneShipSample.git(ahead: 2, unpushed: 1), base: "main")?.hasPrefix("Push first") == true)
    #expect(PhoneShip.mergeOff(pullRequest(mergeState: "BEHIND"), git: clean, base: "main")?.contains("behind main") == true)
    #expect(PhoneShip.mergeOff(pullRequest(mergeState: "BLOCKED"), git: clean, base: "main")?.contains("review") == true)
    #expect(PhoneShip.mergeOff(pullRequest(mergeState: "BLOCKED", review: "APPROVED"), git: clean, base: "main")?.contains("rule") == true)
    #expect(PhoneShip.mergeOff(pullRequest(mergeState: "UNKNOWN"), git: clean, base: "main") == "GitHub does not allow this merge yet.")
}

@Test func ship_theStepFollowsTheBranchAndItsPullRequest() {
    let base = "main"
    #expect(PhoneShip.step(nil, git: nil, base: base) == .nothingYet, "before the git: stream answers")
    #expect(PhoneShip.step(nil, git: PhoneShipSample.git(ahead: 0), base: base) == .nothingYet)
    #expect(PhoneShip.step(nil, git: PhoneShipSample.git(ahead: 2), base: base) == .create)
    #expect(PhoneShip.step(pullRequest(state: .closed), git: PhoneShipSample.git(ahead: 2), base: base) == .create, "a closed PR: a new one")
    #expect(PhoneShip.step(pullRequest(), git: PhoneShipSample.git(ahead: 2), base: base) == .merge(off: nil))
    #expect(PhoneShip.step(pullRequest(state: .merged), git: PhoneShipSample.git(ahead: 0), base: base) == .merged)
    #expect(PhoneShip.track(.nothingYet) == 0)
    #expect(PhoneShip.track(.create) == 1)
    #expect(PhoneShip.track(.merge(off: "Checks are still running.")) == 2)
    #expect(PhoneShip.track(.merge(off: nil)) == 3)
    #expect(PhoneShip.track(.merged) == PhoneShip.trackLabels.count)
    // The stream's PR is the live one; the read one only fills in before it.
    var details = BNPullRequestDetails()
    details.pullRequest = pullRequest(state: .open)
    var git = PhoneShipSample.git(ahead: 1)
    #expect(PhoneShip.pullRequest(git: git, details: details)?.state == .open)
    git.pullRequest = pullRequest(state: .merged)
    #expect(PhoneShip.pullRequest(git: git, details: details)?.state == .merged)
    #expect(PhoneShip.pullRequest(git: nil, details: BNPullRequestDetails()) == nil)
}

@Test func ship_aNewPullRequestIsFilledAsTheContractSays() {
    // 5.3: the newest chat's title, and "Made with Bastion." with each title in a code span.
    #expect(PhoneShip.defaultTitle(["Fix the tie-break", "Older"], workspace: "ws") == "Fix the tie-break")
    #expect(PhoneShip.defaultTitle(["", "  "], workspace: "Standings") == "Standings")
    #expect(PhoneShip.defaultTitle(["Two\nlines"], workspace: "ws") == "Two lines")
    #expect(PhoneShip.defaultTitle([String(repeating: "a", count: 300)], workspace: "ws").count == Limits.prTitleMax)
    #expect(PhoneShip.defaultBody([]) == "Made with Bastion.")
    #expect(PhoneShip.defaultBody(["Ask @lea", "Use `x`"]) == "Made with Bastion.\n\nChats:\n- `Ask @lea`\n- `Use 'x'`")
    // What the host refuses is off before a tap.
    #expect(PhoneShip.createOff(title: "  ", body: "") == "Give it a title.")
    #expect(PhoneShip.createOff(title: "One\u{7}", body: "") == "The title holds a line break.")
    #expect(PhoneShip.createOff(title: String(repeating: "a", count: Limits.prTitleMax + 1), body: "") != nil)
    #expect(PhoneShip.createOff(title: "Fine", body: String(repeating: "b", count: Limits.prBodyMaxBytes + 1)) != nil)
    #expect(PhoneShip.createOff(title: "Fine", body: "Made with Bastion.") == nil)
}

@Test func ship_theRowSaysWhereThePullRequestStands() {
    var git = PhoneShipSample.git(of: PhoneShipSample.readyID)
    #expect(PhoneShip.summary(git: git, stage: nil) == .init(title: "Pull request #205", detail: "3 passed · ready to merge", tone: .ready))
    git.pullRequest.checksPending = 1
    #expect(PhoneShip.summary(git: git, stage: nil).tone == .working)
    git.pullRequest.checksFailed = 1
    #expect(PhoneShip.summary(git: git, stage: nil).tone == .failed)
    git.pullRequest.state = .merged
    #expect(PhoneShip.summary(git: git, stage: nil).detail == "Merged")
    // Before the stream: the stage the host sends for every workspace.
    #expect(PhoneShip.summary(git: nil, stage: .readyForPr).detail == "Ready for a pull request")
    #expect(PhoneShip.summary(git: nil, stage: .readyToMerge).tone == .ready)
    #expect(PhoneShip.summary(git: PhoneShipSample.git(ahead: 3), stage: .building).detail == "3 commits, no pull request yet")
    #expect(PhoneShip.summary(git: nil, stage: nil).title == "Pull request")
}

@Test func ship_theThreadIsOldestFirstAndKeepsWhatSaysSomething() {
    let now = PhoneShipSample.now
    var details = PhoneShipSample.details(of: PhoneShipSample.readyID, now: now)
    var empty = BNPullRequestReview()
    empty.author = "bot"
    empty.state = "COMMENTED"
    empty.submittedAt = PhoneShipSample.time(ago: 10, now: now)
    details.reviews.append(empty)
    let thread = PhoneShip.thread(details)
    #expect(thread.map(\.author) == ["lea-m", "tom-k", "lea-m"], "the empty review of line comments is left out")
    #expect(thread.map(\.verb) == ["commented", "commented", "approved"])
    #expect(PhoneShip.age(thread[0].time, now: now) == "3h")
    #expect(PhoneShip.age("2026-12-05T10:00:00.123Z", now: Date(timeIntervalSince1970: 1_796_468_401)) == "1h")
    #expect(PhoneShip.age("", now: now) == "")
    #expect(PhoneShip.age("yesterday", now: now) == "")
    #expect(PhoneShip.reviewWord("CHANGES_REQUESTED") == "Changes requested")
    #expect(PhoneShip.reviewWord("") == nil)
}

@Test func ship_theFixtureRefusesAsAHost() async throws {
    let world = FixtureWorld(now: PhoneShipSample.now)
    // 5.7.1: checks that run, then a branch with no open PR.
    if case .failure(let refusal) = await world.merge("ws-f1", method: .squash) {
        #expect(refusal == FixtureRefusal(code: .failedPrecondition, message: "a check of the pull request failed or still runs"))
    } else {
        Issue.record("a PR whose checks run was merged")
    }
    if case .failure(let refusal) = await world.merge("ws-images", method: .squash) {
        #expect(refusal.message == "this branch has no open pull request")
    } else {
        Issue.record("a branch with no PR was merged")
    }
    if case .failure(let refusal) = await world.merge(PhoneShipSample.readyID, method: .unspecified) {
        #expect(refusal.code == .invalidArgument)
    } else {
        Issue.record("no method was taken")
    }
    let merged = try await world.merge(PhoneShipSample.readyID, method: .squash).get()
    #expect(merged.state == .merged)
    #expect(await world.git(PhoneShipSample.readyID)?.state.pullRequest.state == .merged)
    // 5.3: a PR of a branch with commits; the second ask gives the same one, `existed`.
    var create = BNCreatePullRequest()
    create.workspaceID = "ws-images"
    create.title = "Group image sizes"
    create.body = "Made with Bastion."
    let made = try await world.createPull(create).get()
    #expect(made.state == .open && !made.existed)
    #expect(await world.git("ws-images")?.state.unpushed == 0, "a create pushes first")
    #expect(try await world.createPull(create).get().existed)
    #expect(await world.readPull("ws-images")?.title == "Group image sizes")
    create.workspaceID = "ws-voice"
    if case .failure(let refusal) = await world.createPull(create) {
        #expect(refusal.message == "the branch has no commit to propose")
    } else {
        Issue.record("a branch with no commit got a PR")
    }
}

@MainActor @Test func ship_theModelFollowsTheGitStreamAndRunsTheCommands() async throws {
    let keys = try FixtureHost.keys()
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { _ in FixtureDialer() }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("the fixture is ready") { model.hosts.first?.state == .ready && !(model.hosts.first?.work.workspaces.isEmpty ?? true) }
    let ready = PhoneGitKey(recordID: FixtureHost.recordID, workspaceID: PhoneShipSample.readyID)

    // The fixture's project is on GitHub: the Chats sheet has the row, and the sheet its values.
    #expect(PhoneRoot.shipEntry(of: model, ready) != nil)
    #expect(PhoneRoot.shipValues(of: model, ready)?.gitHub == true)
    #expect(PhoneRoot.shipValues(of: model, ready)?.git == nil, "nothing before a watch")

    // Two screens watch; the stream gives the state of the branch.
    model.watchGit(ready)
    model.watchGit(ready)
    await phoneEventually("the git: stream of the workspace") { model.gits[ready]?.state?.pullRequest.number == 205 }
    let values = try #require(PhoneRoot.shipValues(of: model, ready))
    #expect(values.git?.branch == PhoneSample.workspaces.first { $0.id == PhoneShipSample.readyID }?.branch)
    #expect(PhoneShip.step(values.git?.pullRequest, git: values.git, base: values.base) == .merge(off: nil))

    // 5.7.2 and 5.7.3.
    let details = try await model.readPullRequest(ready)
    #expect(details.title.hasPrefix("Police Nationale glossary"))
    #expect(details.comments.count == 2 && details.reviews.count == 1)
    try await model.refreshPullRequest(ready)

    // 5.7.1: the merge's answer, and the stream shows it at once.
    let merged = try await model.mergePullRequest(ready, method: .squash)
    #expect(merged.state == .merged)
    await phoneEventually("the stream shows the merge") { model.gits[ready]?.state?.pullRequest.state == .merged }

    // A refusal comes back in the host's words.
    let running = PhoneGitKey(recordID: FixtureHost.recordID, workspaceID: "ws-f1")
    await #expect(throws: PhoneCreateError(message: "a check of the pull request failed or still runs")) {
        _ = try await model.mergePullRequest(running, method: .squash)
    }
    // 5.2 and 5.3 on a branch with commits and no PR.
    let images = PhoneGitKey(recordID: FixtureHost.recordID, workspaceID: "ws-images")
    model.watchGit(images)
    await phoneEventually("the branch of Group image sizes") { model.gits[images]?.state?.unpushed == 2 }
    try await model.pushBranch(images, force: false)
    await phoneEventually("the push shows") { model.gits[images]?.state?.unpushed == 0 }
    let made = try await model.createPullRequest(images, title: "Group image sizes", body: "Made with Bastion.", draft: true)
    #expect(made?.state == .draft)
    await phoneEventually("the new PR shows") { model.gits[images]?.state?.pullRequest.state == .draft }

    // The last watcher leaves: the stream's events are dropped.
    model.unwatchGit(ready)
    #expect(model.gitWatchers[ready] == 1)
    model.unwatchGit(ready)
    #expect(model.gitWatchers[ready] == nil)
    #expect(model.watchedGits(of: FixtureHost.recordID) == ["ws-images"])
    await model.stop()
}

@MainActor @Test func ship_aProjectWithNoGitHubHasNoRow() {
    var work = WorkState()
    var organization = BNOrganization()
    organization.organizationID = "org"
    var project = BNProject()
    project.projectID = "p"
    project.organizationID = "org"
    project.kind = .git
    project.originURL = "https://github.com/a/b.git"
    work.organizations = [organization]
    #expect(!PhoneRoot.hasGitHub(project, in: work), "no GitHub login")
    work.organizations[0].gitLoginID = "login"
    #expect(PhoneRoot.hasGitHub(project, in: work))
    project.originURL = "git@github.com:a/b.git"
    #expect(PhoneRoot.hasGitHub(project, in: work))
    project.originURL = "https://gitlab.com/a/b.git"
    #expect(!PhoneRoot.hasGitHub(project, in: work))
    project.originURL = "https://github.com/a/b.git"
    project.kind = .folder
    #expect(!PhoneRoot.hasGitHub(project, in: work), "a plain folder")
    #expect(!PhoneRoot.hasGitHub(nil, in: work))
}

@MainActor @Test func ship_theDashboardOffersTheNextStep() {
    #expect(PhoneHomeScreen.shipWord(.readyForPr) == "Create PR")
    #expect(PhoneHomeScreen.shipWord(.readyToMerge) == "Merge")
    #expect(PhoneHomeScreen.shipWord(.inReview) == nil)
    #expect(PhoneHomeScreen.shipWord(nil) == nil)
}

/// The sheet in its four states, the Chats sheet with its row, and the composer with its mic, in both modes. The
/// colors of the theme are checked in Dark (`expectThemePicture` reads them in Dark); in Light the ground is paper.
@MainActor @Test func ship_picturesInLightAndDark() throws {
    let before = PhoneSnapshot.colorScheme
    defer { PhoneSnapshot.colorScheme = before }
    for scheme in [ColorScheme.dark, .light] {
        PhoneSnapshot.colorScheme = scheme
        for screen in [PhoneScreen.ship, .shipRunning, .shipCreate, .shipMerged, .chatsShip, .chat, .chatDictating] {
            let png = try PhoneSnapshot.png(of: screen)
            let bitmap = try #require(NSBitmapImageRep(data: png))
            if scheme == .dark { expectThemePicture(bitmap, "\(screen.rawValue) in Dark") }
            // The bottom left corner is the ground of the sheet or of the screen.
            let corner = try #require(bitmap.colorAt(x: 4, y: bitmap.pixelsHigh - 4)?.usingColorSpace(.deviceRGB))
            let light = (corner.redComponent + corner.greenComponent + corner.blueComponent) / 3
            #expect(scheme == .dark ? light < 0.25 : light > 0.9, "\(screen.rawValue) in \(scheme): the ground is \(light)")
        }
    }
}

@Test func ship_methodsChecksAndSummaryEdgeCases() {
    #expect(PhoneShip.methods == [.squash, .merge, .rebase])
    #expect(PhoneShip.methodName(.squash) == "Squash")
    #expect(PhoneShip.methodName(.merge) == "Merge")
    #expect(PhoneShip.methodName(.rebase) == "Rebase")
    #expect(PhoneShip.mergeLabel(.squash) == "Squash and merge")
    #expect(PhoneShip.mergeLabel(.merge) == "Create a merge commit")
    #expect(PhoneShip.mergeLabel(.rebase) == "Rebase and merge")
    #expect(PhoneShip.mergeQuestion(.rebase, number: 42, base: "develop") == "Rebase and merge pull request #42 into develop?")
    #expect(PhoneShip.methodDetail(.merge, base: "develop").contains("merge commit"))
    #expect(PhoneShip.methodDetail(.rebase, base: "develop").contains("one by one"))
    #expect(PhoneShip.methodDetail(.squash, base: "develop").contains("one commit"))

    // Checks line with skipped-only and no checks, plus GitHub iOS smart disclosure rules.
    let skipped = PhoneShipSample.pullRequest(9, checks: [PhoneShipSample.check("CI / optional", .skipped)])
    #expect(PhoneShip.checksLine(skipped) == "1 skipped")
    #expect(PhoneShip.checksSummary(skipped) == "1 skipped")
    #expect(!PhoneShip.checksOpenByDefault(skipped))
    let none = PhoneShipSample.pullRequest(10, checks: [])
    #expect(PhoneShip.checksLine(none) == nil)
    #expect(PhoneShip.checksSummary(none) == nil)
    let allPassed = PhoneShipSample.pullRequest(11)
    #expect(PhoneShip.checksSummary(allPassed) == "All 3 passed")
    #expect(!PhoneShip.checksOpenByDefault(allPassed), "passing checks start collapsed")
    let oneRunning = PhoneShipSample.pullRequest(12, checks: [PhoneShipSample.check("CI / build", .passed), PhoneShipSample.check("CI / test", .pending)])
    #expect(PhoneShip.checksSummary(oneRunning) == "1 passed · 1 running")
    #expect(PhoneShip.checksOpenByDefault(oneRunning), "running checks open inline")
    let oneFailed = PhoneShipSample.pullRequest(13, checks: [PhoneShipSample.check("CI / build", .failed)])
    #expect(PhoneShip.checksSummary(oneFailed) == "1 failed")
    #expect(PhoneShip.checksOpenByDefault(oneFailed), "failed checks open inline")

    // Summary for draft, closed, conflicts, and stages.
    let draftGit = PhoneShipSample.git(ahead: 1, pullRequest: pullRequest(state: .draft))
    #expect(PhoneShip.summary(git: draftGit, stage: nil) == .init(title: "Pull request #7", detail: "Draft", tone: .plain))
    let closedGit = PhoneShipSample.git(ahead: 1, pullRequest: pullRequest(state: .closed))
    #expect(PhoneShip.summary(git: closedGit, stage: nil) == .init(title: "Pull request #7", detail: "Closed", tone: .plain))
    let conflictGit = PhoneShipSample.git(ahead: 1, pullRequest: pullRequest(conflicts: true))
    #expect(PhoneShip.summary(git: conflictGit, stage: nil) == .init(title: "Pull request #7", detail: "Conflicts with the base branch", tone: .failed))
    #expect(PhoneShip.summary(git: nil, stage: .inReview) == .init(title: "Pull request", detail: "In review", tone: .working))
    #expect(PhoneShip.summary(git: nil, stage: .merged) == .init(title: "Pull request", detail: "Merged", tone: .merged))
}
