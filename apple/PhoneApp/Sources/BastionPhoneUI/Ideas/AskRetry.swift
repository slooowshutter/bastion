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

/// The menus hide duplicate agents and non-Git projects. Check the original rows too.
struct BuildReview: Equatable, Sendable {
    private let projects: [BNProject]
    private let agents: [BNAgent]
    let machine: PhoneMachineLink.ID?

    init(_ work: WorkState, machine: PhoneMachineLink.ID?) {
        projects = work.projects
        agents = work.agents
        self.machine = machine
    }

    struct Destination: Equatable, Sendable {
        let machine: PhoneMachineLink.ID?
        fileprivate let project, name, organization, origin: Data
        fileprivate let created: UInt64
        fileprivate let launch: String?
    }

    func destination(project id: String, agent: String) -> Destination? {
        let matches = projects.filter { $0.projectID == id }
        guard !id.isEmpty, matches.count == 1, let project = matches.first,
              project.projectID.utf8.elementsEqual(id.utf8), project.kind == .git, !project.chief else { return nil }
        let launch: String?
        if agent.isEmpty {
            guard agents.isEmpty else { return nil }
            launch = nil
        } else {
            let records = agents.filter { $0.agentID == agent }
            guard records.count == 1, let selected = records.first, selected.agentID.utf8.elementsEqual(agent.utf8) else { return nil }
            guard let fingerprint = AgentKinds.launchFingerprint(selected) else { return nil }
            launch = fingerprint
        }
        return Destination(machine: machine, project: Data(id.utf8), name: Data(project.name.utf8),
                           organization: Data(project.organizationID.utf8), origin: Data(project.originURL.utf8),
                           created: project.createdMs, launch: launch)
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
    private let review: BuildReview
    var id: String { failed.askID }

    init?(_ ask: BNAsk, owner: Int, choices: BuildItChoices, version: Int = 0, machine: PhoneMachineLink.ID? = nil,
          work: WorkState = WorkState()) {
        guard ask.state == "failed", !ask.askID.isEmpty, !ask.sourceID.isEmpty else { return nil }
        self.owner = owner
        self.version = version
        self.machine = machine
        review = BuildReview(work, machine: machine)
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

    func destination(_ start: BNStartBuild) -> BuildReview.Destination? {
        guard BuildItSheet.canStart(choices, project: start.projectID, agent: start.agent) else { return nil }
        return review.destination(project: start.projectID, agent: start.agent)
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
