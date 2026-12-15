import BastionKit
import Foundation

extension BNStartBuild {
    func hasSource(_ ask: BNAsk) -> Bool {
        !ask.sourceID.isEmpty && ((ask.door == "idea" && ask.sourceID.utf8.elementsEqual(ideaID.utf8))
            || (ask.door == "x_post" && ask.sourceID.utf8.elementsEqual(xPostID.utf8)))
    }

    func matchesRetry(_ ask: BNAsk) -> Bool {
        ask.askID.utf8.elementsEqual(askID.utf8) && hasSource(ask) && ask.projectID.utf8.elementsEqual(projectID.utf8)
            && (agent.isEmpty || ask.agent.utf8.elementsEqual(agent.utf8))
    }
}

/// A failed ask is immutable. Its new workspace is a separate ask, even
/// when the first build got far enough to leave files on the host.
struct AskRetryDraft: Identifiable, Sendable {
    let owner: Int
    let version: Int
    let machine: PhoneMachineLink.ID?
    let failed: BNAsk
    let source: BuildItSource
    let choices: BuildItChoices
    private let projects: [BNProject]
    private let agents: [BNAgent]
    var id: String { failed.askID }

    init?(_ ask: BNAsk, owner: Int, choices: BuildItChoices, version: Int = 0, machine: PhoneMachineLink.ID? = nil,
          work: WorkState = WorkState()) {
        guard ask.state == "failed", !ask.askID.isEmpty, !ask.sourceID.isEmpty else { return nil }
        self.owner = owner
        self.version = version
        self.machine = machine
        projects = work.projects
        agents = work.agents
        failed = ask
        switch ask.door {
        case "idea":
            source = .idea(id: ask.sourceID, title: ask.sourceTitle)
        case "x_post":
            // A filtered or paginated feed need not contain the saved post.
            let parts = ask.sourceTitle.split(separator: ":", maxSplits: 1)
            let handle = parts.first?.drop(while: { $0 == "@" }) ?? ""
            let text = parts.count == 2 ? parts[1].trimmingCharacters(in: .whitespaces) : ask.sourceTitle
            source = .post(id: ask.sourceID, name: "Post on X", username: String(handle), verified: false, line: text, avatar: nil)
        default: return nil
        }
        // A missing choice stays unselected until the owner picks another.
        var picked = choices
        picked.project = ask.projectID
        picked.agent = ask.agent.isEmpty ? choices.agents.first?.id ?? "" : ask.agent
        self.choices = picked
    }

    // The menu hides duplicate agents and non-git projects. Check the original rows too.
    func accepts(_ start: BNStartBuild, in work: WorkState) -> Bool {
        guard BuildItSheet.canStart(choices, project: start.projectID, agent: start.agent) else { return false }
        let before = projects.filter { $0.projectID == start.projectID }
        let now = work.projects.filter { $0.projectID == start.projectID }
        guard before.count == 1, now.count == 1, let project = before.first, let current = now.first,
              project.createdMs == current.createdMs, project.name.utf8.elementsEqual(current.name.utf8),
              project.organizationID.utf8.elementsEqual(current.organizationID.utf8),
              project.originURL.utf8.elementsEqual(current.originURL.utf8) else { return false }
        if start.agent.isEmpty { return agents.isEmpty && work.agents.isEmpty }
        let reviewed = agents.filter { $0.agentID == start.agent }
        let selected = work.agents.filter { $0.agentID == start.agent }
        guard reviewed.count == 1, selected == reviewed, let agent = reviewed.first, let currentAgent = selected.first else { return false }
        return agent.name.utf8.elementsEqual(currentAgent.name.utf8)
    }
}

enum AskRetryState: Equatable, Sendable {
    case sending
    case sent
    case problem(String)
    case unconfirmed(BNStartBuild, String)

    var canReview: Bool {
        if case .problem = self { return true }
        return false
    }

    var actionTitle: String {
        switch self {
        case .unconfirmed: "Resend same request"
        case .problem: "Try again"
        case .sending, .sent: ""
        }
    }

    var feedback: String {
        switch self {
        case .sending: "Sending…"
        case .sent: "Retried. See the new ask above."
        case .problem(let reason): reason
        case .unconfirmed(_, let reason): "Start unconfirmed. \(reason)"
        }
    }
}
