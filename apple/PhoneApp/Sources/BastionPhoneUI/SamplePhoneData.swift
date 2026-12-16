import ImageIO
import BastionKit
import SwiftUI
import os

// Sample data of card A701: plain Swift values. A later card replaces them
// with the stores of BastionKit.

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
    /// Part 30 (CONTRACTS-30.md section 3): how much Chief does there, as
    /// `WorkspaceLevels.level` reads it. The row shows Chief's mark at
    /// "Chief drafts" (outlined) and "Chief steers" (11.1 rule 5).
    var level: BNWorkspaceLevel = .youSteer
    var projectFace: ProjectFace?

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
            ageSeconds: 14 * 60, added: 0, removed: 0, machine: .work, created: 7, level: .chiefDrafts),
        PhoneWorkspace(
            id: "ws-strava", name: "Strava TOS workaround", branch: "bern/strava-tos", folder: "strava-tos", group: .inProgress, state: .working,
            detail: "Reading the terms for the sync",
            ageSeconds: 3 * 60, added: 12, removed: 0, machine: .work, created: 8),
        PhoneWorkspace(
            id: "ws-ide", name: "IDE rebuild", branch: "bern/ide-rebuild", folder: "ide-rebuild", group: .inProgress, state: .working,
            detail: "Running the scoring tests",
            ageSeconds: 2 * 60, added: 418, removed: 96, machine: .home, created: 9, level: .chiefSteers),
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
    /// Thoughts and tool calls that follow each other, as one pill (`PhoneStepGroup`): its title, "running",
    /// "failed" or "done", and its steps.
    case tool(title: String, status: String, steps: [PhoneStep] = [])
    case turnEnd([String])
    case owner(time: String, text: String)
    case approval(PhoneApproval)
    /// Part 30: a prompt that the owner did not write (10.3 rule 4).
    case authored(PhoneAuthored)
}

/// Part 30 (CONTRACTS-30.md 10.3 rule 4, 11.1 rule 4). A prompt of Chief,
/// of Bastion, of the command line, of an agent or of the voice agent: its
/// author's name over its bubble, and its text without the engine's first
/// line (5.2). A voice message keeps the engine's lines, dimmed as heads of
/// its two parts: the owner's words, then the voice agent's reading of them
/// (2.1). A wake in a thread is folded to its first event, with the count of
/// the others.
struct PhoneAuthored: Sendable, Equatable {
    /// A part of the text, under a dimmed line of the engine or none.
    struct Part: Sendable, Equatable {
        var head: String?
        var text: String
    }

    var author: PromptAuthor
    var time: String
    var parts: [Part]
    /// A wake in a thread: one event a line, oldest first. Empty for any other prompt.
    var events: [String] = []

    /// The whole text as drawn, for VoiceOver and the tests.
    var text: String { parts.flatMap { [$0.head, $0.text].compactMap { $0 } }.joined(separator: "\n") }

    /// The line between the two parts of a voice message (2.1).
    static let voiceReading = "The voice agent's message (its reading of them, not his words):"

    /// The prompt as the chat draws it, from its whole text: `thread` says
    /// that the chat is a thread of Chief, where a prompt of Bastion is a wake.
    static func of(_ author: PromptAuthor, time: String, text whole: String, thread: Bool) -> PhoneAuthored {
        if let (head, rest) = author.head(of: whole) {
            // The fences of the two blocks only keep one text from closing the other: every word stays.
            let lines = rest.components(separatedBy: "\n").filter { line in
                let mark = line.trimmingCharacters(in: .whitespaces)
                return !(mark.count >= 3 && mark.allSatisfy { $0 == "`" })
            }
            let trimmed: (ArraySlice<String>) -> String = { $0.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let split = lines.firstIndex(of: voiceReading) else {
                return PhoneAuthored(author: author, time: time, parts: [Part(head: head, text: trimmed(lines[...]))])
            }
            return PhoneAuthored(
                author: author, time: time,
                parts: [Part(head: head, text: trimmed(lines[..<split])), Part(head: voiceReading, text: trimmed(lines[(split + 1)...]))])
        }
        let text = author.text(whole)
        let events = thread && author == .bastion ? text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.allSatisfy(\.isWhitespace) } : []
        return PhoneAuthored(author: author, time: time, parts: [Part(head: nil, text: text)], events: events.count > 1 ? events : [])
    }
}

