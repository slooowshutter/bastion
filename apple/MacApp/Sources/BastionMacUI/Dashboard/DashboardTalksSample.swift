import Foundation
import BastionKit

// Card A1102. The fixture's talks (`BastionApp --fixture`): the host in memory
// of the ideas and feedback (`DashboardSampleHost`), as an engine of part 11
// answers (CONTRACTS-11.md 2.2 and 5): `list_talks` and `read_talk` at once,
// and the ideas said in a talk with their `talk_id`, read with the talk's
// lines as their transcript. Five talks of the owner on his walks, at the
// fixture's moment, 2:23 PM on 12 November 2026 in UTC: one of this morning,
// resumed after lunch, with two parts and two ideas; one ElevenLabs gave no
// title, which shows its first line; three older ones, one idea each. The
// ideas are the fixture's own (`DashboardSamples.ideas`): the oldest ones were
// said to the voice agent of version 1 and keep their own transcript.

@MainActor
final class DashboardTalksSampleHost {
    /// The fixture's ideas and feedback, which answer every other command.
    let ideasHost: DashboardSampleHost
    /// Each host's talks, whole.
    let talks: [String: [BNTalk]]

    init(ideas: DashboardSampleHost, talks: [String: [BNTalk]]) {
        ideasHost = ideas
        self.talks = talks
    }

    /// The answer of an engine to `command` on `hostID`.
    func answer(_ command: BNCommand.OneOf_Body, onHost hostID: String) -> DashboardCommands.Answer {
        let talks = self.talks[hostID] ?? []
        switch command {
        case .listTalks:
            var list = BNTalkList()
            list.talks = talks.map(Self.listed).sorted { (Self.lastStart($0), $0.talkID) > (Self.lastStart($1), $1.talkID) }
            return .success(.talks(list))
        case .readTalk(let read):
            guard let talk = talks.first(where: { $0.talkID == read.talkID }) else { return .failure(DashboardCommandFailure("No talk has this ID.")) }
            return .success(.talk(talk))
        case .listIdeas, .readIdea:
            let answer = ideasHost.answer(command, onHost: hostID)
            switch answer {
            case .success(.ideas(var list)):
                list.ideas = list.ideas.map { Self.withTalk($0, of: talks, whole: false) }
                return .success(.ideas(list))
            case .success(.idea(let idea)):
                return .success(.idea(Self.withTalk(idea, of: talks, whole: true)))
            default:
                return answer
            }
        default:
            return ideasHost.answer(command, onHost: hostID)
        }
    }

    /// The fixture's host in memory: its ideas, feedback and talks on the host "home" of `fixture.json`.
    static func fixture() -> DashboardTalksSampleHost {
        DashboardTalksSampleHost(ideas: .fixture(), talks: [Fixture.workHostID: DashboardTalkSamples.talks])
    }

    /// A talk as `list_talks` gives it: its last part only, no lines, no ideas.
    nonisolated static func listed(_ talk: BNTalk) -> BNTalk {
        var listed = talk
        listed.parts = talk.parts.max { $0.part < $1.part }.map { [$0] } ?? []
        listed.lines = []
        listed.ideas = []
        return listed
    }

    private static func lastStart(_ talk: BNTalk) -> Int64 {
        talk.parts.max { $0.part < $1.part }?.startedMs ?? talk.startedMs
    }

    /// An idea as an engine of part 11 gives it: with the talk it was said in; read whole, its transcript is that
    /// talk's lines, one "Owner: …" or "Agent: …" line each.
    private static func withTalk(_ idea: BNIdea, of talks: [BNTalk], whole: Bool) -> BNIdea {
        guard let talk = talks.first(where: { $0.ideas.contains { $0.ideaID == idea.ideaID } }) else { return idea }
        var said = idea
        said.talkID = talk.talkID
        said.transcript = whole ? talk.lines.map { "\($0.who == "owner" ? "Owner" : "Agent"): \($0.text)" }.joined(separator: "\n") : ""
        return said
    }
}

/// The talks themselves.
enum DashboardTalkSamples {
    private static let second: Int64 = 1_000
    private static let day: Int64 = 86_400_000
    /// Midnight of the fixture's day, in UTC.
    private static let today = DashboardSamples.nowMs - (14 * 3_600 + 23 * 60) * second

    /// `h:m:s`, `days` before the fixture's day.
    private static func at(_ h: Int64, _ m: Int64, _ s: Int64, daysAgo days: Int64 = 0) -> Int64 {
        today - days * day + (h * 3_600 + m * 60 + s) * second
    }

    private struct Part {
        let started: Int64
        let ended: Int64
        let reason: BNTalkEndReason
        let summary: String
    }

