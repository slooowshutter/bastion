import ImageIO
import PitwallKit
import SwiftUI
import os

// Sample data of card A701: plain Swift values. A later card replaces them
// with the stores of PitwallKit.

/// One machine that runs agents and terminals.
struct PhoneMachine: Sendable, Equatable {
    var name: String
    var shortName: String
    var color: Color

    static let home = PhoneMachine(name: "Home Mac", shortName: "Home", color: PhoneTheme.Machine.home)
    static let work = PhoneMachine(name: "Work Mac", shortName: "Work", color: PhoneTheme.Machine.work)
}

/// What the agent of a workspace does.
enum PhoneAgentState: Int, Sendable, CaseIterable {
    // The raw value is the place in a group: the lowest comes first.
    case needsYou, failed, working, unread, idle

    var color: Color {
        switch self {
        case .needsYou: PhoneTheme.Color.orange
        case .failed: PhoneTheme.Color.del
        case .working: PhoneTheme.Color.amber
        case .unread: PhoneTheme.Color.blue
        case .idle: PhoneTheme.Color.faint
        }
    }

    /// What VoiceOver says for the dot of the state.
    var spoken: String {
        switch self {
        case .needsYou: "Needs you"
        case .failed: "Failed"
        case .working: "Working"
        case .unread: "Unread"
        case .idle: "Idle"
        }
    }
}

enum PhoneGroup: Int, Sendable, CaseIterable {
    case inProgress, inReview, done

    var title: String {
        switch self {
        case .inProgress: "In progress"
        case .inReview: "In review"
        case .done: "Done"
        }
    }
}

struct PhoneWorkspace: Identifiable, Sendable, Equatable {
    var id: String
    var name: String
    var branch: String
    /// The name of the folder of the workspace on its machine.
    var folder: String
    var group: PhoneGroup
    var state: PhoneAgentState
    /// What happens, in one line.
    var detail: String
    var ageSeconds: Int
    var added: Int
    var removed: Int
    var machine: PhoneMachine
    /// Larger is newer.
    var created: Int

    /// The age as "now", "2m", "1h" or "3d".
    var age: String { PhoneFormat.age(seconds: ageSeconds) }
}

enum PhoneFormat {
    static func age(seconds: Int) -> String {
        switch seconds {
        case ..<60: "now"
        case ..<3600: "\(seconds / 60)m"
        case ..<86400: "\(seconds / 3600)h"
        default: "\(seconds / 86400)d"
        }
    }

    /// "32 added, 4 removed", for VoiceOver: the whole numbers.
    static func spokenCounts(added: Int, removed: Int) -> String {
        "\(added) added, \(removed) removed"
    }

    /// "+32" and "-4"; "4.1k" above 999.
    static func count(_ value: Int) -> String {
        guard value > 999 else { return String(value) }
        let thousands = Double(value) / 1000
        if thousands >= 10 { return "\(Int(thousands.rounded()))k" }
        let tenths = (thousands * 10).rounded() / 10
        return tenths == tenths.rounded() ? "\(Int(tenths))k" : String(format: "%.1fk", tenths)
    }
}

enum PhoneSample {
    static let organization = "Personal"
    static let account = "Claude account b · 21% used"
    static let host = PhoneMachine.home

