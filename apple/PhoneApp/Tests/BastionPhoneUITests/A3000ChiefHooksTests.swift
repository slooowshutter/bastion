import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// Tests of card A3000: the hooks of the iPhone app that cards A3011 and
// A3012 fill (CONTRACTS-30.md 10.1 point 4 and section 11), and the fixture
// host with Chief's sample (`--fixture --chief`), which answers the nine
// commands of 2.3.

// MARK: - The place and the screens

/// Since the Drawer design (#195) there is no tab bar: Chief is a place of the drawer, as Needs you is
/// (`a3011_chiefIsTheDrawersRowBetweenTheDashboardAndNeedsYou`).
@Test func a3000_chiefIsAPlaceOfThePhone() {
    #expect(PhoneTab.allCases == [.workspaces, .needsYou, .ideas, .chief])
    #expect(PhoneTab.chief.title == "Chief" && PhoneTab.chief.rawValue == "chief")
    // The three places of before keep their names and their icons.
    #expect(PhoneTab.allCases.prefix(3).map(\.title) == ["Workspaces", "Needs you", "Ideas"])
    #expect(PhoneTab.allCases.allSatisfy { !$0.symbol(selected: true).isEmpty && $0.symbol(selected: true) != $0.symbol(selected: false) })
}

@Test func a3000_theScreensOfChiefAreThreeStubsThatScreenOpens() {
    #expect(PhoneScreen(rawValue: "chief") == .chief && PhoneScreen(rawValue: "chief-thread") == .chiefThread && PhoneScreen(rawValue: "plan") == .plan)
    #expect(PhoneScreen.chiefPictures == [.chief, .chiefThread, .plan])
    for screen in PhoneScreen.chiefPictures {
        let arguments = ["Bastion", "--screen", screen.rawValue]
        // Drawn alone, as the screens of the Ideas tab: no workspace is under them.
        #expect(PhoneRoot.start(for: arguments, readsArguments: true) == .sample)
        #expect(PhoneRoot.ideasScreen(for: arguments) == screen && PhoneRoot.path(for: arguments).isEmpty)
        #expect(screen.ideasSample == nil && screen.xPostID == nil)
    }
    // Each says whose it is.
    #expect(PhoneChiefStub.title("A3011") == "Chief (card A3011)" && PhoneChiefStub.title("A3012") == "Chief (card A3012)")
    // The values of a stub are those of every screen: equal, and sendable.
    #expect(ChiefTabValues() == ChiefTabValues() && PlanValues() == PlanValues())
    // A route over the tab names its screen and its Mac.
    #expect(PhoneChiefRoute.thread(recordID: "r", chatID: "c").screen == .chiefThread)
    #expect(PhoneChiefRoute.plan(recordID: "r", planID: "p").screen == .plan && PhoneChiefRoute.plan(recordID: "r", planID: "p").recordID == "r")
}

#if os(macOS)
@MainActor @Test func a3000_theScreensOfChiefDrawTheMark() throws {
    for screen in PhoneScreen.chiefPictures {
        let png = try PhoneSnapshot.png(of: screen)
        let bitmap = try #require(NSBitmapImageRep(data: png))
        #expect(bitmap.pixelsWide == 1206 && bitmap.pixelsHigh == 2622, "\(screen)")
        // The mark is in the accent of the theme: some of the picture has that color.
        let accent = try #require(NSColor(PhoneTheme.Color.accent).usingColorSpace(.deviceRGB))
        var marked = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh / 2, by: 3) {
            for x in stride(from: 0, to: bitmap.pixelsWide / 2, by: 3) {
                guard let color = bitmap.colorAt(x: x, y: y) else { continue }
                let near = abs(color.redComponent - accent.redComponent) < 0.04 && abs(color.greenComponent - accent.greenComponent) < 0.04
                    && abs(color.blueComponent - accent.blueComponent) < 0.04
                if near { marked += 1 }
            }
        }
        #expect(marked > 50, "\(screen): \(marked) points of the mark")
    }
    #expect(try PhoneSnapshot.png(of: .chief) != PhoneSnapshot.png(of: .chiefThread))
    // A picture is the same at each run, also while a thread works: the twinkle of the drawer's mark stands still.
    let working = PhoneDrawer(values: PhoneDrawerValues(chiefWorking: true), actions: PhoneDrawerActions())
    #expect(try PhoneSnapshot.png(drawing: working) == PhoneSnapshot.png(drawing: working))
    #expect(try PhoneSnapshot.png(drawing: working) != PhoneSnapshot.png(drawing: PhoneDrawer(values: PhoneDrawerValues(), actions: PhoneDrawerActions())))
}
#endif