    private struct Line {
        let part: UInt32
        let who: String
        let at: Int64
        let text: String

        static func owner(_ at: Int64, _ text: String, part: UInt32 = 1) -> Line { Line(part: part, who: "owner", at: at, text: text) }
        static func agent(_ at: Int64, _ text: String, part: UInt32 = 1) -> Line { Line(part: part, who: "agent", at: at, text: text) }
    }

    /// A talk whole, as `read_talk` gives it: its first line, its count of ideas and its length made as an engine
    /// makes them; its ideas the fixture's, by ID, each with its talk and no transcript.
    private static func talk(_ id: String, title: String, parts: [Part], lines: [Line], ideas ids: [String]) -> BNTalk {
        var talk = BNTalk()
        talk.talkID = id
        talk.deviceID = "device-iphone"
        talk.startedMs = parts.first?.started ?? 0
        talk.title = title
        talk.parts = parts.enumerated().map { index, part in
            var made = BNTalkPart()
            made.part = UInt32(index + 1)
            made.conversationID = "conv_\(id.prefix(8))\(index + 1)"
            made.deviceID = talk.deviceID
            made.startedMs = part.started
            made.endedMs = part.ended
            made.endReason = part.reason
            made.summary = part.summary
            return made
        }
        talk.lines = lines.enumerated().map { index, line in
            var made = BNTalkLine()
            made.seq = UInt32(index + 1)
            made.who = line.who
            made.text = line.text
            made.atMs = line.at
            made.part = line.part
            return made
        }
        talk.firstLine = cut(lines.first { $0.who == "owner" }?.text ?? "", bytes: Limits.talkFirstLineMaxBytes)
        talk.ideas = ids.compactMap { ideaID in DashboardSamples.ideas.first { $0.ideaID == ideaID } }.map { idea in
            var said = idea
            said.talkID = id
            said.transcript = ""
            return said
        }
        .sorted { $0.createdMs < $1.createdMs }
        talk.ideaCount = UInt32(talk.ideas.count)
        talk.lengthMs = parts.reduce(0) { $0 + max(0, $1.ended - $1.started) }
        return talk
    }

    /// A text cut at `bytes` of UTF-8, at a character's boundary.
    private static func cut(_ text: String, bytes: Int) -> String {
        var out = ""
        var used = 0
        for character in text {
            used += String(character).utf8.count
            if used > bytes { break }
            out.append(character)
        }
        return out
    }

    /// A talk of one part around one idea of version 1's samples: the idea's transcript as its lines, half a minute
    /// apart, the agent's last "Saved." just after the idea.
    private static func oneIdea(_ id: String, idea ideaID: String, title: String, summary: String) -> BNTalk {
        let idea = DashboardSamples.ideas.first { $0.ideaID == ideaID }
        let said = (idea?.transcript ?? "").split(separator: "\n").map(String.init)
        let saved = idea?.createdMs ?? DashboardSamples.nowMs
        let lines = said.enumerated().map { index, text in
            let at = saved + 4 * second - Int64(said.count - 1 - index) * 30 * second
            return text.hasPrefix("Owner: ") ? Line.owner(at, String(text.dropFirst(7))) : Line.agent(at, String(text.dropFirst(7)))
        }
        let started = (lines.first?.at ?? saved) - 5 * second
        let ended = (lines.last?.at ?? saved) + 8 * second
        return talk(id, title: title, parts: [Part(started: started, ended: ended, reason: .stopped, summary: summary)], lines: lines, ideas: [ideaID])
    }

