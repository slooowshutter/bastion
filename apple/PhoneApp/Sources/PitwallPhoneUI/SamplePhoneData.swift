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