/// A block of the chat with the identity that the list keeps it by.
struct PhoneChatEntry: Identifiable, Sendable, Equatable {
    static let timesKey = "phone.chat.times"

    var id: String
    var block: PhoneBlock
    var commandApprovals: [String: ChatCommandApproval] = [:]
    var reply: String?
    var artifactPaths: [String] = []
    var turnEnd: TurnEndRow?
    var hasPromptTime = true
}

struct PhoneApproval: Sendable, Equatable {
    var detail: String
    var command: String
    var machine: PhoneMachine
    /// The request that a host sent, which the buttons answer
    /// (`ApprovalButtons`, card A716). Nil in the sample: the two buttons of
    /// the approved look, which answer nothing.
    var request: BNApprovalRequested? = nil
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
    var activity: Date?
    var preview: String?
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

    private static let log = Logger(subsystem: "com.marclamy.bastion", category: "sample")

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
            host: PhoneSample.host.name, failure: nil, dictation: PhoneDictationSample.setting, dictationList: .loaded)
    }
}

/// Card A2803: the mic of a chat in the pictures, and the dictation choices
/// of the pictures and of the fixture host (CONTRACTS-28.md 1).
enum PhoneDictationSample {
    /// The menu of a host with Azure and OpenRouter in its vault.
    static let choices: [PhoneVoiceChoice] = [
        PhoneVoiceChoice(
            id: "azure", label: "Azure Speech", group: "Microsoft Azure", note: "words as you speak, English and French, about $1 an hour"),
        PhoneVoiceChoice(
            id: "openrouter:microsoft/mai-transcribe-2", label: "MAI-Transcribe 2", group: "OpenRouter",
            note: "words when you stop, in about 0.7 s, $0.10 an hour"),
        PhoneVoiceChoice(
            id: "openrouter:openai/gpt-transcribe", label: "GPT Transcribe", group: "OpenRouter", note: "words when you stop, in about 1.1 s, $0.27 an hour"),
        PhoneVoiceChoice(
            id: "openrouter:mistralai/voxtral-small-transcribe-3-0", label: "Voxtral Small Transcribe 3", group: "OpenRouter",
            note: "words when you stop, in about 1.2 s, $0.24 an hour"),
        PhoneVoiceChoice(id: "openrouter:elevenlabs/scribe-v2", label: "Scribe v2", group: "OpenRouter", note: "words when you stop, in about 0.9 s, $0.22 an hour"),
        PhoneVoiceChoice(
            id: "openrouter:openai/gpt-4o-mini-transcribe", label: "GPT-4o mini Transcribe", group: "OpenRouter",
            note: "words when you stop, in about 0.9 s, $0.11 an hour"),
        PhoneVoiceChoice(
            id: "openrouter:openai/whisper-large-v3-turbo", label: "Whisper Large v3 Turbo", group: "OpenRouter",
            note: "words when you stop, in about 1.5 s, $0.05 an hour"),
    ]

    /// The setting of the pictures: MAI-Transcribe 2.
    static let setting = PhoneDictationSetting(chosen: choices[1].id, choices: choices)

    /// The voice agent of the fixture host, as `read_voice_agent` gives it:
    /// only its dictation slot is filled.
    static func agent(dictation: String) -> BNVoiceAgent {
        var agent = BNVoiceAgent()
        agent.dictation = choices.contains { $0.id == dictation } ? dictation : choices[0].id
        agent.dictationChoices = choices.map { choice in
            var item = BNVoiceChoice()
            item.id = choice.id
            item.label = choice.label
            item.group = choice.group
            item.note = choice.note
            return item
        }
        return agent
    }

    /// What the owner said so far, as the field shows it.
    static let said = "Keep head to head as the first tie-break, then goal difference"
    static let whole = said + ". Add a test where three teams end on the same points."