    static let talks: [BNTalk] = [
        // This morning's walk, resumed after lunch: Fitfight first, then the notifications that woke him up.
        talk(
            "c41e8a27-6d3b-4f90-8b15-3a7e2d9f0c61", title: "Fitfight retention",
            parts: [
                Part(
                    started: at(6, 36, 20), ended: at(6, 44, 30), reason: .stopped,
                    summary: """
                        Looking for a way to keep Fitfight users after their first challenge, the owner settled on weekly leagues \
                        of twenty people by city, with promotion, relegation and a city badge. He raised the overnight \
                        notifications and left them for later.
                        """),
                Part(
                    started: at(13, 44, 10), ended: at(13, 53, 0), reason: .agent,
                    summary: """
                        Back on the overnight notifications: one digest at eight with what finished, what failed and why, and \
                        what waits for him, the approvals that waited all night first.
                        """),
            ],
            lines: [
                .owner(at(6, 36, 24), "Morning. I want to think about Fitfight on this walk. Retention drops after week two."),
                .agent(at(6, 36, 41), "What happens in week two? Do people stop opening the app, or stop finishing challenges?"),
                .owner(at(6, 37, 15), "They finish one challenge and leave. Nothing pulls them back once it's done."),
                .agent(at(6, 37, 32), "What brings you back to the apps you keep using?"),
                .owner(at(6, 38, 20), "Duolingo leagues, honestly. You don't want to drop down."),
                .agent(at(6, 38, 34), "Leagues of whom? Friends, or strangers?"),
                .owner(at(6, 39, 50), "Strangers from the same city. Twenty people, weekly. The top three move up, the last three move down."),
                .agent(at(6, 40, 12), "That needs enough people in each city from the first week. What happens in a small town?"),
                .owner(at(6, 41, 25), "Fall back to the region. And a city badge on the profile, people love showing where they're from."),
                .agent(at(6, 42, 20), "Shall I save it as weekly city leagues, with promotion, relegation and the badge?"),
                .owner(at(6, 42, 51), "Yes, save it."),
                .agent(at(6, 43, 4), "Saved."),
                .owner(at(6, 43, 40), "Also, I woke up to forty notifications from the agents again. We need to talk about that."),
                .agent(at(6, 44, 1), "Do you want to go through it now?"),
                .owner(at(6, 44, 15), "Later. I'm almost home."),
                .agent(at(13, 44, 13), "Hey. What are we thinking about?", part: 2),
                .owner(at(13, 44, 22), "Not Fitfight. The notifications from this morning. I wake up to forty of them and read none.", part: 2),
                .agent(at(13, 44, 50), "So the problem is volume, not missing information?", part: 2),
                .owner(at(13, 45, 21), "Exactly. I want one read, at eight, with coffee.", part: 2),
                .agent(at(13, 46, 2), "What has to be in it for you to trust it and skip the rest?", part: 2),
                .owner(at(13, 47, 15), "What finished, what failed and why, and what waits for me. One line each.", part: 2),
                .agent(at(13, 48, 1), "And for a failed run, how much do you want to see?", part: 2),
                .owner(at(13, 49, 10), "What it tried before it gave up. Otherwise I open the chat anyway.", part: 2),
                .agent(at(13, 50, 5), "And the approvals that waited all night?", part: 2),
                .owner(at(13, 51, 12), "Those first. If an agent sat blocked for six hours I want to see that before anything else. Save it.", part: 2),
                .agent(at(13, 52, 4), "Saved.", part: 2),
                .owner(at(13, 52, 40), "That's all for now.", part: 2),
                .agent(at(13, 52, 47), "Talk soon.", part: 2),
            ],
            ideas: ["9f2a4c61-7b3d-4e58-a1c9-6d0e8f2b5a33", "6c1f0a52-3a8e-4d7b-9a51-0f2d8c4b7e11"]),
        // A question on the way to a meeting: no idea, and no title from ElevenLabs, so its first line shows.
        talk(
            "5e9d2b71-0c4a-4f3e-a8d6-7b1f9e2c4a35", title: "",
            parts: [Part(started: at(11, 12, 5), ended: at(11, 13, 50), reason: .stopped, summary: "")],
            lines: [
                .owner(at(11, 12, 9), "What are the agents doing right now?"),
                .agent(at(11, 12, 20), "On Home Mac, Standings tie-break has one chat waiting for you and two working. Fitfight onboarding is done."),
                .owner(at(11, 12, 58), "What does the waiting one want?"),
                .agent(at(11, 13, 10), "I can see that it waits for you, not what it asks. It's the chat Tie-break rule."),
                .owner(at(11, 13, 31), "Fine, I'll look at it at my desk."),
                .agent(at(11, 13, 38), "Okay."),
            ],
            ideas: []),
        oneIdea(
            "9a3c6e15-2b7d-4c80-9f41-6e2d8b0a7c93", idea: "4d8b2e90-1c7a-4f36-b5e2-8a3f6c9d0e44", title: "Pricing per Mac",
            summary: "The owner wants Bastion priced by the Macs it runs on rather than by seat: one Mac free, each extra Mac paid, the iPhone app always free."),
        oneIdea(
            "2f7b0d94-8e1c-4a56-b3d7-0c9e5a1f6b28", idea: "7a5e1d24-6b9c-4f03-92d8-5c1e8b3a6f66", title: "Standings tie-break",
            summary: "Users are confused by tied teams. The owner wants head to head before goal difference, and one sentence under the table that explains it."),
        oneIdea(
            "7d1a5f38-4c9e-4b62-8a07-d3e6f2b9c140", idea: "2c6f9b83-4e1a-4d75-b3f0-7e2a5c8d1b77", title: "Pull requests by voice",
            summary: "A spoken review of the open pull requests on the walk home, two sentences each, with the owner's merge, wait or ask kept for the desk."),
    ]
}
