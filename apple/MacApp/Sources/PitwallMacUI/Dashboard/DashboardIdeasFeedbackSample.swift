import Foundation
import PitwallKit

// Card A1002. The fixture's ideas and feedback (`PitwallApp --fixture`): a
// host in memory that answers `list_ideas`, `read_idea`, `list_feedback` and
// `update_feedback` as an engine does (CONTRACTS-10.md 2.2), at once, so
// Accept and Drop work in the fixture and a picture shows its sample. The
// ideas are a founder's, said while walking or typed on the phone; the
// feedback comes from the fixture's own chats (one of them is gone), at the
// fixture's moment, 2:23 PM on 12 November 2026 in UTC.

@MainActor
final class DashboardSampleHost {
    /// Each host's ideas, whole, and its feedback.
    private(set) var ideas: [String: [PWIdea]]
    private(set) var feedback: [String: [PWFeedback]]

    init(ideas: [String: [PWIdea]], feedback: [String: [PWFeedback]]) {
        self.ideas = ideas
        self.feedback = feedback
    }

    /// The answer of an engine to `command` on `hostID`.
    func answer(_ command: PWCommand.OneOf_Body, onHost hostID: String) -> DashboardCommands.Answer {
        switch command {
        case .listIdeas:
            var list = PWIdeaList()
            list.ideas = (ideas[hostID] ?? []).sorted { ($0.createdMs, $0.ideaID) > ($1.createdMs, $1.ideaID) }.map { idea in
                var listed = idea
                listed.transcript = ""
                return listed
            }
            return .success(.ideas(list))
        case .readIdea(let read):
            guard let idea = ideas[hostID]?.first(where: { $0.ideaID == read.ideaID }) else { return .failure(DashboardCommandFailure("No idea has this ID.")) }
            return .success(.idea(idea))
        case .listFeedback:
            var list = PWFeedbackList()
            list.feedback = (feedback[hostID] ?? []).sorted { ($0.createdMs, $0.feedbackID) > ($1.createdMs, $1.feedbackID) }
            return .success(.feedbackList(list))
        case .updateFeedback(let update):
            guard update.state != .unspecified else { return .failure(DashboardCommandFailure("A state is needed.")) }
            guard let index = feedback[hostID]?.firstIndex(where: { $0.feedbackID == update.feedbackID }) else {
                return .failure(DashboardCommandFailure("No feedback has this ID."))
            }
            feedback[hostID]?[index].state = update.state
            return feedback[hostID].map { .success(.feedback($0[index])) } ?? .failure(DashboardCommandFailure("No feedback has this ID."))
        default:
            return .failure(DashboardCommandFailure("The fixture answers only the commands of ideas and feedback."))
        }
    }

    /// The fixture's host in memory: its ideas and feedback on the host "home" of `fixture.json`.
    static func fixture() -> DashboardSampleHost {
        DashboardSampleHost(ideas: [Fixture.workHostID: DashboardSamples.ideas], feedback: [Fixture.workHostID: DashboardSamples.feedback])
    }
}

/// The samples themselves.
enum DashboardSamples {
    /// The fixture's moment, in milliseconds.
    static let nowMs: Int64 = 1_794_493_380_000
    private static let minute: Int64 = 60_000
    private static let hour: Int64 = 3_600_000
    private static let day: Int64 = 86_400_000

    private static func idea(_ id: String, at ms: Int64, _ source: String, title: String, body: String, summary: String, transcript: [String] = []) -> PWIdea {
        var idea = PWIdea()
        idea.ideaID = id
        idea.title = title
        idea.body = body
        idea.summary = summary
        idea.transcript = transcript.joined(separator: "\n")
        idea.source = source
        idea.createdMs = ms
        idea.deviceID = "device-iphone"
        return idea
    }