    // Written in the order of `created`, newest last, on purpose: the screen
    // must sort them.
    static let workspaces: [PhoneWorkspace] = [
        PhoneWorkspace(
            id: "ws-blend", name: "Blend replacement", branch: "bern/blend-replacement", folder: "blend-replacement", group: .done, state: .idle,
            detail: "Swapped the blend for the plain average and removed the old helper.",
            ageSeconds: 3 * 86400, added: 86, removed: 140, machine: .home, created: 1),
        PhoneWorkspace(
            id: "ws-cap", name: "50+ people challenge", branch: "bern/remove-member-cap", folder: "remove-member-cap", group: .done, state: .idle,
            detail: "The member cap is gone and the tests agree.",
            ageSeconds: 2 * 86400, added: 24, removed: 61, machine: .home, created: 2),
        PhoneWorkspace(
            id: "ws-glossary", name: "Police Nationale glossary", branch: "amman-v2/glossary", folder: "glossary", group: .done, state: .idle,
            detail: "Added 212 terms with their French and English forms.",
            ageSeconds: 86400, added: 1_840, removed: 12, machine: .home, created: 3),
        PhoneWorkspace(
            id: "ws-f1", name: "F1 realtime dashboard", branch: "bern/f1-realtime", folder: "f1-realtime", group: .inReview, state: .idle,
            detail: "The lap times refresh every second now.",
            ageSeconds: 5 * 3600, added: 305, removed: 41, machine: .home, created: 4),
        PhoneWorkspace(
            id: "ws-admin", name: "Admin charts", branch: "bern/admin-charts", folder: "admin-charts", group: .inReview, state: .unread,
            detail: "The three charts are done. I kept the colors of the app.",
            ageSeconds: 3600, added: 412, removed: 18, machine: .work, created: 5),
        PhoneWorkspace(
            id: "ws-images", name: "Group image sizes", branch: "bern/group-image-sizes", folder: "group-image-sizes", group: .inProgress, state: .idle,
            detail: "Resized the group images to three widths.",
            ageSeconds: 4 * 3600, added: 57, removed: 9, machine: .home, created: 6),
        PhoneWorkspace(
            id: "ws-voice", name: "Voice agent call architecture", branch: "bern/voice-agent-call-architecture", folder: "voice-agent-call-architecture",
            group: .inProgress, state: .unread,
            detail: "I compared three ways to route the call audio.",
            ageSeconds: 14 * 60, added: 0, removed: 0, machine: .work, created: 7),
        PhoneWorkspace(
            id: "ws-strava", name: "Strava TOS workaround", branch: "bern/strava-tos", folder: "strava-tos", group: .inProgress, state: .working,
            detail: "Reading the terms for the sync",
            ageSeconds: 3 * 60, added: 12, removed: 0, machine: .work, created: 8),
        PhoneWorkspace(
            id: "ws-ide", name: "IDE rebuild", branch: "bern/ide-rebuild", folder: "ide-rebuild", group: .inProgress, state: .working,
            detail: "Running the scoring tests",
            ageSeconds: 2 * 60, added: 418, removed: 96, machine: .home, created: 9),
        PhoneWorkspace(
            id: "ws-scaleway", name: "Scaleway auto scaling database", branch: "bern/scaleway-autoscale", folder: "scaleway-autoscale",
            group: .inProgress, state: .failed,
            detail: "Stopped: the usage limit is reached",
            ageSeconds: 22 * 60, added: 4_130, removed: 218, machine: .home, created: 10),
        PhoneWorkspace(
            id: "ws-tie", name: "Standings tie-break", branch: "bern/standings-tie-break", folder: "standings-tie-break", group: .inProgress,
            state: .needsYou,
            detail: "Wants to run a command",
            ageSeconds: 5, added: 32, removed: 4, machine: .home, created: 11),
    ]

    /// The workspace of the chat and the terminal.
    static var chatWorkspace: PhoneWorkspace { workspaces[workspaces.count - 1] }
}

// MARK: Chat

/// One piece of a line of text: plain, bold, inline code or a file link.
enum PhoneRun: Sendable, Equatable {
    case plain(String)
    case bold(String)
    case code(String)
    /// A link to a file at a line, shown as "name:line".
    case file(name: String, line: Int)
    /// A link of the text of a host, shown as `text`; it opens only through
    /// its `SafeLink` (9.4, card A722). `ChatText.runs` makes it.
    case link(text: String, SafeLink)
}

enum PhoneBlock: Sendable, Equatable {
    case agentText([PhoneRun])
    case agentList([[PhoneRun]])
    case tool(title: String, status: String)
    case turnEnd([String])
    case owner(time: String, text: String)
    case approval(PhoneApproval)
    /// Part 14: the notice of a change of agent, one line across the chat
    /// with its text (CONTRACTS-14.md 9 point 3).
    case agentChanged(String)
}

/// A block of the chat with the identity that the list keeps it by.
struct PhoneChatEntry: Identifiable, Sendable, Equatable {
    var id: String
    var block: PhoneBlock
}

struct PhoneApproval: Sendable, Equatable {
    var detail: String
    var command: String
    var machine: PhoneMachine
    /// The request that a host sent, which the buttons answer
    /// (`ApprovalButtons`, card A716). Nil in the sample: the two buttons of
    /// the approved look, which answer nothing.
    var request: PWApprovalRequested? = nil
    /// The answer to `request` that is on its way
    /// (`PhoneModel.answersOnTheirWay`), or nil. While set, the buttons are
    /// off and the one tapped shows that it is sent (card A716).
    var answering: PhoneApprovalAnswer? = nil
    /// The last answer to `request` failed (`PhoneModel.failedAnswers`): the
    /// card says so under its buttons, which are on (card A716).
    var answerFailed = false
}

struct PhoneChatTab: Identifiable, Sendable, Equatable {
    var id: String
    var title: String
    var state: PhoneAgentState
    var selected: Bool
}

enum PhoneChatSample {
    static let tabs: [PhoneChatTab] = [
        PhoneChatTab(id: "tab-rule", title: "Tie-break rule", state: .needsYou, selected: true),
        PhoneChatTab(id: "tab-review", title: "Review before merge", state: .working, selected: false),
        PhoneChatTab(id: "tab-badge", title: "Tie badge copy", state: .idle, selected: false),
    ]

    static let model = "Opus 5.5"
    static let effort = "Extra high"

