import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A3000: the hooks of the Mac app that the screen cards of
// part 30 fill (CONTRACTS-30.md 10.1 point 4), and the fixture's Chief, which
// answers the nine commands of 2.3 from `ChiefSamples`.

@MainActor
private func a3000Window() throws -> DockWindowController {
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    window.attachDashboardSample()
    return window
}

/// The fixture's Home Mac, as the window's work gives it.
@MainActor
private func a3000Home(_ window: DockWindowController) throws -> WorkState {
    try #require(window.work?.hosts().first { $0.chip.id == Fixture.workHostID }).work
}

/// One command to the fixture's Home Mac through the window, answered at once.
@MainActor
private func a3000Send(_ window: DockWindowController, _ command: BNCommand.OneOf_Body) -> DashboardCommands.Answer? {
    var answer: DashboardCommands.Answer?
    window.sendChief(command, toHost: Fixture.workHostID) { answer = $0 }
    return answer
}

// MARK: - The page "Plans"

@MainActor @Test func a3000_plansIsAPageAfterEveryOtherAndAStubUntilItsCard() throws {
    #expect(DashboardPageID(rawValue: "plans") == .plans)
    #expect(DashboardPage.of(.plans).id == .plans && DashboardPage.plans.title == "Plans")
    // The pages before part 30 keep their lists; Plans comes after them, in the list that the app shows.
    #expect(!DashboardPage.listed.contains { $0.id == .plans })
    #expect(DashboardPage.shown.map(\.id) == DashboardPage.listed.map(\.id) + [.plans])
    #expect(Set(DashboardPage.shown.map(\.id)) == Set(DashboardPageID.allCases))
    // A stub until its card. Card A3004 built it: no words of a page being built any more.
    #expect(DashboardPage.plans.isBuilt)
    #expect(DashboardPage.plans.building == nil)

    // The page list, the command bar and `--dashboard plans` open it.
    let window = try a3000Window()
    let dashboard = try #require(window.dashboard)
    #expect(window.palette.commands().contains { $0.title == "Dashboard: Plans" })
    window.openDashboard(page: .plans)
    #expect(dashboard.model.page == .plans)
    window.showDashboardSample("plans")
    #expect(dashboard.model.page == .plans)
    // Drawn: the stub's line, not an empty tab.
    window.window?.setContentSize(NSSize(width: 1100, height: 700))
    dashboard.view.layoutSubtreeIfNeeded()
    let png = try Snapshotter.png(of: dashboard.view, size: dashboard.view.bounds.size)
    #expect(inkShare(of: png, background: dashboard.model.look.tokens.work.color()) > 0.002)
}

// MARK: - The two selectors

@MainActor @Test func a3000_theSenderOfShowPlanNamesItsPlan() {
    #expect(ChiefAsk.planID(of: ChiefPlanSender(planID: "plan-1")) == "plan-1")
    let item = NSMenuItem(title: "Open", action: nil, keyEquivalent: "")
    item.representedObject = "plan-2"
    #expect(ChiefAsk.planID(of: item) == "plan-2")
    let button = NSButton(title: "Open", target: nil, action: nil)
    button.cell?.representedObject = "plan-3"
    #expect(ChiefAsk.planID(of: button) == "plan-3")
    #expect(ChiefAsk.planID(of: "plan-4") == "plan-4")
    // A sender that names none: the page shows as it is.
    #expect(ChiefAsk.planID(of: nil) == nil && ChiefAsk.planID(of: "") == nil && ChiefAsk.planID(of: NSView()) == nil)
    #expect(ChiefAsk.planID(of: ChiefPlanSender(planID: "")) == nil)
    item.representedObject = 7
    #expect(ChiefAsk.planID(of: item) == nil)
}

