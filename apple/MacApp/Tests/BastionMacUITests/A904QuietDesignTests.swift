import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

// The quiet design (Style/Quiet.swift). A test never turns it on: these check what its panel of a workspace
// reads, which does not depend on the switch.

private func chat(_ state: BNSessionState) -> BNChat {
    var chat = BNChat()
    chat.state = state
    return chat
}

@Test func a904_quietLeavesEveryThemeAloneWhileItIsOff() {
    #expect(!Quiet.on)
    let settings = StyleSettings()
    #expect(Quiet.look(of: settings) == settings.look)
}

@MainActor
@Test func a904_quietPanelSaysTheStateOfTheWorkspaceInOneSentence() {
    #expect(WorkspaceOverview.lead(chats: [], waiting: 0) == "No chat yet")
    #expect(WorkspaceOverview.lead(chats: [chat(.idle)], waiting: 0) == "Nothing is running")
    #expect(WorkspaceOverview.lead(chats: [chat(.running)], waiting: 0) == "The agent is working")
    #expect(WorkspaceOverview.lead(chats: [chat(.running), chat(.starting), chat(.idle)], waiting: 0) == "2 agents are working")
    #expect(WorkspaceOverview.lead(chats: [chat(.limitWait)], waiting: 0) == "Waiting for the limit to start again")
    // What waits for the owner comes before what works.
    #expect(WorkspaceOverview.lead(chats: [chat(.running)], waiting: 1) == "1 decision waits for you")
    #expect(WorkspaceOverview.lead(chats: [chat(.running)], waiting: 3) == "3 decisions wait for you")
}

@MainActor
@Test func a904_quietPanelRowsComeFromTheStatusBarAndAlwaysOpenTheTools() {
    let none = WorkspaceOverview.lines(of: [])
    #expect(none.map(\.id) == ["changes", "files", "checks"])
    #expect(none.allSatisfy { $0.value.isEmpty && $0.diff == nil })

    let items = [
        StatusBarItem(.usage, text: "21%", tooltip: ""),
        StatusBarItem(.reset, text: "4:10 AM", tooltip: ""),
        StatusBarItem(.changes, text: "+32 −4", tooltip: ""),
        StatusBarItem(.checks, text: "3 of 4", tooltip: ""),
        StatusBarItem(.branch, text: "bern/tie", tooltip: ""),
        StatusBarItem(.servers, text: "2 running", tooltip: ""),
        // Empty: it has nothing to say, and gets no row.
        StatusBarItem(.fable, text: "", tooltip: ""),
    ]
    let lines = WorkspaceOverview.lines(of: items)
    #expect(lines.map(\.id) == ["usage", "changes", "files", "checks", "branch", "servers"])
    #expect(lines.map(\.name) == ["Limit", "Changes", "Files", "Checks", "Branch", "Running"])
    #expect(lines[0].value == "21%, resets at 4:10 AM")
    #expect(lines[1].diff == WorkspaceOverview.Diff(added: 32, removed: 4) && lines[1].value.isEmpty)
    #expect(lines[3].value == "3 of 4")
    #expect(lines[4].value == "bern/tie")
    // Each of the three tools is a drawer of the review.
    #expect(["changes", "files", "checks"].allSatisfy { DrawerKind(rawValue: $0) != nil })
}

@MainActor
@Test func a904_quietPanelOffersTheAnswersOfTheChatsOwnCard() {
    var request = BNApprovalRequested()
    request.requestID = "r1"
    request.toolName = "Bash"
    request.inputJson = #"{"command":"npm run dev"}"#
    var record = BNChat()
    record.chatID = "c1"
    record.workspaceID = "w1"
    let decision = WorkspaceOverview.decision(ChatApproval(itemID: "i1", request: request), chat: "Tie-break", record: record, host: "h1")
    #expect(decision.requestID == "r1" && decision.chatID == "c1" && decision.workspaceID == "w1" && decision.hostID == "h1")
    #expect(decision.chat == "Tie-break")
    #expect(decision.box == "$ npm run dev")
    // The same answers, in the same order, as the card in the chat.
    let offered = ChatController.offeredAnswers(request)
    #expect(decision.answers.map(\.answer) == offered.map(\.answer))
    #expect(decision.answers.map(\.isOn) == offered.map(\.isOn))
    #expect(decision.answers.first?.title == "Allow" && decision.answers.last?.title == "Deny")

    // An input that the host cut: nothing that allows is on.
    request.inputCut = true
    let cut = WorkspaceOverview.decision(ChatApproval(itemID: "i1", request: request), chat: "Tie-break", record: record, host: "h1")
    #expect(cut.answers.filter(\.allows).allSatisfy { !$0.isOn })
    #expect(cut.answers.contains { !$0.allows && $0.isOn })
}

@MainActor
@Test func a904_quietPanelNamesEachDecision() {
    #expect(WorkspaceOverview.title(of: .decision(.allowOnce), buttons: [], engine: false) == "Allow")
    #expect(WorkspaceOverview.title(of: .decision(.allowOnce), buttons: [], engine: true) == "Allow once")
    #expect(WorkspaceOverview.title(of: .decision(.allowAlways), buttons: [], engine: true) == "Always")
    #expect(WorkspaceOverview.title(of: .decision(.deny), buttons: [], engine: false) == "Deny")
    #expect(WorkspaceOverview.title(of: .decision(.denyAndStop), buttons: [], engine: false) == "Deny and stop")
    let button = ApprovalButton(id: "yes", title: "Yes, run it", style: .allow, answer: .choice(id: "yes", kind: .allowOnce))
    #expect(WorkspaceOverview.title(of: button.answer, buttons: [button], engine: false) == "Yes, run it")
}

@MainActor
@Test func a904_quietPanelSummaryIsTheLastWordsOfTheAgentAsPlainText() {
    func entry(_ id: String, _ kind: BNItemKind, _ text: String) -> ChatEntry {
        var item = BNItem()
        item.itemID = id
        item.kind = kind
        item.text = text
        return ChatEntry(id: id, turnID: "t", tsMs: 0, body: .item(item))
    }
    var state = ChatState()
    #expect(WorkspaceOverview.lastWords(state) == nil)
    state.entries = [
        entry("a", .assistantText, "First answer."),
        entry("b", .assistantText, "Fixed `rank` in **score.ts**."),
        entry("c", .reasoning, "A thought that is not shown."),
        entry("d", .assistantText, "  \n"),
    ]
    #expect(WorkspaceOverview.lastWords(state) == "Fixed rank in score.ts.")
}