    static let blocks: [PhoneChatEntry] = [
        PhoneChatEntry(
            id: "answer",
            block: .agentText([
                .plain("Fixed. "), .code("competitionRank"), .plain(" in "), .file(name: "score-fight.ts", line: 15),
                .plain(
                    " now counts only the people above you, then adds one. Two people at 9,000 are both #1, and the next person is #3."
                ),
            ])),
        PhoneChatEntry(
            id: "changes",
            block: .agentList([
                [.plain("Ties now sort by user id, so the order never jumps between refreshes.")],
                [
                    .plain("Each row has a new "), .code("tiedWith"), .plain(" count. The standings route sends it as "),
                    .code("tied"), .plain(" in "), .file(name: "route.ts", line: 19), .plain("."),
                ],
                [.plain("2 new tests in "), .file(name: "score-fight.test.ts", line: 5), .plain(".")],
            ])),
        PhoneChatEntry(id: "tests", block: .tool(title: "Ran the scoring tests", status: "done")),
        PhoneChatEntry(id: "turn-end", block: .turnEnd(["Opus 5.5", "2:15 PM", "48s"])),
        PhoneChatEntry(
            id: "owner",
            block: .owner(time: "2:21 PM", text: "Nice. Start the dev server so I can check the fight page on my phone.")),
        PhoneChatEntry(
            id: "ask",
            block: .agentText([
                .plain("I want to start the web app on Home Mac. You can open it at "), .code("http://home-mac:3000"),
                .plain(" from your phone."),
            ])),
        PhoneChatEntry(
            id: "approval",
            block: .approval(PhoneApproval(
                detail: "Starts the web app on port 3000.", command: "npm run dev -- --port 3000", machine: .home))),
    ]
}

// MARK: Terminal

struct PhoneTerminalTab: Identifiable, Sendable, Equatable {
    var id: String
    var title: String
    var machine: PhoneMachine
    var selected: Bool
}

enum PhoneTerminalSample {
    static let tabs: [PhoneTerminalTab] = [
        PhoneTerminalTab(id: "term-tests", title: "tests", machine: .home, selected: true),
        PhoneTerminalTab(id: "term-zsh", title: "zsh", machine: .work, selected: false),
    ]

    struct Missing: Error, CustomStringConvertible {
        var name: String
        var description: String { "no fixture file \(name)" }
    }

    private static let log = Logger(subsystem: "dev.pitwall.phone", category: "sample")

    /// The bytes of the test run, with their escape sequences. Read one time.
    /// A read that fails is kept as its error: the screen shows it.
    static let bytes: Result<Data, any Error> = {
        do {
            guard
                let url = Bundle.module.url(forResource: "terminal-tests", withExtension: "ansi", subdirectory: "Fixtures")
            else { throw Missing(name: "terminal-tests.ansi") }
            return .success(try Data(contentsOf: url))
        } catch {
            log.error("The sample terminal could not be read: \(String(describing: error), privacy: .public)")
            return .failure(error)
        }
    }()
}

/// Keys of the key bar, in order.
enum PhoneKey: String, CaseIterable, Sendable {
    case esc, tab, ctrl
    case up = "↑"
    case down = "↓"
    case left = "←"
    case right = "→"

    /// The identifier for UI tests: `key.esc`, `key.up` and so on.
    var identifier: String { "key.\(self)" }

    var isWord: Bool { self == .esc || self == .tab || self == .ctrl }

    var accessibilityLabel: String {
        switch self {
        case .up: "Up"
        case .down: "Down"
        case .left: "Left"
        case .right: "Right"
        case .esc: "Escape"
        case .tab: "Tab"
        case .ctrl: "Control"
        }
    }
}

// MARK: Ideas (card A1001)

/// The ideas of the pictures and of the fixture host: a founder's week of
/// talks and typed notes.
enum PhoneIdeasSample {
    /// The moment of the pictures: Saturday 21 November 2026 at 16:40, here.
    static let now: Date = {
        let parts = DateComponents(year: 2026, month: 11, day: 21, hour: 16, minute: 40)
        return Calendar.current.date(from: parts) ?? Date(timeIntervalSince1970: 1_795_279_200)
    }()

    /// The one idea that waits in the pending file.
    static let pendingID = "7c2af438-d7c5-4a6e-aa04-87cf5c7e00fc"
    /// The idea of the picture of one idea.
    static let leaguesID = "68c33936-b836-4ec9-b221-aeeeb8238287"

    private static func idea(
        _ id: String, minutesAgo: Int, _ source: String, _ title: String, body: String = "", summary: String = "", transcript: [String] = [],
        talk: String = ""
    ) -> PhoneIdea {
        PhoneIdea(
            ideaID: id, title: title, body: body, summary: summary, transcript: transcript.joined(separator: "\n"), source: source,
            createdMs: PhoneIdea.milliseconds(now.addingTimeInterval(-Double(minutesAgo * 60))), talkID: talk)
    }

    static let leaguesTranscript = [
        "Owner: Okay, FitFight. People join, see they're ranked three hundred and fortieth, and never come back.",
        "Agent: So the problem is the first week. What would make a new member feel they can win?",
        "Owner: Small groups. Like eight people at the same level.",
        "Agent: Leagues, then. Do they reset every week or every month?",
        "Owner: Every week. Monday morning. Top two go up, bottom two go down.",
        "Agent: That loop works for Duolingo. The risk is empty leagues in small gyms. How many active members does a gym have?",
        "Owner: Thirty, forty. Fine, we fill leagues across gyms then.",
        "Agent: Saved.",
    ]

