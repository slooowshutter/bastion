import Foundation
import Testing
@testable import BastionKit

private func waitingWork70(_ times: [UInt64]) -> WorkState {
    var work = WorkState()
    let owner = organization91()
    work.organizations = [owner]
    let project = BNProject.with { $0.projectID = BastionID.make(); $0.organizationID = owner.organizationID }
    work.projects = [project]
    let space = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = project.projectID
        $0.name = "Hidden workspace"
        $0.state = .ready
    }
    work.workspaces = [space]
    work.chats = times.enumerated().map { index, time in
        .with {
            $0.chatID = BastionID.make()
            $0.workspaceID = space.workspaceID
            $0.title = "Private thread \(index)"
            $0.account = owner.accounts[0].name
            $0.state = .limitWait
            $0.lastSeq = 10
            $0.continuesAtMs = time
        }
    }
    return work
}

@Test func a3970_describesTheTwoResumptionPathsForAnActualScheduleWithoutNamingChats() throws {
    let work = waitingWork70([120_000])
    let rows = try #require(UsageWait.list(in: work))
    let copy = try #require(UsageWait.restartExplanation(rows))
    #expect(copy.contains("available account"))
    #expect(copy.contains("original prompt"))
    #expect(copy.contains("“Continue.”"))
    #expect(!copy.contains("one at a time"))
    #expect(!copy.contains("Private thread"))
    #expect(!copy.contains("Hidden workspace"))
    #expect(UsageWait.list(in: work) == rows)
}

@Test func a3970_sameResetExplainsStaggeredRestartsWithoutPromisingAnOrder() throws {
    var work = waitingWork70([120_000, 120_000, 180_000])
    let rows = try #require(UsageWait.list(in: work))
    #expect(UsageWait.restartExplanation(rows)?.contains("one at a time") == true)
    work.chats[0].continueAtReset = "off"
    let different = try #require(UsageWait.list(in: work))
    let copy = try #require(UsageWait.restartExplanation(different))
    #expect(!copy.contains("one at a time"))
}

@Test func a3970_neverPromisesAnAutomaticRestartForAnUnusableOrStoppedWait() throws {
    #expect(UsageWait.restartExplanation([]) == nil)
    var work = waitingWork70([0, 0])
    work.chats[1].resetsAtMs = 60_000
    for scenario in 0...5 {
        var current = work
        if scenario != 0 { current.chats[0].continuesAtMs = 120_000 }
        switch scenario {
        case 1: current.chats[0].continueAtReset = "off"
        case 2: current.chats[0].retry = BNApiRetry()
        case 3: current.chats[1].title = " private THREAD 0 "
        case 4: current.chats[0].pendingApprovals = 1
        case 5: current.chats[0].continuesAtMs = .max
        default: break
        }
        let rows = try #require(UsageWait.list(in: current))
        #expect(UsageWait.restartExplanation(rows) == nil, "Scenario \(scenario)")
    }
}