    static let ideas: [PWIdea] = [
        idea(
            "6c1f0a52-3a8e-4d7b-9a51-0f2d8c4b7e11", at: nowMs - 31 * minute, "voice", title: "A morning digest of what the agents did overnight",
            body: """
                - One short read at 8 when I wake up, not a stream of notifications.
                - What finished, what failed, what waits for me, with one line each.
                - A failed run says what it tried before it gave up.
                - Approvals that waited all night come first.
                """,
            summary: "A single digest at a set hour that sums up the night's work: finished, failed and waiting items, approvals first.",
            transcript: [
                "Owner: I keep waking up to forty notifications from the agents and I read none of them.",
                "Agent: So the problem is volume, not missing information?",
                "Owner: Exactly. I want one read, at eight, with coffee.",
                "Agent: What has to be in it for you to trust it and skip the rest?",
                "Owner: What finished, what failed and why, and what waits for me. One line each.",
                "Agent: And the approvals that waited all night?",
                "Owner: Those first. If an agent sat blocked for six hours I want to see that before anything else.",
                "Agent: Saved.",
            ]),
        idea(
            "0b9e7d3c-55f1-4b2a-8c64-2e7a9d1f3c20", at: nowMs - 6 * hour - 12 * minute, "typed", title: "Ask Strava for a partner key before their terms change",
            body: "Email the Strava partner team this week. The new terms start in January and the tie-break feature reads segment efforts.",
            summary: ""),
        idea(
            "9f2a4c61-7b3d-4e58-a1c9-6d0e8f2b5a33", at: nowMs - 7 * hour - 40 * minute, "voice", title: "Challenge leagues by city for Fitfight",
            body: """
                - Weekly leagues of 20 people from the same city.
                - The top three move up, the last three move down, like Duolingo.
                - A city badge on the profile.
                """,
            summary: "Weekly city leagues with promotion and relegation to keep casual users coming back.",
            transcript: [
                "Owner: Fitfight retention drops after week two. People finish one challenge and leave.",
                "Agent: What brings them back in the apps you use?",
                "Owner: Duolingo leagues, honestly. You don't want to drop down.",
                "Agent: Leagues of whom? Friends, or strangers?",
                "Owner: Strangers from the same city. Twenty people, weekly.",
                "Agent: That needs enough users in each city from day one. What happens in a small town?",
                "Owner: Fall back to the region. Good point.",
                "Agent: Saved.",
            ]),
        idea(
            "4d8b2e90-1c7a-4f36-b5e2-8a3f6c9d0e44", at: nowMs - 18 * hour - 43 * minute, "voice", title: "Price Bastion per Mac, not per seat",
            body: """
                - Solo founders run three or four Macs, not three people.
                - Free for one Mac, paid from the second.
                - The phone is always free.
                """,
            summary: "Charge by the number of machines the engine runs on: one free, each extra Mac paid, the iPhone app included.",
            transcript: [
                "Owner: Per-seat pricing makes no sense for us. My customers are one person.",
                "Agent: What grows with the value they get, then?",
                "Owner: The machines. The more Macs run agents, the more work gets done.",
                "Agent: Would someone with a single Mac ever pay?",
                "Owner: No, and that's fine. One Mac free, you pay from the second.",
                "Agent: And the phone?",
                "Owner: Always free. It sells the rest.",
                "Agent: Saved.",
            ]),
        idea(
            "e3a7c5b1-9d2f-4a68-8e01-3b6d4f7a2c55", at: nowMs - day - 2 * hour - 18 * minute, "typed", title: "Show the branch in every notification",
            body: "When two workspaces run the same task the notification is ambiguous. Put the branch name under the title.",
            summary: ""),
        idea(
            "7a5e1d24-6b9c-4f03-92d8-5c1e8b3a6f66", at: nowMs - 3 * day - 4 * hour, "voice", title: "Head to head first in the tie-break",
            body: """
                - When two teams tie on points, look at their own matches first.
                - Goal difference only after that.
                - Explain the rule in one sentence under the table.
                """,
            summary: "Order tied teams by their head-to-head record before goal difference, and say so under the standings.",
            transcript: [
                "Owner: Users keep asking why a team with fewer wins is above them.",
                "Agent: Because the table uses goal difference right after points?",
                "Owner: Yes. Most leagues they know use head to head first.",
                "Agent: Then the fix is the rule and one sentence that explains it. Do you want both?",
                "Owner: Both. Saved, please.",
                "Agent: Saved.",
            ]),
        idea(
            "2c6f9b83-4e1a-4d75-b3f0-7e2a5c8d1b77", at: nowMs - 5 * day - 9 * hour, "voice", title: "Let the voice agent read me the day's pull requests",
            body: """
                - On the walk home, the agent reads each open PR in two sentences.
                - I say merge, wait or ask, and it remembers my answer for the desk.
                """,
            summary: "A spoken review of open pull requests on the walk home, with the owner's decision kept for later.",
            transcript: [
                "Owner: The walk home is twenty minutes of nothing. I could review PRs.",
                "Agent: By ear? A diff doesn't read well out loud.",
                "Owner: Not the diff. What it changes and why, two sentences.",
                "Agent: And you decide on the spot?",
                "Owner: I say merge, wait or ask, and it waits for me at the desk.",
                "Agent: Saved.",
            ]),
        idea(
            "8e4b6a17-2d5c-4b91-a7f3-9c0d2e6b4a88", at: nowMs - 12 * day - 3 * hour, "typed", title: "Pit window predictions on the F1 dashboard",
            body: "Use tyre age and lap delta to show when each car is likely to pit. Shade the window on the timing tower.",
            summary: ""),
        idea(
            "5b3d8f40-9a6e-4c27-b1d5-4f8e2a7c3d99", at: nowMs - 24 * day - 5 * hour, "voice", title: "A slower voice for the glossary quiz",
            body: """
                - New officers learn the glossary on the train.
                - The current voice reads the definitions too fast.
                - Let them pick the pace.
                """,
            summary: "Add a speed setting to the spoken glossary quiz.",
            transcript: [
                "Owner: The officers say the quiz voice is too fast on the train.",
                "Agent: Too fast to follow, or too fast to repeat after it?",
                "Owner: To repeat. They practise out loud.",
                "Agent: Then a pace setting, not a new voice.",
                "Owner: Right. Saved.",
                "Agent: Saved.",
            ]),
        idea(
            "1a9c7e52-3f8b-4d16-9e24-6b5a0d3c8eaa", at: nowMs - 45 * day - 2 * hour, "voice", title: "Group image sizes in the admin by aspect",
            body: "Group the image variants by aspect ratio first, then by width. It halves the list.",
            summary: "Sort image variants by aspect, then width.",
            transcript: [
                "Owner: The image sizes list in the admin is endless.",
                "Agent: Most of it is the same shape at different widths?",
                "Owner: Yes. Group by aspect, then width.",
                "Agent: Saved.",
            ]),
        idea(
            "3e7d1b96-8c4a-4f52-a6e9-2d1f7b5c9ebb", at: nowMs - 76 * day, "typed", title: "Replace Blend with a local image pipeline",
            body: "Blend costs more each month than the rest of the stack. Try a local pipeline on the Mac mini for the batch jobs.",
            summary: ""),
    ]