    static let ideas: [PhoneIdea] = [
        idea(
            pendingID, minutesAgo: 4, PhoneIdea.Source.voice, "Morning brief read out at 8",
            body: "What finished overnight.\nWhat needs me first.\nWhat failed, and why.",
            summary: "Bastion reads a two-minute brief at 8: what the agents finished overnight, what needs you, what failed."),
        idea(
            leaguesID, minutesAgo: 38, PhoneIdea.Source.voice, "Weekly leagues in FitFight",
            body: "Leagues of eight, matched by level.\nThey reset every Monday: the top two go up, the bottom two go down.\nA new member can win in the first week.\nLeagues fill across gyms when a gym is small.",
            summary: "Small weekly leagues, matched by level, so a new member wins early and comes back. Promotion and relegation every Monday.",
            transcript: leaguesTranscript, talk: PhoneTalksSample.leaguesID),
        idea(
            "b6511554-5db2-4c02-a7a2-ff5c658f11c8", minutesAgo: 2 * 60 + 5, PhoneIdea.Source.voice, "Price per seat, not per agent",
            body: "Teams think in seats.\nAgents are our cost, up to a fair use line.",
            summary: "One price per seat. Agent usage is included up to a fair use line, so nobody counts agents before starting one.",
            talk: PhoneTalksSample.pricingID),
        idea(
            "97de00d8-5c79-4af9-96d3-0a39672f25c4", minutesAgo: 5 * 60 + 12, PhoneIdea.Source.typed, "Pair the phone in the first minute",
            body: "Show the pairing code on the first launch of the Mac app, before any setup."),
        idea(
            "a38768fe-6178-4c5b-aba2-9ad949b10950", minutesAgo: 20 * 60, PhoneIdea.Source.voice, "Pit stop window on the F1 dashboard",
            summary: "Predict the next stop from tyre age and the gaps, and draw the window as a band on the lap chart.",
            talk: PhoneTalksSample.pitID),
        idea(
            "34c3ee5c-e6d5-4c71-97fb-6e12c2ca4bfb", minutesAgo: 26 * 60, PhoneIdea.Source.typed, "Share sheet straight into Ideas",
            body: "A post or a link from any app, one line of comment, saved."),
        idea(
            "aac4e3e8-e13d-4f9a-8fb6-e9151d1f3478", minutesAgo: 31 * 60, PhoneIdea.Source.voice, "Approve from the lock screen",
            summary: "A long press on the notification shows the command with Allow and Deny. No need to open the app.",
            talk: PhoneTalksSample.lockID),
        idea(
            "3751f2c7-d4b3-48a1-a931-2fcfba8772bc", minutesAgo: 3 * 24 * 60, PhoneIdea.Source.voice, "Night shift report as a podcast",
            summary: "Five minutes of audio at 7, made from the night's pull requests, for the drive to work.",
            talk: PhoneTalksSample.podcastID),
        idea(
            "864a02dc-f486-4b93-a836-4f634a1da4cd", minutesAgo: 4 * 24 * 60, PhoneIdea.Source.voice, "Glossary terms as flash cards",
            summary: "Reuse the 212 terms of the Police Nationale glossary for a review mode with spaced repetition."),
        idea(
            "5bdd4ebf-25c3-42b2-9810-3df34e57d112", minutesAgo: 6 * 24 * 60, PhoneIdea.Source.typed, "Strava sync without the API",
            body: "Read the export file that the owner drops in, once a week."),
        idea(
            "fb064c41-f26d-423a-8937-e81182111c9a", minutesAgo: 12 * 24 * 60, PhoneIdea.Source.voice, "Open source the terminal renderer",
            summary: "The renderer is the part other teams ask about. Open it, keep the agent layer closed."),
    ]

    /// The talk of the picture of a talk that runs.
    static let talkLines = [
        "Owner: The brief should also say which pull requests are safe to merge.",
        "Agent: Only when the checks are green and the diff is small. What counts as small for you?",
    ]

    static func values(talk: IdeasTalkValues = .idle, ideas: [PhoneIdea] = ideas) -> IdeasValues {
        IdeasValues(
            host: PhoneSample.host, hostMuted: false, sections: IdeasScreen.sections(ideas, pending: [pendingID], now: now), note: nil,
            talk: talk)
    }

    static var talking: IdeasValues {
        values(talk: IdeasTalkValues(phase: .talking, lines: talkLines, end: nil))
    }

    static var empty: IdeasValues { values(ideas: []) }

    /// Card A1101: the Talks page, after a talk that the agent ended.
    static var talksPage: IdeasValues {
        var values = values(
            talk: IdeasTalkValues(
                phase: .idle, lines: PhoneTalksSample.lastLines, end: .agent, resumable: true, host: PhoneSample.host.name))
        values.talks = TalksPage.sections(PhoneTalksSample.talks, now: now)
        values.page = .talks
        return values
    }