@MainActor @Test func a3000_anyScreenAsksTheRootForChief() {
    // A screen drawn alone gets the empty actions: a tap does nothing, and never crashes.
    let empty = EnvironmentValues().phoneChief
    empty.showChief()
    empty.showThread("r", "c")
    empty.showPlan("r", "p")

    // The root's: recorded here as the root wires them.
    @MainActor final class Asked { var routes: [String] = [] }
    let asked = Asked()
    var values = EnvironmentValues()
    values.phoneChief = PhoneChiefActions(
        showChief: { asked.routes.append("chief") }, showThread: { asked.routes.append("thread \($0) \($1)") },
        showPlan: { asked.routes.append("plan \($0) \($1)") })
    values.phoneChief.showChief()
    values.phoneChief.showThread("home", ChiefSamples.threadID)
    values.phoneChief.showPlan("home", ChiefSamples.planID)
    #expect(asked.routes == ["chief", "thread home \(ChiefSamples.threadID)", "plan home \(ChiefSamples.planID)"])
}

// MARK: - The fixture host

#if DEBUG || targetEnvironment(simulator)
private func a3000_code(_ result: BNCommandResult.OneOf_Result?) -> BNErrorCode? {
    if case .error(let error)? = result { error.code } else { nil }
}

@Test func a3000_theFixtureHostKnowsNoChiefUnlessAsked() async throws {
    let now = Date(timeIntervalSince1970: 1_794_493_380)
    let world = FixtureWorld(now: now)
    let held = await world.hostState()
    #expect(!held.snapshot.hasChief && held.snapshot.chiefActions.isEmpty && held.snapshot.chiefItems.isEmpty && held.snapshot.plans.isEmpty)
    #expect(!held.snapshot.projects.contains { $0.chief })
    #expect(await world.chiefAfterSnapshot().isEmpty)
    // A host older than part 30 refuses the nine, and changes nothing.
    let refused = await world.chiefCommand(.openChief(BNOpenChief()), now: now)
    #expect(a3000_code(refused?.result) == .invalidArgument && refused?.events.isEmpty == true)
    #expect(await world.hostState().seq == held.seq)
    // A command of another part is not Chief's.
    #expect(await world.chiefCommand(.listAsks(BNListAsks()), now: now) == nil)
}

@Test func a3000_theFixtureHostWithChiefHoldsTheSampleAndAnswersItsCommands() async throws {
    let now = Date(timeIntervalSince1970: 1_794_493_380)
    let world = FixtureWorld(now: now, chief: true)
    let plain = await FixtureWorld(now: now).hostState()
    let first = await world.hostState()
    // The sample of a host with no home yet; the rest of the snapshot is the fixture's own.
    #expect(!first.snapshot.hasChief)
    #expect(first.snapshot.chiefActions.map(\.actionID) == [ChiefSamples.draftActionID, ChiefSamples.heldActionID])
    #expect(first.snapshot.chiefItems.count == 3)
    #expect(first.snapshot.plans.map(\.planID) == [ChiefSamples.proposedPlanID, ChiefSamples.planID, ChiefSamples.changedPlanID])
    #expect(first.snapshot.chiefActions == ChiefSamples.actions(nowMs: 1_794_493_380_000).filter(ChiefState.isOpen))
    var rest = first.snapshot
    rest.chiefActions = []
    rest.chiefItems = []
    rest.plans = []
    #expect(rest == plain.snapshot && first.seq == plain.seq)

    // The failed action follows the first snapshot, once.
    let after = await world.chiefAfterSnapshot()
    #expect(after.map(\.seq) == [first.seq + 1])
    guard case .chiefActionUpserted(let failed)? = after.first?.event else {
        Issue.record("no failed action after the snapshot")
        return
    }
    #expect(failed.actionID == ChiefSamples.failedActionID && failed.state == .failed)
    #expect(await world.chiefAfterSnapshot().isEmpty)

    // open_chief: the home, then its project, its workspace and its two threads as events, numbered in order.
    let opened = try #require(await world.chiefCommand(.openChief(BNOpenChief()), now: now))
    #expect(opened.result == .chief(ChiefSamples.home))
    #expect(opened.events.map(\.seq) == Array(first.seq + 2...first.seq + 5))
    let second = await world.hostState()
    #expect(second.seq == first.seq + 5 && second.snapshot.chief == ChiefSamples.home)
    #expect(second.snapshot.projects.filter(\.chief).map(\.name) == ["Chief"])
    #expect(second.snapshot.workspaces.filter { $0.workspaceID == ChiefSamples.workspaceID }.count == 1)
    #expect(second.snapshot.chats.filter { $0.workspaceID == ChiefSamples.workspaceID }.map(\.chatID).sorted() == [ChiefSamples.threadID, ChiefSamples.planThreadID].sorted())
    // A thread is a chat: it has a stream, and its workspace takes a new one.
    let stream = await world.events(chat: ChiefSamples.threadID)
    let record = await world.record(chat: ChiefSamples.planThreadID)
    #expect(stream == [] && record?.title == "Ten things from the walk")
    let made = await world.createChat(in: ChiefSamples.workspaceID, agent: "", now: now)
    #expect(made?.chat?.workspaceID == ChiefSamples.workspaceID)
    // Again: the same home, and nothing told.
    let again = try #require(await world.chiefCommand(.openChief(BNOpenChief()), now: now))
    #expect(again.result == .chief(ChiefSamples.home) && again.events.isEmpty)

    // A level of a sample workspace, and of one made after the start.
    var level = BNSetWorkspaceLevel()
    level.workspaceID = PhoneSample.chatWorkspace.id
    level.level = .chiefSteers
    let steered = try #require(await world.chiefCommand(.setWorkspaceLevel(level), now: now))
    guard case .workspace(let workspace) = steered.result else {
        Issue.record("no workspace")
        return
    }
    #expect(workspace.level == .chiefSteers && !workspace.chiefThreadID.isEmpty && workspace.name == PhoneSample.chatWorkspace.name)
    #expect(await world.hostState().snapshot.workspaces.first { $0.workspaceID == PhoneSample.chatWorkspace.id }?.level == .chiefSteers)
    let project = try #require(first.snapshot.projects.first { $0.kind == .git })
    let space = try #require(await world.createWorkspace(in: project.projectID, now: now)?.workspace)
    level.workspaceID = space.workspaceID
    level.level = .chiefDrafts
    #expect(a3000_code(await world.chiefCommand(.setWorkspaceLevel(level), now: now)?.result) == nil)
    #expect(await world.hostState().snapshot.workspaces.first { $0.workspaceID == space.workspaceID }?.level == .chiefDrafts)

    // An undo and an answer leave the next snapshot; a stopped plan too.
    var undo = BNDecideChiefAction()
    undo.actionID = ChiefSamples.heldActionID
    undo.decision = .undo
    #expect(a3000_code(await world.chiefCommand(.decideChiefAction(undo), now: now)?.result) == nil)
    var answer = BNAnswerChiefItem()
    answer.itemID = ChiefSamples.testItemID
    answer.choiceID = "works"
    #expect(await world.chiefCommand(.answerChiefItem(answer), now: now)?.events.count == 2)
    var stop = BNStopPlan()
    stop.planID = ChiefSamples.proposedPlanID
    #expect(a3000_code(await world.chiefCommand(.stopPlan(stop), now: now)?.result) == nil)
    let last = await world.hostState().snapshot
    #expect(last.chiefActions.map(\.actionID) == [ChiefSamples.draftActionID])
    #expect(last.chiefItems.count == 2 && last.plans.map(\.planID) == [ChiefSamples.planID, ChiefSamples.changedPlanID])
    #expect(last.plans.first?.lanes.first { $0.laneID == ChiefSamples.ideasLaneID }?.state == .inReview)
}