    private static func report(
        _ id: String, at ms: Int64, _ kind: PWFeedbackKind, _ state: PWFeedbackState, title: String, details: String, chat: String,
        workspace: String, project: String, agent: String = "claude", model: String = "opus"
    ) -> PWFeedback {
        var feedback = PWFeedback()
        feedback.feedbackID = id
        feedback.kind = kind
        feedback.title = title
        feedback.details = details
        feedback.state = state
        feedback.chatID = chat
        feedback.workspaceID = workspace
        feedback.projectID = project
        feedback.agent = agent
        feedback.model = model
        feedback.createdMs = ms
        return feedback
    }

    static let feedback: [PWFeedback] = [
        report(
            "f0e1a2b3-0001-4c5d-8e9f-a0b1c2d3e401", at: nowMs - 18 * minute, .missingTool, .new, title: "A tool to read PDF files",
            details: """
                I tried to read the Strava API terms in docs/legal/strava-api-agreement.pdf to check what the tie-break may store. \
                Read returned binary data, and pdftotext is not installed on Home Mac.

                I expected a tool that gives the text of a PDF, page by page. I stopped and asked the owner to paste the section instead.
                """,
            chat: "chat-ws-strava", workspace: "ws-strava", project: "p-fitfight"),
        report(
            "f0e1a2b3-0002-4c5d-8e9f-a0b1c2d3e402", at: nowMs - 52 * minute, .badDesign, .new, title: "workspace_info gives no port for the dev server",
            details: """
                I needed the port of this workspace to open the app in the browser. workspace_info lists the branch and the folder but not the port base, \
                so I guessed 3000 and reached another workspace's server.

                I expected the ports of this workspace in its answer.
                """,
            chat: "chat-ws-ide-rebuild", workspace: "ws-ide-rebuild", project: "p-fitfight", model: "sonnet"),
        report(
            "f0e1a2b3-0003-4c5d-8e9f-a0b1c2d3e403", at: nowMs - 2 * hour - 6 * minute, .error, .new, title: "pnpm install times out on Home Mac",
            details: """
                pnpm install stopped after 120 seconds at "Resolving: total 1873, reused 1702". I ran it twice with the same result.

                The registry answers from Terminal on this Mac, so the agent's shell may be missing the proxy settings of the login shell.
                """,
            chat: "chat-ws-admin", workspace: "ws-admin", project: "p-ide"),
        report(
            "f0e1a2b3-0004-4c5d-8e9f-a0b1c2d3e404", at: nowMs - 3 * hour - 31 * minute, .error, .new, title: "Supabase local reset fails: port 54322 is in use",
            details: """
                supabase db reset --local failed with "port 54322 is already allocated". Another workspace runs its own Supabase on the same port.

                I expected each workspace to get its own ports, as the web servers do.
                """,
            chat: "chat-ws-cap", workspace: "ws-cap", project: "p-voice"),
        report(
            "f0e1a2b3-0005-4c5d-8e9f-a0b1c2d3e405", at: nowMs - 4 * hour - 15 * minute, .error, .new, title: "pnpm install times out on Home Mac",
            details: "Same as earlier today: pnpm install hangs while resolving and stops at the timeout. npm install of the same project works.",
            chat: "chat-ws-images", workspace: "ws-images", project: "p-ide", model: "sonnet"),
        report(
            "f0e1a2b3-0006-4c5d-8e9f-a0b1c2d3e406", at: nowMs - 20 * hour, .missingTool, .new, title: "A tool to read PDF files",
            details: """
                The glossary source is a scanned PDF from the Police Nationale. I could not read it: Read gives binary data and no OCR tool is installed.

                A tool that returns the text of a PDF, with OCR for a scan, would let me check the 340 terms against the source.
                """,
            chat: "chat-ws-glossary", workspace: "ws-glossary", project: "p-voice"),
        report(
            "f0e1a2b3-0007-4c5d-8e9f-a0b1c2d3e407", at: nowMs - day - 5 * hour, .missingTool, .new, title: "A way to read the iOS Simulator's logs",
            details: """
                The call screen crashes in the Simulator after the second ring. I can build and launch the app, but I cannot read its log, \
                so I only see that the process ended.

                I expected a tool that streams the log of an app in the Simulator, or xcrun simctl spawn allowed without asking.
                """,
            chat: "chat-ws-voice-calls", workspace: "ws-voice-calls", project: "p-fitfight"),
        report(
            "f0e1a2b3-0008-4c5d-8e9f-a0b1c2d3e408", at: nowMs - 2 * day - 3 * hour, .error, .accepted, title: "git push is refused: the token expired",
            details: "git push origin bern/standings-tie-break answered 403. The Fitfight login of this organization needs a new token before the branch can go up.",
            chat: "chat-review", workspace: "ws-standings", project: "p-fitfight"),
        report(
            "f0e1a2b3-0009-4c5d-8e9f-a0b1c2d3e409", at: nowMs - 6 * day - 2 * hour, .missingTool, .new, title: "A tool to read PDF files",
            details: "The onboarding copy brief is a PDF export from Figma. I asked for the text instead.",
            chat: "chat-onboarding", workspace: "ws-onboarding", project: "p-fitfight", agent: "codex", model: "gpt-5.6-sol"),
        report(
            "f0e1a2b3-0010-4c5d-8e9f-a0b1c2d3e410", at: nowMs - 4 * day - 7 * hour, .missingTool, .accepted, title: "Search the team's Notion from a chat",
            details: "The race calendar lives in Notion. I copied it by hand from a screenshot the owner sent; a Notion search tool would avoid mistakes.",
            chat: "chat-ws-f1", workspace: "ws-f1", project: "p-pitlane"),
        report(
            "f0e1a2b3-0011-4c5d-8e9f-a0b1c2d3e411", at: nowMs - 8 * day, .badDesign, .dropped, title: "Tool output is cut before the failing test",
            details: "The test run prints 4,000 lines and the output I get stops before the first failure. I reran with a filter to see it.",
            chat: "chat-ws-scaleway", workspace: "ws-scaleway", project: "p-pitlane"),
    ]
}
