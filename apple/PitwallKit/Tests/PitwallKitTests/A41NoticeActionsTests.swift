import Foundation
import Testing

@testable import PitwallKit

// Acceptance tests of card A41: the buttons under the notice of a blocked
// chat, the line above the login terminal, and the texts of a checkpoint
// that cannot be restored as it is. The rules are in the doc comments of
// `Chat/NoticeActions.swift`. CONTRACTS-5.md 18.5 and 18.6.

private let codex = NoticeContext(agentID: "codex", agentName: "Codex", hostName: "Home Mac", processLives: false)

private func buttons(_ notice: PWNotice, _ context: NoticeContext = codex) -> [NoticeButton] {
    NoticeActions.buttons(action: notice.action, subject: notice.subject, text: notice.text, context: context)
}

private func titles(_ notice: PWNotice, _ context: NoticeContext = codex) -> [String] {
    buttons(notice, context).map(\.title)
}

private func agent(_ id: String) -> PWAgent {
    AgentSamples.agents.first { $0.agentID == id } ?? PWAgent()
}

@Test func a41_eachActionHasItsButtons() {
    let notices = AgentSamples.notices
    #expect(buttons(notices[0]) == [
        NoticeButton(title: "Copy the install command", action: .copyInstall("npm install -g @openai/codex")),
        NoticeButton(title: "Open a terminal on Home Mac", action: .openAgentTerminal),
        NoticeButton(title: "Check again", action: .checkAgain),
    ])
    // An agent that the owner added has no install command.
    #expect(titles(notices[0], NoticeContext(agentID: "gemini", agentName: "Gemini CLI", hostName: "Home Mac")) == ["Open a terminal on Home Mac", "Check again"])
    #expect(buttons(notices[1]) == [NoticeButton(title: "Log in…", action: .logIn)])
    #expect(buttons(notices[2]) == [NoticeButton(title: "Start a new session", action: .startNewSession)])
    #expect(buttons(notices[3]) == [NoticeButton(title: "Choose a model", action: .chooseModel)])
    #expect(buttons(notices[4]) == [NoticeButton(title: "Manage agents…", action: .manageAgents)])
    #expect(buttons(notices[5]) == [NoticeButton(title: "Manage agents…", action: .manageAgents), NoticeButton(title: "Check again", action: .checkAgain)])
    #expect(buttons(notices[6]) == [NoticeButton(title: "Open the file", action: .openFile(".codex/config.toml")), NoticeButton(title: "Start anyway", action: .startAnyway)])
    #expect(buttons(notices[7]) == [NoticeButton(title: "Show the folder", action: .showFolder(".opencode/")), NoticeButton(title: "Start anyway", action: .startAnyway)])
    #expect(buttons(notices[8]) == [NoticeButton(title: "Open a terminal there", action: .openTerminalThere), NoticeButton(title: "Retry", action: .retry)])
    #expect(buttons(notices[9]) == [NoticeButton(title: "Remove it", action: .removeNestedRepo("vendor/scorer")), NoticeButton(title: "Keep it", action: .keepNestedRepo)])
    #expect(buttons(notices[10]) == [NoticeButton(title: "Retry", action: .retry)])
    #expect(buttons(notices[11]) == [NoticeButton(title: "Retry", action: .retry)])
    var live = codex
    live.processLives = true
    #expect(buttons(notices[11], live) == [NoticeButton(title: "Retry", action: .stopThenRetry)], "the hub did not start in a process that lives")
    #expect(buttons(notices[10], live) == [NoticeButton(title: "Retry", action: .retry)])
    #expect(buttons(notices[12]) == [NoticeButton(title: "Open a terminal there", action: .openTerminalThere), NoticeButton(title: "Retry", action: .retry)])

    // A project_config with no subject, an action of a newer engine, and no action.
    #expect(NoticeActions.buttons(action: "project_config", subject: "", text: "", context: codex).map(\.action) == [.openTerminalThere, .startAnyway])
    #expect(NoticeActions.buttons(action: "update_agent", subject: "", text: "", context: codex) == [NoticeButton(title: "Retry", action: .retry)])
    #expect(NoticeActions.buttons(action: "", subject: "", text: "Now on account b", context: codex).isEmpty)
}