    /// Card A1101: the tab while its host cannot be reached (7.3).
    static var offline: IdeasValues {
        var values = values()
        let host = PhoneSample.host.name
        values.hostMuted = true
        values.stale = true
        values.talk.host = host
        values.talk.unavailable = "Talk needs \(host). " + PairingTexts.hostText(.unreachable, name: host)
        values.talks = TalksPage.sections(PhoneTalksSample.talks, now: now)
        return values
    }

    /// The picture of one idea: the weekly leagues, with its talk.
    static var idea: IdeaValues {
        let leagues = ideas.first { $0.ideaID == leaguesID } ?? ideas[0]
        return IdeaValues.of(
            leagues, pending: false, refused: nil, transcript: .lines(IdeaValues.lines(of: leagues.transcript)), now: now,
            talkStarted: PhoneTalksSample.whole.first { $0.talkID == leagues.talkID }?.started)
    }
}

// MARK: Talks (card A1101)

/// The talks of the pictures and of the fixture host: the talks in which the
/// voice ideas of `PhoneIdeasSample` were said, one of them resumed.
enum PhoneTalksSample {
    static let leaguesID = "c8f1d2a4-6b3e-4f7a-9c21-5e8d7b4a3f10"
    static let pricingID = "4e7a9b2c-1d3f-4a8e-b6c5-2f9e8d7c6b51"
    static let pitID = "a2b4c6d8-e1f3-4a5b-8c7d-9e0f1a2b3c4d"
    static let lockID = "6f1e2d3c-4b5a-4968-a7b6-c5d4e3f2a1b0"
    static let untitledID = "e5d4c3b2-a1f0-4e9d-8c7b-6a5f4e3d2c1b"
    static let podcastID = "9d8c7b6a-5f4e-4d3c-b2a1-0f9e8d7c6b5a"

    /// The last two lines under the Talk button after the talk on pricing.
    static let lastLines = [
        "Owner: Fine. Seats it is, with the fair use line in the terms.",
        "Agent: Noted. I'll keep the question of teams of one for next time.",
    ]

    /// Milliseconds at `minutes` before the moment of the pictures, plus `seconds`.
    private static func at(_ minutes: Double, _ seconds: Double = 0) -> Int64 {
        PhoneIdea.milliseconds(PhoneIdeasSample.now.addingTimeInterval(-minutes * 60 + seconds))
    }

    /// Lines said one after the other from `start`, `gap` seconds apart.
    private static func lines(_ said: [String], part: UInt32, from seq: UInt32, start: Int64, gap: Int64) -> [PhoneTalkLine] {
        said.enumerated().map { index, line in
            let owner = line.hasPrefix("Owner: ")
            return PhoneTalkLine(
                seq: seq + UInt32(index), who: owner ? "owner" : "agent", text: String(line.dropFirst(7)), atMs: start + Int64(index) * gap * 1000,
                part: part)
        }
    }

    private static func idea(_ id: String) -> [PhoneIdea] {
        PhoneIdeasSample.ideas.filter { $0.ideaID == id }.map {
            var idea = $0
            idea.transcript = ""
            return idea
        }
    }

