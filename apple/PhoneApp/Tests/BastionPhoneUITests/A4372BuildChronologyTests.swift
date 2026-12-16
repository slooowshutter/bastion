import BastionKit
import Foundation
import Testing
@testable import BastionPhoneUI

@Test(arguments: [0.00025, 0.00075])
func a4372_buildWithinOneMillisecondKeepsTheAskBeforeItsDestination(_ fraction: Double) async throws {
    let instant = Date(timeIntervalSince1970: 1_800_000_000 + fraction)
    let world = FixtureWorld(now: instant)
    let snapshot = await world.hostState().snapshot
    let project = try #require(snapshot.projects.first { $0.kind == .git && !$0.chief })
    let ideas = await world.listIdeas()
    let idea = try #require(ideas.first)
    var start = BNStartBuild()
    start.askID = BastionID.make()
    start.projectID = project.projectID
    start.ideaID = idea.ideaID
    start.agent = "claude"
    let ask = try await world.startBuild(start, now: instant).get()
    let work = await world.createWorkspace(in: ask.projectID, now: instant, forBuild: true)
    let space = try #require(work?.workspace)
    let made = await world.createChat(in: space.workspaceID, agent: ask.agent, now: instant, forBuild: true)
    let chat = try #require(made?.chat)
    #expect(ask.createdMs > 0)
    #expect(UInt64(exactly: ask.createdMs) == space.createdMs)
    #expect(space.createdMs == chat.createdMs)
    let replay = try await world.startBuild(start, now: instant.addingTimeInterval(1)).get()
    #expect(replay == ask)
}
