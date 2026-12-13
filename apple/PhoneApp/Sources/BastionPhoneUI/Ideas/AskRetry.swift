import BastionKit
import Foundation

extension BNStartBuild {
    func hasSource(_ ask: BNAsk) -> Bool {
        !ask.sourceID.isEmpty && ((ask.door == "idea" && ask.sourceID == ideaID) || (ask.door == "x_post" && ask.sourceID == xPostID))
    }

    func matchesRetry(_ ask: BNAsk) -> Bool {
        ask.askID == askID && hasSource(ask) && ask.projectID == projectID && (agent.isEmpty || ask.agent == agent)
    }
}

/// A failed ask is immutable. Its new workspace is a separate ask, even
/// when the first build got far enough to leave files on the host.
struct AskRetryDraft: Identifiable, Sendable {
    let owner: Int
    let failed: BNAsk
    let source: BuildItSource
    let choices: BuildItChoices
    var id: String { failed.askID }

    init?(_ ask: BNAsk, owner: Int, choices: BuildItChoices) {
        guard ask.state == "failed", !ask.askID.isEmpty, !ask.sourceID.isEmpty else { return nil }
        self.owner = owner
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