    /// The whole talks, newest first by the start of their last part.
    static let whole: [PhoneTalk] = {
        let leaguesStart = at(50)
        let pricingFirst = at(19 * 60 + 35)
        let pricingSecond = at(2 * 60 + 18)
        let pitStart = at(20 * 60 + 12)
        let lockStart = at(31 * 60 + 9)
        let untitledStart = at(32 * 60 + 35)
        let podcastStart = at(3 * 24 * 60 + 10)
        let pricingOne = [
            "Owner: I keep going back and forth on pricing. Per agent feels fair but it scares people.",
            "Agent: What does a team count when it buys? Agents, or the people who use them?",
            "Owner: People. Nobody knows how many agents they'll run in a month.",
            "Agent: Then a price per agent makes them count before they start one. That's the opposite of what you want.",
            "Owner: True. But our cost is the agents, not the seats.",
            "Agent: Let's sleep on it. Resume this talk when you want to settle it.",
        ]
        // A resumed part opens with the agent's usual first line (CONTRACTS-11.md 3.7).
        let pricingTwo = [
            "Agent: Hey. What are we thinking about?",
            "Owner: Back to pricing. I think it's per seat, with agents included.",
            "Agent: Included without a limit?",
            "Owner: Up to a fair use line. Most teams will never hit it.",
            "Agent: So the line protects your cost, and the seat keeps the price simple. Who does the line hurt?",
            "Owner: A team of one running agents all night. They can buy a second seat.",
            "Agent: Saved. One price per seat, agent usage included up to a fair use line.",
            "Owner: Fine. Seats it is, with the fair use line in the terms.",
            "Agent: Noted. I'll keep the question of teams of one for next time.",
        ]
        let leagues = PhoneTalk(
            talkID: leaguesID, startedMs: leaguesStart, title: "Weekly leagues in FitFight", firstLine: String(PhoneIdeasSample.leaguesTranscript[0].dropFirst(7)),
            ideaCount: 1, lengthMs: 13 * 60_000,
            parts: [
                PhoneTalkPart(
                    part: 1, startedMs: leaguesStart, endedMs: leaguesStart + 13 * 60_000, endReason: .agent,
                    summary: "New FitFight members leave after their first week. Small weekly leagues by level, with promotion and relegation every Monday, give them a race they can win. Small gyms share leagues.")
            ],
            // The idea comes between the last two lines: the agent says "Saved." once it is stored.
            lines: lines(PhoneIdeasSample.leaguesTranscript, part: 1, from: 1, start: leaguesStart + 20_000, gap: 101),
            ideas: idea(PhoneIdeasSample.leaguesID))
        let pricing = PhoneTalk(
            talkID: pricingID, startedMs: pricingFirst, title: "Pricing per seat", firstLine: String(pricingOne[0].dropFirst(7)), ideaCount: 1,
            lengthMs: 30 * 60_000,
            parts: [
                PhoneTalkPart(
                    part: 1, startedMs: pricingFirst, endedMs: pricingFirst + 11 * 60_000, endReason: .stopped,
                    summary: "Per agent pricing makes teams count agents before they start one. The open question was how to cover the cost of agents with a simple price."),
                PhoneTalkPart(
                    part: 2, startedMs: pricingSecond, endedMs: pricingSecond + 19 * 60_000, endReason: .agent,
                    summary: "Settled on one price per seat, with agent usage included up to a fair use line written in the terms."),
            ],
            lines: lines(pricingOne, part: 1, from: 1, start: pricingFirst + 15_000, gap: 100)
                + lines(pricingTwo, part: 2, from: 7, start: pricingSecond + 10_000, gap: 130),
            ideas: idea("b6511554-5db2-4c02-a7a2-ff5c658f11c8"))
        let pit = PhoneTalk(
            talkID: pitID, startedMs: pitStart, title: "Pit stop window", firstLine: "What if the dashboard guessed the next pit stop?", ideaCount: 1,
            lengthMs: 14 * 60_000,
            parts: [
                PhoneTalkPart(
                    part: 1, startedMs: pitStart, endedMs: pitStart + 14 * 60_000, endReason: .agent,
                    summary: "A band on the lap chart that shows when each driver is likely to stop, from tyre age and the gaps around him.")
            ],
            lines: lines(
                [
                    "Owner: What if the dashboard guessed the next pit stop?",
                    "Agent: From what? Tyre age alone is a weak signal.",
                    "Owner: Tyre age and the gaps. If the gap behind is bigger than a stop, he can go.",
                    "Agent: That's the undercut window. Show it as a band on the lap chart, not a number.",
                    "Agent: Saved.",
                ], part: 1, from: 1, start: pitStart + 30_000, gap: 175),
            ideas: idea("a38768fe-6178-4c5b-aba2-9ad949b10950"))
        let lock = PhoneTalk(
            talkID: lockID, startedMs: lockStart, title: "Approve from the lock screen", firstLine: "Approvals take me four taps.", ideaCount: 1,
            lengthMs: 12 * 60_000,
            parts: [
                PhoneTalkPart(
                    part: 1, startedMs: lockStart, endedMs: lockStart + 12 * 60_000, endReason: .agent,
                    summary: "A long press on the notification of an approval shows the command with Allow and Deny.")
            ],
            lines: lines(
                [
                    "Owner: Approvals take me four taps.",
                    "Agent: Where are you when they come?",
                    "Owner: Walking, mostly. The phone is locked.",
                    "Agent: Then answer from the notification. Show the command, Allow and Deny.",
                    "Agent: Saved.",
                ], part: 1, from: 1, start: lockStart + 30_000, gap: 130),
            ideas: idea("aac4e3e8-e13d-4f9a-8fb6-e9151d1f3478"))
        let untitled = PhoneTalk(
            talkID: untitledID, startedMs: untitledStart, title: "", firstLine: "Can the agents open pull requests by themselves at night?",
            ideaCount: 0, lengthMs: 4 * 60_000 + 20_000,
            parts: [PhoneTalkPart(part: 1, startedMs: untitledStart, endedMs: untitledStart + 260_000, endReason: .phoneLost, summary: "")],
            lines: lines(
                [
                    "Owner: Can the agents open pull requests by themselves at night?",
                    "Agent: They can. Who reviews them in the morning?",
                ], part: 1, from: 1, start: untitledStart + 10_000, gap: 40))
        let podcast = PhoneTalk(
            talkID: podcastID, startedMs: podcastStart, title: "Night shift report as a podcast", firstLine: "I never read the night report.",
            ideaCount: 1, lengthMs: 15 * 60_000,
            parts: [
                PhoneTalkPart(
                    part: 1, startedMs: podcastStart, endedMs: podcastStart + 15 * 60_000, endReason: .agent,
                    summary: "Five minutes of audio made from the night's pull requests, ready at 7 for the drive to work.")
            ],
            lines: lines(
                [
                    "Owner: I never read the night report.",
                    "Agent: When would you listen to it instead?",
                    "Owner: In the car at seven.",
                    "Agent: Saved.",
                ], part: 1, from: 1, start: podcastStart + 30_000, gap: 200),
            ideas: idea("3751f2c7-d4b3-48a1-a931-2fcfba8772bc"))
        return [leagues, pricing, pit, lock, untitled, podcast]
    }()