@MainActor @Test func a3000_theWindowAnswersShowChiefAndShowPlan() throws {
    let window = try a3000Window()
    let dashboard = try #require(window.dashboard)
    let root = try #require(window.window?.contentView)
    #expect(!window.chief.isOn, "the app opens on the workspace")
    #expect(root.responds(to: #selector(ChiefActions.showChief(_:))) == false, "the window answers, not its views")

    // A view asks through the responder chain: Chief's place shows its stub, over the dock.
    ChiefAsk.showChief(from: window.dock)
    #expect(window.chief.isOn)
    let stage = try #require(root.subviews.first { $0.identifier?.rawValue == ChiefPlaceID.stage })
    root.layoutSubtreeIfNeeded()
    #expect(stage.frame.width > 200 && stage.frame.height > 200)
    #expect(ChiefStub.title("A3001") == "Chief (card A3001)" && ChiefStub.title("A3002") == "Chief (card A3002)")
    // Again brings it forward: one place, not two.
    ChiefAsk.showChief(from: window.dock)
    #expect(root.subviews.filter { $0.identifier?.rawValue == ChiefPlaceID.stage }.count == 1)
    // Drawn: the two stubs, of the place and of the strip.
    let png = try Snapshotter.png(of: stage, size: stage.bounds.size)
    #expect(inkShare(of: png, background: Theme.style.work.color()) > 0.001)

    // The owner picks a workspace: the place goes, as Home does.
    root.tryToPerform(#selector(HomeActions.leaveHome(_:)), with: nil)
    #expect(!window.chief.isOn && !root.subviews.contains { $0.identifier?.rawValue == ChiefPlaceID.stage })

    // Home takes the room of the place, and the place the room of Home.
    ChiefAsk.showChief(from: window.dock)
    root.tryToPerform(#selector(HomeActions.showHome(_:)), with: nil)
    #expect(window.home.isOn && !window.chief.isOn)
    ChiefAsk.showChief(from: window.dock)
    #expect(window.chief.isOn && !window.home.isOn)

    // A plan asked: the page "Plans" comes forward and the place goes.
    ChiefAsk.showPlan(ChiefSamples.planID, from: window.dock)
    #expect(dashboard.model.page == .plans && !window.chief.isOn)
    // With Home on, the page shows in Home.
    root.tryToPerform(#selector(HomeActions.showHome(_:)), with: nil)
    #expect(dashboard.model.page == .overview)
    ChiefAsk.showPlan(ChiefSamples.planID, from: window.dock)
    #expect(window.home.isOn && dashboard.model.page == .plans)
    window.home.leave()
}

// MARK: - The fixture's Chief

@MainActor @Test func a3000_theFixtureKnowsNoChiefUntilItsSampleIsAttached() throws {
    let window = try a3000Window()
    let sample = try #require(window.chiefSample)
    #expect(!sample.isOn)
    // As before part 30: no Chief on any host, and no answer of the sample.
    #expect(window.work?.hosts().allSatisfy { $0.work.chief == ChiefState() && $0.work.chiefProject == nil } == true)
    #expect(sample.answer(.openChief(BNOpenChief()), onHost: Fixture.workHostID) == nil)
    let before = try a3000Home(window)

    window.attachChiefSample()
    window.attachChiefSample()
    #expect(sample.isOn)
    let home = try a3000Home(window)
    // The sample of a host with no home yet: its actions, its items and its plans.
    #expect(home.chief == ChiefSamples.state(opened: false))
    #expect(home.chief.home == nil && home.chief.actions.count == 2 && home.chief.failed.count == 1)
    #expect(home.chief.items.count == 3)
    #expect(home.chief.plans.map(\.planID) == [ChiefSamples.proposedPlanID, ChiefSamples.planID, ChiefSamples.changedPlanID])
    // Nothing else of the fixture changed, and the other Mac knows no Chief.
    var rest = home
    rest.chief = ChiefState()
    #expect(rest == before)
    #expect(window.work?.hosts().filter { $0.chip.id != Fixture.workHostID }.allSatisfy { $0.work.chief == ChiefState() } == true)
    // The chats of the window read the same hosts.
    #expect(window.chat?.hosts().first { $0.chip.id == Fixture.workHostID }?.work.chief == home.chief)
}

@MainActor @Test func a3000_theFixtureAnswersTheNineCommandsAndShowsWhatTheyChange() throws {
    let window = try a3000Window()
    window.attachChiefSample()

    // 240 open_chief: Chief's project, its workspace and its two threads are on the host.
    guard case .success(.chief(let made))? = a3000Send(window, .openChief(BNOpenChief())) else {
        Issue.record("open_chief was not answered")
        return
    }
    #expect(made == ChiefSamples.home)
    var home = try a3000Home(window)
    #expect(home.chief.home == ChiefSamples.home && home.chiefProject?.name == "Chief")
    #expect(home.chiefThreads.map(\.chatID) == [ChiefSamples.threadID, ChiefSamples.planThreadID])
    #expect(home.projects.filter(\.chief).count == 1, "safe to repeat")

    // 241 set_workspace_level, on a workspace of the fixture.
    var level = BNSetWorkspaceLevel()
    level.workspaceID = Fixture.chatWorkspaceID
    level.level = .chiefDrafts
    guard case .success(.workspace(let drafted))? = a3000Send(window, .setWorkspaceLevel(level)) else {
        Issue.record("set_workspace_level was not answered")
        return
    }
    #expect(drafted.level == .chiefDrafts && !drafted.chiefThreadID.isEmpty)
    home = try a3000Home(window)
    #expect(home.level(ofWorkspace: Fixture.chatWorkspaceID) == .chiefDrafts)
    #expect(home.workspaces.filter { $0.workspaceID != Fixture.chatWorkspaceID && !home.isChiefWorkspace($0.workspaceID) }.allSatisfy { home.level(ofWorkspace: $0.workspaceID) == .youSteer })

    // 242 decide_chief_action: the undo of the held action.
    var undo = BNDecideChiefAction()
    undo.actionID = ChiefSamples.heldActionID
    undo.decision = .undo
    guard case .success(.chiefAction(let undone))? = a3000Send(window, .decideChiefAction(undo)) else {
        Issue.record("decide_chief_action was not answered")
        return
    }
    #expect(undone.state == .undone)
    #expect(try a3000Home(window).chief.actions.map(\.actionID) == [ChiefSamples.draftActionID])
    // A second click: the host's own words, as a failure.
    guard case .failure(let refused)? = a3000Send(window, .decideChiefAction(undo)) else {
        Issue.record("a second undo was taken")
        return
    }
    #expect(!refused.text.isEmpty)

    // 243 answer_chief_item.
    var answer = BNAnswerChiefItem()
    answer.itemID = ChiefSamples.questionItemID
    answer.choiceID = "eur"
    guard case .success(.chiefItem)? = a3000Send(window, .answerChiefItem(answer)) else {
        Issue.record("answer_chief_item was not answered")
        return
    }
    #expect(try a3000Home(window).chief.items.count == 2)

    // 244 to 248, through the commands of the Dashboard's pages, as the page "Plans" sends them.
    let dashboard = try #require(window.dashboard)
    let commands = try #require(DashboardCommands.of(dashboard.model))
    var answers: [DashboardCommands.Answer] = []
    var read = BNReadPlan()
    read.planID = ChiefSamples.planID
    var change = BNChangePlan()
    change.planID = ChiefSamples.proposedPlanID
    change.dropTaskID = "talks-task-3"
    var start = BNStartPlan()
    start.planID = ChiefSamples.proposedPlanID
    // "Yes, go on": the plan that Chief changed after the yes runs from the fixture's moment.
    var yes = BNStartPlan()
    yes.planID = ChiefSamples.changedPlanID
    var stop = BNStopPlan()
    stop.planID = ChiefSamples.planID
    for command in [
        BNCommand.OneOf_Body.readPlan(read), .listPlans(BNListPlans()), .changePlan(change), .startPlan(start), .startPlan(yes), .stopPlan(stop),
    ] {
        commands.send(Fixture.workHostID, command) { answers.append($0) }
    }
    try #require(answers.count == 6)
    guard case .success(.plan(let walk)) = answers[0], case .success(.plans(let list)) = answers[1], case .success(.plan(let shorter)) = answers[2],
        case .success(.plan(let started)) = answers[3], case .success(.plan(let goingOn)) = answers[4], case .success(.plan(let stopped)) = answers[5]
    else {
        Issue.record("a command of a plan was not answered: \(answers)")
        return
    }
    #expect(walk == ChiefSamples.plan() && list.plans.count == 3)
    #expect(shorter.lanes[2].state == .dropped && started.state == .running && stopped.state == .stopped)
    #expect(goingOn.startedMs == ChiefSamples.nowMs && !PlanWords.waitsForYes(goingOn))
    // The stopped plan left the open set; the two others run with the owner's yes.
    home = try a3000Home(window)
    #expect(home.chief.plans.map(\.planID) == [ChiefSamples.proposedPlanID, ChiefSamples.changedPlanID])
    #expect(home.chief.plans.allSatisfy { $0.state == .running && !PlanWords.waitsForYes($0) })

    // The other parts' commands still reach their own sample hosts, and the other Mac has no Chief.
    var asked: DashboardCommands.Answer?
    commands.send(Fixture.workHostID, .listAsks(BNListAsks())) { asked = $0 }
    guard case .success(.asks)? = asked else {
        Issue.record("list_asks was not answered")
        return
    }
    #expect(window.chiefSample?.answer(.listPlans(BNListPlans()), onHost: "this") == nil)
}
