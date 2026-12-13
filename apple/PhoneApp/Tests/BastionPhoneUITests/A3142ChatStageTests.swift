import BastionKit
import SwiftUI
import Testing

@testable import BastionPhoneUI

@MainActor private func stageHost(_ id: String, _ stage: BNWorkspaceStage) -> PhoneHost {
    var host = NeedsYouChiefSample.host
    let values = ChatValues.sample
    let snapshot = phoneSnapshot(workspace: values.workspace.id, chat: values.chatID)
    host.record.id = id
    host.work.chief = ChiefState()
    host.work.projects = snapshot.projects
    host.work.projects[0].kind = .git
    host.work.workspaces = snapshot.workspaces
    host.work.chats = snapshot.chats
    host.work.progress[values.workspace.id] = .with {
        $0.workspaceID = values.workspace.id
        $0.stage = stage
    }
    return host
}

@MainActor @Test func a3142_onlySupportedStagesOnTheRightMacAndChat() {
    var values = ChatValues.sample
    values.workspace.name = "Merged"
    values.workspace.detail = "Ready to merge"
    let key = PhoneGitKey(recordID: "home", workspaceID: values.workspace.id)
    let other = stageHost("other", .merged)
    var host = stageHost("home", .building)
    func chip() -> PhoneStageChip? { PhoneRoot.chatStage(on: [other, host], key, values: values) }
    let stages: [(BNWorkspaceStage, String)] = [
        (.readyForPr, "Ready for PR"), (.inReview, "In review"), (.readyToMerge, "Ready to merge"), (.merged, "Merged"),
    ]
    for (stage, label) in stages {
        host.work.progress[key.workspaceID]?.stage = stage
        #expect(chip()?.word == label)
        #expect(chip()?.tone == (stage == .readyToMerge ? .ready : .plain))
    }
    for stage in [BNWorkspaceStage.unspecified, .building, .idea, .closed, .UNRECOGNIZED(123)] {
        host.work.progress[key.workspaceID]?.stage = stage
        #expect(chip() == nil)
    }
    host.work.progress[key.workspaceID]?.stage = .inReview
    values.chatID = "another-chat"
    #expect(chip() == nil)
    values = .sample
    host.work.chats[0].workspaceID = "another-workspace"
    #expect(chip() == nil)
    host.work.chats[0].workspaceID = key.workspaceID
    host.work.progress[key.workspaceID]?.workspaceID = "another-workspace"
    #expect(chip() == nil)
    host.work.progress[key.workspaceID] = nil
    #expect(chip() == nil)
    #expect(PhoneRoot.chatStage(on: [other], key, values: values) == nil)
}

@MainActor @Test func a3142_noStaleStageWhileDisconnectedOrCatchingUpOrInChief() {
    var values = ChatValues.sample
    let key = PhoneGitKey(recordID: "home", workspaceID: values.workspace.id)
    var host = stageHost("home", .readyToMerge)
    func chip() -> PhoneStageChip? { PhoneRoot.chatStage(on: [host], key, values: values) }
    #expect(chip() != nil)
    values.connected = false
    #expect(chip() == nil)
    values.connected = true
    values.catchingUp = true
    #expect(chip() == nil)
    values.catchingUp = false
    values.thread = true
    #expect(chip() == nil)
    values.thread = false
    host.state = .disconnected
    #expect(chip() == nil)
    host.state = .ready
    host.catchingUp = true
    #expect(chip() == nil)
    host.catchingUp = false
    host.row = .unreachable
    #expect(chip() == nil)
    host.row = nil
    host.work.projects[0].chief = true
    #expect(chip() == nil)
    host.work.projects[0].chief = false
    host.work.workspaces[0].state = .moved
    #expect(chip() == nil)
}

@MainActor @Test func a3142_liveFactsCanVetoButNeverCreateReadiness() {
    let values = ChatValues.sample
    let key = PhoneGitKey(recordID: "home", workspaceID: values.workspace.id)
    var host = stageHost("home", .building)
    var git = PhoneShipSample.git(ahead: 1, pullRequest: PhoneShipSample.pullRequest(1, checks: []))
    func chip() -> PhoneStageChip? { PhoneRoot.chatStage(on: [host], key, values: values, git: git) }
    #expect(chip() == nil, "a branch without checks does not imply readiness")
    host.work.progress[key.workspaceID]?.stage = .readyForPr
    #expect(chip() == nil, "an open request contradicts Ready for PR")
    host.work.progress[key.workspaceID]?.stage = .readyToMerge
    #expect(chip()?.word == "Ready to merge")
    git.pullRequest.checksPending = 1
    #expect(chip() == nil)
    git.pullRequest.checksPending = 0
    git.pullRequest.reviewDecision = "CHANGES_REQUESTED"
    #expect(chip() == nil)
    git.pullRequest.reviewDecision = ""
    host.work.progress[key.workspaceID]?.left = [.with { $0.id = "ci"; $0.state = .notDone }]
    #expect(chip() == nil)
    host.work.progress[key.workspaceID]?.left = [.with { $0.id = "merge"; $0.state = .done }]
    #expect(chip() == nil)
    host.work.progress[key.workspaceID]?.left = []
    host.work.progress[key.workspaceID]?.stage = .inReview
    #expect(chip()?.word == "In review")
    git.pullRequest.state = .merged
    #expect(chip() == nil)
    host.work.progress[key.workspaceID]?.stage = .merged
    #expect(chip()?.word == "Merged")
    git.branch = "another-branch"
    #expect(chip() == nil)
}

@MainActor @Test func a3142_headerKeepsTheTitleLevelAndAccessibleStageAtNarrowAndWideWidths() throws {
    var head = ChatHead(
        workspace: ChatValues.sample.workspace, tabs: ChatValues.sample.tabs, onBack: {}, onTerminal: {}, onTitle: {}, onCompose: {},
        level: .chiefSteers, stage: .init(word: "Ready to merge", tone: .ready))
    head.workspace.name = "Timeline"
    let selected = head.tabs.first(where: \.selected)
    let tab = try #require(selected)
    #expect(head.spokenTitle == "Timeline, Ready to merge, \(tab.title), \(tab.state.spoken)")
    func height(at width: CGFloat, size: DynamicTypeSize) throws -> Int {
        let renderer = ImageRenderer(content: head.dynamicTypeSize(size))
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        let image = try #require(renderer.cgImage)
        #expect(image.width <= Int(width))
        return image.height
    }
    let wide = try height(at: 620, size: .large)
    let narrow = try height(at: 320, size: .large)
    let larger = try height(at: 320, size: PhoneTheme.largestTextSize)
    #expect(wide == Int(PhoneTheme.ChatsSheet.headHeight))
    #expect(narrow > wide && larger > narrow)
    head.thread = true
    #expect(head.spokenTitle == "Chief, \(tab.title), \(tab.state.spoken)")
}