@MainActor @Test func a3000_theAppFoldsChiefFromTheFixtureAndItsCommandsGoThroughTheConnection() async throws {
    let keys = try FixtureHost.keys()
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let world = FixtureWorld(chief: true)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { _ in FixtureDialer(world: world) }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    // The snapshot, and the failed action after it.
    await phoneEventually("the fixture is ready with Chief's sample") {
        model.hosts.first?.state == .ready && model.hosts.first?.work.chief.failed.count == 1
    }
    var chief = try #require(model.hosts.first).work.chief
    #expect(chief.home == nil && chief.actions.count == 2 && chief.items.count == 3 && chief.plans.count == 3)
    // The list of workspaces is the fixture's own: no project of Chief yet.
    #expect(model.hosts.first?.work.chiefProject == nil)
    #expect(model.hosts.first?.work.workspaces.map(\.workspaceID).sorted() == PhoneSample.workspaces.map(\.id).sorted())

    let connection = try #require(model.connection(ofRecord: FixtureHost.recordID))
    #expect(try await connection.openChief() == ChiefSamples.home)
    await phoneEventually("Chief's project and its threads") { model.hosts.first?.work.chiefThreads.count == 2 }
    #expect(model.hosts.first?.work.chief.home == ChiefSamples.home && model.hosts.first?.work.chiefProject?.name == "Chief")

    #expect(try await connection.decideChiefAction(ChiefSamples.draftActionID, .drop).state == .dropped)
    #expect(try await connection.answerChiefItem(ChiefSamples.questionItemID, choiceID: "usd").choiceID == "usd")
    #expect(try await connection.startPlan(ChiefSamples.proposedPlanID).state == .running)
    // "Yes, go on" to the plan that Chief changed after the yes.
    #expect(try await connection.startPlan(ChiefSamples.changedPlanID).state == .running)
    #expect(try await connection.stopPlan(ChiefSamples.planID).state == .stopped)
    await phoneEventually("what the five commands changed") {
        let chief = model.hosts.first?.work.chief
        return chief?.drafts.isEmpty == true && chief?.items.count == 2 && chief?.plans.map(\.state) == [.running, .running]
            && chief?.plans.contains(where: PlanWords.waitsForYes) == false
    }
    chief = try #require(model.hosts.first).work.chief
    #expect(chief.plans.map(\.planID) == [ChiefSamples.proposedPlanID, ChiefSamples.changedPlanID] && chief.count == 2)
    // No event was a gap: the host stream never started again.
    #expect(model.hosts.first?.catchingUp == false)
    await model.stop()
}
#endif