    /// A voice that speaks, pauses and speaks again: the levels of the last
    /// few seconds, oldest first.
    static let wave: [Float] = [
        0.12, 0.1, 0.14, 0.31, 0.52, 0.68, 0.47, 0.36, 0.58, 0.74, 0.55, 0.29, 0.16, 0.12, 0.4, 0.63, 0.79, 0.6, 0.42, 0.57,
        0.38, 0.24, 0.15, 0.12, 0.11, 0.14, 0.44, 0.69, 0.51, 0.73, 0.84, 0.62, 0.35, 0.49, 0.71, 0.46, 0.27, 0.19, 0.33, 0.61,
        0.76, 0.5, 0.37, 0.66, 0.54, 0.3,
    ]

    /// The text of the field and the look of the dictation of `screen`.
    static func picture(of screen: PhoneScreen) -> (text: String, look: DictationPicture)? {
        switch screen {
        case .chatDictating: (said, DictationPicture(phase: .listening, wave: wave, seconds: 12))
        case .chatTranscribing: (whole, DictationPicture(phase: .finishing, seconds: 16))
        case .chatDictateError:
            (said, DictationPicture(phase: .idle, failure: "The connection to the host ended. The words until then are in the text."))
        default: nil
        }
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

// MARK: Posts of X, Build it and Asks (card A1803)

/// The posts bookmarked on X and the asks of the pictures and of the fixture
/// host (CONTRACTS-18.md 7): the posts of the design
/// (`testing-ui/app/dashboard/pages/bookmarks.tsx`) as X sends them, with a
/// photo, four photos, a video, a GIF, and a long post that quotes another;
/// three folders; and five asks, one in each state.
enum PhoneXSample {
    private struct Author {
        var id: String
        var name: String
        var username: String
        /// X's `verified_type`; nil for an account with no check.
        var verified: String?

        var json: [String: Any] {
            var user: [String: Any] = [
                "id": id, "name": name, "username": username, "verified": verified != nil, "protected": false,
                "profile_image_url": "https://pbs.twimg.com/profile_images/\(id.suffix(8))/\(username)_normal.jpg",
            ]
            user["verified_type"] = verified ?? "none"
            return user
        }
    }

    private static let sam = Author(id: "1491011223344556677", name: "Sam Rivera", username: "samrivera", verified: "blue")
    private static let lena = Author(id: "1513344556677889900", name: "Lena Ortiz", username: "lenaortiz_dev", verified: "business")
    private static let yuki = Author(id: "1502233445566778899", name: "Yuki Tanaka", username: "yukitanaka")
    private static let clara = Author(id: "1535566778899001122", name: "Clara Mendes", username: "claramendes")
    private static let mara = Author(id: "1546677889900112233", name: "Mara Lindqvist", username: "maralindqvist", verified: "blue")
    private static let jonas = Author(id: "1557788990011223344", name: "Jonas Weber", username: "jonasweber")
    private static let noah = Author(id: "1568899001122334455", name: "Noah Brandt", username: "noahbrandt")

    /// A photo, a video or a GIF of a post, and the picture that shows it.
    private struct Medium {
        var key: String
        var kind: String
        var width: Int
        var height: Int
        var durationMs = 0
        var alt = ""

        var json: [String: Any] {
            var item: [String: Any] = ["media_key": key, "type": kind, "width": width, "height": height]
            if kind == "photo" {
                item["url"] = "https://pbs.twimg.com/media/\(key).jpg"
                if !alt.isEmpty { item["alt_text"] = alt }
            } else {
                item["preview_image_url"] = "https://pbs.twimg.com/\(kind == "video" ? "amplify_video_thumb" : "tweet_video_thumb")/\(key).jpg"
                item["variants"] = kind == "video"
                    ? [
                        ["content_type": "application/x-mpegURL", "url": "https://video.twimg.com/amplify_video/\(key)/pl/playlist.m3u8"],
                        ["content_type": "video/mp4", "bit_rate": 832_000, "url": "https://video.twimg.com/amplify_video/\(key)/vid/avc1/640x360/low.mp4"],
                        ["content_type": "video/mp4", "bit_rate": 10_368_000, "url": "https://video.twimg.com/amplify_video/\(key)/vid/avc1/1920x1080/high.mp4"],
                    ]
                    : [["content_type": "video/mp4", "bit_rate": 0, "url": "https://video.twimg.com/tweet_video/\(key).mp4"]]
                if durationMs > 0 { item["duration_ms"] = durationMs }
            }
            return item
        }
    }

    /// One post of the samples, and how the host keeps it.
    private struct Sample {
        var id: String
        var author: Author
        /// When it was posted and when it was saved, in minutes before `now`.
        var posted: Double
        var saved: Double
        var text: String
        /// The long text (`note_post`), when the post has one.
        var note: String? = nil
        /// Links of the text: the `t.co` address in the text, where it goes, and what X shows.
        var links: [(tco: String, url: String, shown: String)] = []
        var media: [Medium] = []
        /// X's link to the first medium, at the end of the text.
        var mediaLink: String? = nil
        var quoted: (id: String, author: Author, tco: String)? = nil
        var metrics: [Int]
        var folders: [String] = []
        var seq: Int64
    }

    static let agents = "1846571234567890001"
    static let design = "1846571234567890002"
    static let infra = "1846571234567890003"

    /// The posts quoted by others: not bookmarked themselves.
    private static let cpuPost = (
        id: "2123700000000000042",
        text: "Our Postgres CPU after one index. Same traffic, same instance. https://t.co/Cpu1ndexAb",
        medium: Medium(key: "3_2123699990000000042", kind: "photo", width: 1600, height: 900, alt: "CPU of db-primary, from 88 % to 22 %"))

    private static let longText = """
        We cut our Postgres bill by 58% in a week. No new database, no rewrite.

        What we did, in order:
        1. pg_stat_statements for a day. Three queries were 71% of the load.
        2. The one index we forgot, on payments (account_id, created_at). CPU went from 88% to 22%.
        3. A pool in front (PgBouncer, transaction mode): 400 connections became 40.
        4. A read replica for the dashboards, a third of all reads.
        5. Then one size down on the primary.

        We had been told to shard. We did not need to.

        The queries and the numbers: https://t.co/PgL0ngR3ad

        Thanks @noahbrandt for the push. #postgres #supabase https://t.co/Qu0teMara1
        """

    private static let samples: [Sample] = [
        Sample(
            id: "2124171199002345472", author: sam, posted: 3 * 60, saved: 12,
            text: "Claude Code hooks can stop a git push before it happens.\n12 lines in settings.json, and no agent of ours has force-pushed since.",
            metrics: [41, 186, 1_900, 12, 734, 112_000], folders: [agents], seq: 108),
        Sample(
            id: "2124118306529101824", author: lena, posted: 5 * 60, saved: 70,
            text: "We stopped merging what one agent wrote alone.\nA second agent, with no memory of the first, reads the diff and says what it would reject. It caught 9 of our last 30 bad merges. https://t.co/R3v1ewDem0",
            media: [Medium(key: "13_2124118290011223344", kind: "video", width: 1920, height: 1080, durationMs: 42_033)],
            mediaLink: "https://t.co/R3v1ewDem0", metrics: [203, 1_100, 8_400, 96, 5_100, 1_200_000], folders: [agents], seq: 107),
        Sample(
            id: "2124160442118455296", author: yuki, posted: 9 * 60, saved: 3 * 60,
            text: "Design tokens straight from Figma variables into Tailwind 4, with one script and no plugin. https://t.co/Ph0t0AbCdE",
            media: [Medium(key: "3_2124160430001112223", kind: "photo", width: 1600, height: 1000, alt: "Figma variables beside the @theme block of app.css")],
            mediaLink: "https://t.co/Ph0t0AbCdE", metrics: [12, 64, 702, 3, 210, 38_000], folders: [design], seq: 106),
        Sample(
            id: "2123790123488317440", author: clara, posted: 26 * 60, saved: 7 * 60,
            text: "A paging carousel in SwiftUI is 4 lines now: view-aligned scroll targets, and containerRelativeFrame for the width of a card.\nThe four cards of the app we shipped with it: https://t.co/C4rous3l00",
            media: (1...4).map { Medium(key: "3_212379010000000000\($0)", kind: "photo", width: 1200, height: 900) },
            mediaLink: "https://t.co/C4rous3l00", metrics: [27, 148, 2_300, 9, 1_400, 97_000], folders: [design], seq: 105),
        Sample(
            id: "2123877010265882624", author: mara, posted: 2 * 24 * 60 + 30, saved: 22 * 60,
            text: String(longText.prefix(272)) + "…", note: longText,
            links: [("https://t.co/PgL0ngR3ad", "https://github.com/maralindqvist/pg-bill", "github.com/maralindqvist/pg-…")],
            quoted: (cpuPost.id, noah, "https://t.co/Qu0teMara1"), metrics: [96, 540, 4_700, 88, 3_900, 402_000], folders: [infra], seq: 104),
        Sample(
            id: "2123020566781374464", author: jonas, posted: 9 * 24 * 60, saved: 2 * 24 * 60,
            text: "Any OpenAPI file into an MCP server, in one command.\nEvery route becomes a tool, with its schema and its errors.\n\nhttps://t.co/0penAp1Mcp",
            links: [("https://t.co/0penAp1Mcp", "https://github.com/jonasweber/openapi-mcp", "github.com/jonasweber/openapi…")],
            metrics: [58, 412, 3_600, 31, 2_200, 251_000], folders: [agents], seq: 103),
        Sample(
            id: "2123500000000000016", author: yuki, posted: 3 * 24 * 60 + 90, saved: 3 * 24 * 60 + 30,
            text: "When the gate goes green on the first try https://t.co/G1fGreen01",
            media: [Medium(key: "16_2123499999999990001", kind: "animated_gif", width: 480, height: 270)],
            mediaLink: "https://t.co/G1fGreen01", metrics: [5, 31, 480, 1, 40, 22_000], seq: 102),
        Sample(
            id: "2123300000000000007", author: noah, posted: 6 * 24 * 60, saved: 5 * 24 * 60,
            text: "supabase-js 2.81 refreshes the session in the background on React Native.\nNo more users logged out after a night with the app closed.",
            metrics: [18, 97, 1_200, 4, 610, 61_000], folders: [infra], seq: 101),
    ]

    // MARK: The JSON, as the host keeps it (4.2)

    private static func iso(minutesAgo: Double, now: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: now.addingTimeInterval(-minutesAgo * 60))
    }

    private static func ms(minutesAgo: Double, now: Date) -> Int64 {
        PhoneIdea.milliseconds(now.addingTimeInterval(-minutesAgo * 60))
    }

    /// The place of `part` in `text`, in Unicode scalars, as X counts.
    private static func place(_ part: String, in text: String) -> (start: Int, end: Int)? {
        guard let range = text.range(of: part) else { return nil }
        let start = text.unicodeScalars.distance(from: text.unicodeScalars.startIndex, to: range.lowerBound)
        return (start, start + part.unicodeScalars.count)
    }

    /// `entities` of `text`: its links, `@names` and `#tags`.
    private static func entities(_ text: String, _ sample: Sample) -> [String: Any] {
        var urls: [[String: Any]] = []
        for link in sample.links {
            guard let at = place(link.tco, in: text) else { continue }
            urls.append(["start": at.start, "end": at.end, "url": link.tco, "expanded_url": link.url, "display_url": link.shown])
        }
        if let tco = sample.mediaLink, let at = place(tco, in: text), let first = sample.media.first {
            let kind = first.kind == "video" ? "video" : "photo"
            urls.append([
                "start": at.start, "end": at.end, "url": tco, "media_key": first.key, "display_url": "pic.x.com/\(tco.suffix(10))",
                "expanded_url": "https://x.com/\(sample.author.username)/status/\(sample.id)/\(kind)/1",
            ])
        }
        if let quoted = sample.quoted, let at = place(quoted.tco, in: text) {
            urls.append([
                "start": at.start, "end": at.end, "url": quoted.tco, "display_url": "x.com/\(quoted.author.username)/s…",
                "expanded_url": "https://x.com/\(quoted.author.username)/status/\(quoted.id)",
            ])
        }
        var entities: [String: Any] = ["urls": urls]
        let mentions = text.split(whereSeparator: { $0.isWhitespace }).filter { $0.hasPrefix("@") && $0.count > 1 }
        entities["mentions"] = mentions.compactMap { word -> [String: Any]? in
            let name = String(word.dropFirst()).trimmingCharacters(in: .punctuationCharacters)
            guard let at = place("@" + name, in: text) else { return nil }
            return ["start": at.start, "end": at.end, "username": name]
        }
        let tags = text.split(whereSeparator: { $0.isWhitespace }).filter { $0.hasPrefix("#") && $0.count > 1 }
        entities["hashtags"] = tags.compactMap { word -> [String: Any]? in
            let tag = String(word.dropFirst())
            guard let at = place("#" + tag, in: text) else { return nil }
            return ["start": at.start, "end": at.end, "tag": tag]
        }
        return entities
    }

    private static func metrics(_ counts: [Int]) -> [String: Any] {
        [
            "reply_count": counts[0], "repost_count": counts[1], "like_count": counts[2], "quote_count": counts[3],
            "bookmark_count": counts[4], "impression_count": counts[5],
        ]
    }

    /// The document of one post: `{"data": …, "includes": …}`.
    private static func json(_ sample: Sample, now: Date) -> String {
        var post: [String: Any] = [
            "id": sample.id, "author_id": sample.author.id, "created_at": iso(minutesAgo: sample.posted, now: now), "text": sample.text, "lang": "en",
            "conversation_id": sample.id, "edit_history_post_ids": [sample.id], "public_metrics": metrics(sample.metrics),
            "entities": entities(sample.text, sample), "possibly_sensitive": false,
        ]
        if let note = sample.note { post["note_post"] = ["text": note, "entities": entities(note, sample)] }
        if !sample.media.isEmpty { post["attachments"] = ["media_keys": sample.media.map(\.key)] }
        var users = [sample.author.json]
        var media = sample.media.map(\.json)
        var posts: [[String: Any]] = []
        if let quoted = sample.quoted {
            post["referenced_posts"] = [["type": "quoted", "id": quoted.id]]
            users.append(quoted.author.json)
            media.append(cpuPost.medium.json)
            let quotedEntity: [String: Any] = [
                "start": 63, "end": 86, "url": "https://t.co/Cpu1ndexAb", "media_key": cpuPost.medium.key, "display_url": "pic.x.com/Cpu1ndexAb",
                "expanded_url": "https://x.com/\(quoted.author.username)/status/\(quoted.id)/photo/1",
            ]
            posts.append([
                "id": quoted.id, "author_id": quoted.author.id, "created_at": iso(minutesAgo: sample.posted + 18 * 60, now: now), "text": cpuPost.text,
                "attachments": ["media_keys": [cpuPost.medium.key]], "entities": ["urls": [quotedEntity]],
                "public_metrics": metrics([64, 210, 2_900, 140, 1_800, 330_000]),
            ])
        }
        var includes: [String: Any] = ["users": users]
        if !media.isEmpty { includes["media"] = media }
        if !posts.isEmpty { includes["posts"] = posts }
        let document: [String: Any] = ["data": post, "includes": includes]
        guard let data = try? JSONSerialization.data(withJSONObject: document, options: [.sortedKeys]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: What the host answers

    /// The posts as `list_x_posts` gives them at `now`, the newest bookmark
    /// first, every medium downloaded.
    static func listed(now: Date = PhoneIdeasSample.now) -> [BNXPost] {
        samples.map { listed($0, now: now) }
    }

    private static func listed(_ sample: Sample, now: Date) -> BNXPost {
        var post = BNXPost()
        post.postID = sample.id
        post.json = json(sample, now: now)
        post.savedMs = ms(minutesAgo: sample.saved, now: now)
        post.seq = sample.seq
        post.folderIds = sample.folders
        post.media = sample.media.map { medium in
            var item = BNXMedia()
            item.mediaKey = medium.key
            item.state = "stored"
            item.bytes = UInt64(jpeg(of: medium.key, preview: medium.kind != "photo")?.count ?? 0)
            return item
        }
        return post
    }

    static var folders: [BNXFolder] {
        [(agents, "Agents"), (design, "Design"), (infra, "Infra")].map { id, name in
            var folder = BNXFolder()
            folder.folderID = id
            folder.name = name
            folder.count = UInt32(samples.filter { $0.folders.contains(id) }.count)
            return folder
        }
    }

    /// Signed in, after a sync that read three new posts 12 minutes before `now`.
    static func account(now: Date = PhoneIdeasSample.now) -> BNXAccount {
        var account = BNXAccount()
        account.clientIDSet = true
        account.signedIn = true
        account.userID = "1400000000000000001"
        account.username = "marcbuilds"
        account.name = "Marc"
        account.lastSyncMs = ms(minutesAgo: 12, now: now)
        account.lastSyncNew = 3
        account.lastSyncReads = 4
        account.postCount = UInt32(samples.count)
        return account
    }

    static func page(now: Date = PhoneIdeasSample.now) -> BNXPosts {
        var page = BNXPosts()
        page.posts = listed(now: now)
        page.folders = folders
        page.account = account(now: now)
        return page
    }

    /// The picture of a picture ID of `XPictureID`, or nil for another ID.
    static func image(of id: String) -> CGImage? {
        guard let bar = id.firstIndex(of: "|") else { return nil }
        let value = String(id[id.index(after: bar)...])
        if id.hasPrefix("avatar|") {
            let file = URL(string: value)?.lastPathComponent ?? ""
            return XSampleImages.avatar(String(file.prefix { $0 != "." }).replacingOccurrences(of: "_400x400", with: ""))
        }
        return image(ofMedium: value)
    }

    private static func image(ofMedium key: String) -> CGImage? {
        switch key {
        case "13_2124118290011223344": XSampleImages.review
        case "3_2124160430001112223": XSampleImages.tokens
        case "16_2123499999999990001": XSampleImages.checks
        case cpuPost.medium.key: XSampleImages.cpu
        default: key.hasPrefix("3_212379010000000000") ? XSampleImages.carousel[(Int(String(key.suffix(1))) ?? 1) - 1] : nil
        }
    }

    /// The JPEG of a medium, as the fixture host sends it with `read_x_media`.
    static func jpeg(of key: String, preview: Bool) -> Data? {
        XSampleImages.jpeg(image(ofMedium: key))
    }

    /// A tile with its picture, as the screens draw it once loaded.
    static func tile(_ id: String, _ width: Int, _ height: Int, _: PhotoSize) -> IdeaPhotoTile {
        IdeaPhotoTile(id: id, width: width, height: height, picture: image(of: id).map(PhotoPicture.init))
    }

    static var posts: [PhoneXPost] { listed().compactMap(PhoneXPost.init) }

    static var phoneFolders: [PhoneXFolder] { folders.map { PhoneXFolder(id: $0.folderID, name: $0.name, count: Int($0.count)) } }

    // MARK: Build it and Asks

    /// The projects, agents and workspaces of the ideas host.
    static var work: WorkState {
        var work = WorkState()
        work.projects = [("p-blend", "blend"), ("p-fitfight", "fitfight"), ("p-glossary", "glossary"), ("p-ide", "ide"), ("p-tie-break", "tie-break")]
            .map { id, name in
                var project = BNProject()
                project.projectID = id
                project.name = name
                project.kind = .git
                return project
            }
        work.agents = [("claude", "Claude Code", BNAgentKind.claude), ("codex", "Codex", .codex), ("opencode", "OpenCode", .acp)].map { id, name, kind in
            var agent = BNAgent()
            agent.agentID = id
            agent.name = name
            agent.kind = kind
            agent.builtIn = true
            return agent
        }
        work.workspaces = [("w-review", "p-ide", "second-review"), ("w-leagues", "p-fitfight", "weekly-leagues"), ("w-pair", "p-ide", "pair-first-minute")]
            .map { id, project, name in
                var space = BNWorkspace()
                space.workspaceID = id
                space.projectID = project
                space.name = name
                space.state = .ready
                return space
            }
        return work
    }

    private static func ask(
        _ number: Int, _ door: String, _ source: String, _ title: String, project: String, agent: String, note: String = "", device: String,
        minutesAgo: Double, state: String, problem: String = "", workspace: String = "", now: Date
    ) -> BNAsk {
        var ask = BNAsk()
        ask.askID = String(format: "9f1d2c3b-4a5e-4f60-8a7b-1c2d3e4f5a%02d", number)
        ask.door = door
        ask.sourceID = source
        ask.sourceTitle = title
        ask.projectID = project
        ask.agent = agent
        ask.note = note
        ask.deviceName = device
        ask.createdMs = ms(minutesAgo: minutesAgo, now: now)
        ask.state = state
        ask.problem = problem
        ask.workspaceID = workspace
        ask.chatID = workspace.isEmpty ? "" : "chat-\(workspace)"
        return ask
    }

    /// One ask of each state at `now`, newest first.
    static func asks(now: Date = PhoneIdeasSample.now) -> [BNAsk] {
        [
            ask(
                1, "x_post", "2124171199002345472", "@samrivera: Claude Code hooks can stop a git push before it happens.", project: "p-ide",
                agent: "claude", note: "The same hook for our agents: no force-push, ever.", device: "iPhone", minutesAgo: 1, state: "starting", now: now),
            ask(
                2, "x_post", "2124118306529101824", "@lenaortiz_dev: We stopped merging what one agent wrote alone.", project: "p-ide",
                agent: "claude", note: "A second agent reviews each diff before the merge, as in this post. Start with its prompt.",
                device: "iPhone", minutesAgo: 35, state: "started", workspace: "w-review", now: now),
            ask(
                3, "idea", PhoneIdeasSample.leaguesID, "Weekly leagues in FitFight", project: "p-fitfight", agent: "codex", device: "Home Mac",
                minutesAgo: 2 * 60, state: "started", workspace: "w-leagues", now: now),
            ask(
                4, "x_post", "2123020566781374464", "@jonasweber: Any OpenAPI file into an MCP server, in one command.", project: "p-blend",
                agent: "claude", note: "Turn the 42 routes of Blend into tools.", device: "Home Mac", minutesAgo: 23 * 60, state: "failed",
                problem: "The workspace was not ready after 10 minutes.", now: now),
            ask(
                5, "idea", "97de00d8-5c79-4af9-96d3-0a39672f25c4", "Pair the phone in the first minute", project: "p-ide", agent: "claude",
                device: "iPhone", minutesAgo: 2 * 24 * 60, state: "started", workspace: "w-pair", now: now),
        ]
    }

    /// Build it on the ideas host, `ide` and Claude picked first.
    static var build: BuildItChoices {
        BuildItChoices.of(work, host: PhoneSample.host.name, ready: true, lastProject: "p-ide", lastAgent: "claude")
    }

    // MARK: The values of the pictures

    /// The Ideas tab with its ideas and posts together, after a sync.
    static func list(filter: IdeasFilter = .all, folder: String? = nil) -> IdeasValues {
        var values = PhoneIdeaPhotosSample.list
        values.posts = posts.map { XPostRow.of($0, folders: phoneFolders, now: PhoneIdeasSample.now, tile: tile) }
        values.folders = phoneFolders
        values.postCount = samples.count
        values.xLine = .newPosts(3)
        values.asks = AskRow.sections(asks(), work: work, now: PhoneIdeasSample.now)
        values.build = build
        values.filter = filter
        values.folder = folder
        return values
    }

    /// The Asks page.
    static var asksPage: IdeasValues {
        var values = list()
        values.page = .asks
        return values
    }

    static let videoPostID = "2124118306529101824"
    static let photosPostID = "2123790123488317440"
    static let quotePostID = "2123877010265882624"

    /// The screen of one post, its pictures loaded.
    static func values(ofPost postID: String) -> XPostValues? {
        posts.first { $0.id == postID }.map { XPostValues.of($0, folders: phoneFolders, now: PhoneIdeasSample.now, tile: tile) }
    }
}