    /// The talks as `list_talks` gives them: the last part only, no lines, no ideas.
    static var talks: [PhoneTalk] {
        whole.map { talk in
            var listed = talk
            listed.parts = talk.parts.suffix(1)
            listed.lines = []
            listed.ideas = []
            return listed
        }
    }

    /// The picture of one talk: the one on pricing, resumed once.
    static var talkValues: TalkValues {
        let pricing = whole.first { $0.talkID == pricingID } ?? whole[0]
        return TalkValues.of(pricing, content: .parts(pricing.timeline), resume: .ready, now: PhoneIdeasSample.now)
    }
}

/// The voices of the pictures and of the fixture host, as `list_voices`
/// gives them. The fixture plays no preview: it calls nothing outside.
enum PhoneVoicesSample {
    static let voices: [PhoneVoice] = [
        PhoneVoice(voiceID: Limits.voiceDefaultID, name: Limits.voiceDefaultName, description: "Warm, clear and calm. American English.", preview: ""),
        PhoneVoice(voiceID: "JBFqnCBsd6RMkjVDRZzb", name: "George", description: "A warm, mature voice. British English.", preview: ""),
        PhoneVoice(voiceID: "XB0fDUnXU5powFXDhCwa", name: "Charlotte", description: "Soft and confident. Swedish accent.", preview: ""),
        PhoneVoice(voiceID: "onwK4e9ZLuTAKqWW03F9", name: "Daniel", description: "Steady, like a news anchor. British English.", preview: ""),
        PhoneVoice(voiceID: "EXAVITQu4vr4xnSDxMaL", name: "Sarah", description: "Young and bright. American English.", preview: ""),
        PhoneVoice(voiceID: "TX3LPaxmHKxFdv7VOQHJ", name: "Liam", description: "Energetic and direct. American English.", preview: ""),
        PhoneVoice(voiceID: "pFZP5JQG7iQjIQuC4Bku", name: "Lily", description: "Velvety and slow. British English.", preview: ""),
        PhoneVoice(voiceID: "nPczCjzI2devNBz1zQrb", name: "Brian", description: "Deep and calm. American English.", preview: ""),
    ]

    /// The picture of the Voice sheet.
    static var sheet: VoiceSheetValues {
        VoiceSheetValues(
            music: .more, voiceID: Limits.voiceDefaultID, voiceName: Limits.voiceDefaultName, voices: voices, list: .loaded, ready: true,
            host: PhoneSample.host.name, failure: nil)
    }
}

// MARK: Photos and links (card A1501)

/// The ideas with photos and a link, of the pictures and of the fixture
/// host (CONTRACTS-15.md 4.4 to 4.6): an X post shared with a note, then
/// edited with a screenshot, a whiteboard and a chart; a link shared alone;
/// and an idea that holds as many photos as it can.
enum PhoneIdeaPhotosSample {
    static let tvID = "e7a1c3d5-2b4f-4c6e-9a8b-1d3f5e7a9c2b"
    static let streakID = "c4e8a2b6-0d1f-4e3a-8b5c-7d9e1f3a5b7c"
    static let fullID = "b2d4f6a8-1c3e-4a5b-9d7f-0e2a4c6e8a1b"

    /// The three pictures, by the place of a photo in an idea.
    static let images: [CGImage?] = [IdeaSampleImages.league, IdeaSampleImages.whiteboard, IdeaSampleImages.chart]

    /// The size of the JPEG of each picture.
    private static let sizes: [Int] = jpegs.map { $0?.count ?? 0 }

    /// The photo `index` of an idea: its ID, and the shape of its picture.
    private static func photo(_ index: Int, of idea: String) -> PhoneIdeaPhoto {
        let image = images[index % images.count]
        return PhoneIdeaPhoto(
            photoID: photoID(index, of: idea), width: image?.width ?? 1, height: image?.height ?? 1, bytes: sizes[index % sizes.count])
    }

    /// A lower-case UUID made from the idea and the place.
    static func photoID(_ index: Int, of idea: String) -> String {
        String(idea.dropLast(4)) + String(format: "%04x", index + 1)
    }

    /// The picture of a sample photo ID, or nil for another ID.
    static func image(of photoID: String) -> CGImage? {
        for idea in [tvID, fullID] {
            for index in 0..<Limits.ideaPhotosMax where photoID == self.photoID(index, of: idea) {
                return images[index % images.count]
            }
        }
        return nil
    }