@Test func a41_noErrorNoticeOfTheFixturesIsWithoutAButton() {
    var notices = AgentSamples.notices
    for state in [ChatSamples.reference(), ChatSamples.streaming(), AgentSamples.codexState(), AgentSamples.openCodeState()] {
        for entry in state.entries {
            if case .notice(let notice) = entry.body { notices.append(notice) }
        }
    }
    let errors = notices.filter { $0.level == .error }
    #expect(errors.count >= 11)
    for notice in errors {
        #expect(!notice.action.isEmpty, "a notice of the level error has an action: \(notice.text)")
        #expect(!buttons(notice).isEmpty, "a notice with no button: \(notice.text)")
    }
}

@Test func a41_theLineAboveTheLoginTerminal() {
    #expect(NoticeActions.loginLine(agent: agent("codex"), status: AgentSamples.statuses["codex"]) == "Follow the login of Codex below, then close this tab.")
    #expect(NoticeActions.loginLine(agent: agent("opencode"), status: nil) == "Follow the login of OpenCode below, then close this tab.")
    #expect(NoticeActions.loginLine(agent: agent("claude"), status: nil) == "Run `claude` here and log in, then close this tab.")
    #expect(NoticeActions.loginLine(agent: agent("codex-local"), status: nil)
        == "Set up the provider local in the config of Codex, and its key as Codex asks for it. Then press Retry.")
    #expect(NoticeActions.loginLine(agent: agent("gemini"), status: AgentSamples.statuses["gemini"]) == "Run gemini and choose Login with Google.")
    #expect(NoticeActions.loginLine(agent: agent("gemini"), status: nil) == "Log in with the agent's own command, then close this tab.")
    var nameless = agent("codex")
    nameless.name = ""
    #expect(NoticeActions.loginLine(agent: nameless, status: nil) == "Follow the login of codex below, then close this tab.")
}

@Test func a41_aCheckpointThatCannotBeRestoredAsItIs() {
    #expect(NoticeActions.checkpointProblem(fromMessage: "Checkpoint 7 is gone from the repository. Choose another checkpoint.") == .gone(n: 7))
    #expect(NoticeActions.checkpointProblem(fromMessage: "Checkpoint 12 is damaged in the repository. Choose another checkpoint.") == .damaged(n: 12))
    #expect(NoticeActions.checkpointProblem(fromMessage: "A check of a checkpoint runs for this workspace.") == nil)
    #expect(NoticeActions.checkpointProblem(fromMessage: "Checkpoint x is gone from the repository.") == nil)
    #expect(NoticeActions.checkpointProblem(fromMessage: "Checkpoint 99999999999 is gone from the repository.") == nil, "more than a UInt32")

    #expect(NoticeActions.checkNeededText(n: 4, estimatedMs: AgentSamples.checkNeeded.estimatedMs) == "Checking checkpoint 4 takes about 2 minutes.")
    #expect(NoticeActions.checkNeededText(n: 4, estimatedMs: 1) == "Checking checkpoint 4 takes about 1 second.")
    #expect(NoticeActions.checkNeededText(n: 4, estimatedMs: 21_500) == "Checking checkpoint 4 takes about 22 seconds.")
    #expect(NoticeActions.checkNeededText(n: 4, estimatedMs: 60_000) == "Checking checkpoint 4 takes about 1 minute.")
    #expect(NoticeActions.checkNeededText(n: 4, estimatedMs: 3_600_000) == "Checking checkpoint 4 takes about 1 hour.")
    #expect(NoticeActions.checkNeededText(n: 4, estimatedMs: 3_600_001) == "Checking checkpoint 4 takes about 2 hours.")
    #expect(NoticeActions.checkNeededText(n: 4, estimatedMs: 0) == "Checking checkpoint 4 takes a long time.")
}

@Test func a41_theTextsOfStartAnyway() {
    #expect(NoticeActions.projectConfigSentence(agentName: "Codex") == "Codex will run the commands of these files outside the sandbox, with no question. The files can name programs of this workspace, and the agent can change those programs. So Start anyway trusts the code of this workspace from now on, until one of these files changes.")
    #expect(NoticeActions.tooLargeText(agentName: "OpenCode") == "The config of OpenCode in this workspace is too large to show. Make it smaller on the host, then press Retry.")
    #expect(NoticeActions.newSessionConfirmation == "The agent will not remember this chat.")
}