    private static func at(minutesAgo: Double) -> Int64 {
        PhoneIdea.milliseconds(PhoneIdeasSample.now.addingTimeInterval(-minutesAgo * 60))
    }

    static let tv = PhoneIdea(
        ideaID: tvID, title: "League table on the gym TV",
        body: "Show this week's league on the screen by the front desk.\nMembers see their name move up during the class.\nA QR code under the table joins the league.",
        summary: "", transcript: "", source: PhoneIdea.Source.shared, createdMs: at(minutesAgo: 2 * 60 + 20), talkID: "",
        url: "https://x.com/fitfight/status/1859302214567890123", editedMs: at(minutesAgo: 25),
        photos: (0..<3).map { photo($0, of: tvID) })

    static let streak = PhoneIdea(
        ideaID: streakID, title: "Streak freeze, as Duolingo does",
        body: "Members keep their streak when they miss one day a week. Sell extra freezes in the shop.", summary: "", transcript: "",
        source: PhoneIdea.Source.shared, createdMs: at(minutesAgo: 3 * 60 + 40), url: "https://x.com/gymgrowth/status/1858411099123456789")

    static let full = PhoneIdea(
        ideaID: fullID, title: "Front desks of the ten gyms", body: "Where a screen fits, and who looks at it.", summary: "", transcript: "",
        source: PhoneIdea.Source.typed, createdMs: at(minutesAgo: 27 * 60), photos: (0..<Limits.ideaPhotosMax).map { photo($0, of: fullID) })

    /// The ideas of the list with photos and links: the sample ideas and these three.
    static var ideas: [PhoneIdea] { [tv, streak, full] + PhoneIdeasSample.ideas }

    /// The JPEG of each picture, drawn once.
    private static let jpegs: [Data?] = images.map(IdeaSampleImages.jpeg)

    /// The JPEG of a sample photo ID, as the fixture host sends it.
    static func jpeg(of photoID: String) -> Data? {
        for idea in [tvID, fullID] {
            for index in 0..<Limits.ideaPhotosMax where photoID == self.photoID(index, of: idea) {
                return jpegs[index % jpegs.count]
            }
        }
        return nil
    }

    /// The tile of a sample photo with its picture.
    static func tile(_ photo: PhoneIdeaPhoto) -> IdeaPhotoTile {
        IdeaPhotoTile(
            id: photo.photoID, width: photo.width, height: photo.height, picture: image(of: photo.photoID).map(PhotoPicture.init))
    }

    /// A cache that holds the sample pictures, for the editor.
    @MainActor static func cache() -> IdeaPhotoCache {
        let cache = IdeaPhotoCache(bytes: { photoID in
            guard let data = IdeaSampleImages.jpeg(image(of: photoID)) else { throw IdeaPhotoError.unreadable }
            return data
        })
        for idea in [tv, full] {
            for photo in idea.photos {
                if let image = image(of: photo.photoID) {
                    cache.keep(PhotoPicture(image: image), photo.photoID, .thumb)
                    cache.keep(PhotoPicture(image: image), photo.photoID, .full)
                }
            }
        }
        return cache
    }

    /// The folder of the pictures' editors: nothing is written to it.
    static var files: IdeaPhotoFiles {
        IdeaPhotoFiles(url: FileManager.default.temporaryDirectory.appendingPathComponent("bastion-sample-photos", isDirectory: true))
    }

    /// The Ideas tab with photos and links (4.5).
    static var list: IdeasValues {
        var values = PhoneIdeasSample.values()
        values.sections = IdeasScreen.sections(ideas, pending: [PhoneIdeasSample.pendingID], now: PhoneIdeasSample.now, tile: tile)
        return values
    }

    /// The screen of the idea with photos and a link (4.4).
    static var idea: IdeaValues {
        IdeaValues.of(tv, pending: false, refused: nil, transcript: .lines([]), now: PhoneIdeasSample.now, photos: tv.photos.map(tile))
    }

    /// The viewer on the first photo of that idea.
    static var viewer: IdeaPhotoViewerValues {
        IdeaPhotoViewerValues(photos: tv.photos.map(tile), start: 0)
    }

    /// The screenshot of the card: the Ideas tab, as the owner saw it (on
    /// the Mac, drawn as the pictures draw it; else the league).
    @MainActor static let screenshot: PhotoPicture? = {
        #if os(macOS)
        do {
            let png = try PhoneSnapshot.png(drawing: IdeasScreen(values: PhoneIdeasSample.values()).phoneTabBar(.ideas))
            if let source = CGImageSourceCreateWithData(png as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                return PhotoPicture(image: image)
            }
        } catch {
            ideasLog.error("the sample screenshot did not draw: \(String(describing: error), privacy: .public)")
        }
        #endif
        return IdeaSampleImages.league.map(PhotoPicture.init)
    }()

    /// The Add to an idea sheet over the Ideas tab.
    @MainActor static var addToIdea: AddToIdeaValues {
        AddToIdeaValues.of(ideas, now: PhoneIdeasSample.now, shot: screenshot, tile: tile)
    }
}
