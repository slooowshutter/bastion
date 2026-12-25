import Observation
import BastionKit
import SwiftUI
import os

// Card A1713 (CONTRACTS-17.md 11.2). The tab "Needs you": what waits on the
// owner on every paired Mac, in the groups and the order of the web
// reference (`testing-ui/app/dashboard/pages/needs-you.tsx`) and of the Mac
// (card A1712):
//
// 1. "Stops an agent": each chat whose agent waits on the owner (an approval,
//    a question, a usage limit), the longest wait first. A tap opens the chat.
// 2. "To test": each OPEN item that an agent wrote in `.context/review.json`
//    (CONTRACTS-17.md 7.4). A tap opens its link in Safari, over the Mac's
//    tailnet address; "Works", "Does not work" with a note, and "Later"
//    answer it (`answer_current_test`).
// 3. "To do": each workspace whose setup failed. A tap opens the workspace.
//
// The red count of the tab is group 1 alone: the items that stop an agent
// (`docs/TODO.md` 30.7 and 30.12, question 5).
//
// Card A3012 (CONTRACTS-30.md 11.2 rule 1): Chief's open items come first,
// under "From Chief", and count in the red count of the tab as on the Mac
// (10.4 rule 1). Their values and answers are in NeedsYouChief.swift, their
// cards in NeedsYouChiefCard.swift.

private typealias C = PhoneTheme.Color
private typealias W = PhoneTheme.Workspaces
private typealias N = PhoneTheme.NeedsYou

/// The log of the tab. Never a note, a link or the text of a chat.
let needsYouLog = Logger(subsystem: "com.marclamy.bastion", category: "needs-you")

extension PhoneTheme {
    /// The tab "Needs you" (card A1713).
    enum NeedsYou {
        static let headIcon: CGFloat = 16
        // A test item: a card of its own.
        static let cardGap: CGFloat = 10
        static let cardVertical: CGFloat = 14
        static let metaSize: CGFloat = 12.5
        static let laterHeight: CGFloat = 28
        static let laterSide: CGFloat = 10
        static let laterSize: CGFloat = 12.5
        static let laterIcon: CGFloat = 11
        static let laterGap: CGFloat = 5
        static let titleTop: CGFloat = 6
        static let titleSize: CGFloat = 16.5
        static let titleLine: CGFloat = 22
        static let linkTop: CGFloat = 12
        static let linkInside: CGFloat = 12
        static let linkRadius: CGFloat = 10
        static let linkIcon: CGFloat = 15
        static let linkIconWidth: CGFloat = 20
        static let linkGap: CGFloat = 10
        static let linkSize: CGFloat = 13.5
        static let placeSize: CGFloat = 12
        static let placeTop: CGFloat = 2
        static let linkArrow: CGFloat = 12
        static let stepsTop: CGFloat = 14
        static let stepGap: CGFloat = 8
        static let stepNumberWidth: CGFloat = 20
        static let stepNumberSize: CGFloat = 12.5
        static let stepSize: CGFloat = 14.5
        static let stepLine: CGFloat = 20
        static let labelTop: CGFloat = 14
        static let labelSize: CGFloat = 12.5
        static let labelGap: CGFloat = 4
        static let buttonsTop: CGFloat = 16
        static let buttonHeight: CGFloat = 44
        static let buttonSize: CGFloat = 15
        static let buttonSide: CGFloat = 12
        static let buttonGap: CGFloat = 8
        /// A label that does not fit its half shrinks this far before it is cut.
        static let buttonMinScale: CGFloat = 0.8
        static let failureTop: CGFloat = 10
        static let failureSize: CGFloat = 13
        // A row that stops an agent: the chat under the line.
        static let chatSize: CGFloat = 12.5
        // Nothing waits.
        static let emptyTop: CGFloat = 20
        static let emptyTitleSize: CGFloat = 17
        static let emptyTextTop: CGFloat = 6
        static let emptyStepsTop: CGFloat = 24
        static let emptyGap: CGFloat = 18
        static let emptyBox: CGFloat = 36
        static let emptyRadius: CGFloat = 10
        static let emptyIcon: CGFloat = 16
        static let emptyIconGap: CGFloat = 14
        static let emptySize: CGFloat = 14.5
        static let emptyLine: CGFloat = 20
        // The note of "Does not work".
        static let noteRadius: CGFloat = 20
        static let noteHeadTop: CGFloat = 12
        static let noteHeadHeight: CGFloat = 56
        static let noteTitleSize: CGFloat = 18
        static let noteCancelSize: CGFloat = 16
        static let noteSendHeight: CGFloat = 34
        static let noteSendSide: CGFloat = 16
        static let noteSendSize: CGFloat = 15
        static let noteAskSize: CGFloat = 14.5
        static let noteAskLine: CGFloat = 20
        static let noteFieldTop: CGFloat = 12
        static let noteFieldInside: CGFloat = 14
        static let noteFieldRadius: CGFloat = 14
        static let noteFieldSize: CGFloat = 16
        static let noteFieldLine: CGFloat = 22
        static let noteFieldMinLines = 4
        static let noteFieldMaxLines = 10
        static let noteHintTop: CGFloat = 10
        static let noteHintSize: CGFloat = 13
        static let noteHintLine: CGFloat = 18
        // Card A3012: Chief's items.
        /// Chief's mark in the head of their group.
        static let chiefMark: CGFloat = 11
        static let chiefMarkGap: CGFloat = 7
        static let bodyTop: CGFloat = 8
        /// A choice of a question: as wide as the card.
        static let optionsTop: CGFloat = 16
        static let optionGap: CGFloat = 8
        static let optionHeight: CGFloat = 46
        static let optionSide: CGFloat = 14
        static let optionVertical: CGFloat = 11
        static let optionRadius: CGFloat = 12
        static let optionSize: CGFloat = 15
        static let optionLine: CGFloat = 20
        static let optionIcon: CGFloat = 12
        static let ownWordsIcon: CGFloat = 13
        static let decisionsGap: CGFloat = 12
        static let decisionGap: CGFloat = 2
        static let countSide: CGFloat = 6
        static let countHeight: CGFloat = 18
        static let countRadius: CGFloat = 5
        static let countSize: CGFloat = 11
        static let costIcon: CGFloat = 11.5
    }
}

// MARK: Values

/// A chat whose agent waits on the owner.
struct NeedsYouAsk: Identifiable, Equatable, Sendable {
    var recordID: String
    var workspaceID: String
    var chatID: String
    var workspace: String
    /// The title of the chat; empty when it is the name of the workspace.
    var chat: String
    /// "Approve or deny: Bash", "2 approvals wait", "Waits for your answer",
    /// or "Waits for a usage limit to reset".
    var line: String
    /// How long it has waited: "now", "12m", "2h".
    var age: String
    var machine: PhoneMachine
    var stoppedAtLimit: BNChat?

    var id: String { recordID + "/" + chatID }
}

/// Where the link of a test item goes on the phone.
enum NeedsYouLink: Equatable, Sendable {
    /// The item has no link.
    case none
    /// Opens in Safari. `path` is what it shows first, `place` the site:
    /// "localhost:3000 on Home Mac" for an address of the Mac itself, which
    /// opens on the Mac's tailnet address.
    case web(URL, path: String, place: String)
    /// A path on the workspace's dev server ("/signup"). The phone does not
    /// keep the ports of a workspace (CONTRACTS-6.md 11.1), so it cannot
    /// open it: the item says to open it on the Mac.
    case devServer(String)

    /// The names of the Mac itself in an address that an agent wrote.
    static let loopback: Set<String> = ["localhost", "127.0.0.1", "::1", "0.0.0.0"]

    /// The link of `url` (CONTRACTS-17.md 7.4.2: a full http(s) address, or
    /// a path that starts with "/"), for a workspace of the Mac `record`.
    static func of(_ url: String, record: HostRecord, machine: String) -> NeedsYouLink {
        if url.hasPrefix("/") { return .devServer(url) }
        guard
            var parts = URLComponents(string: url), let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let site = parts.host?.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), !site.isEmpty
        else { return .none }
        var place = parts.port.map { "\(site):\($0)" } ?? site
        if loopback.contains(site.lowercased()) {
            // The dev server runs on the Mac: over Tailscale, the Mac's own address.
            guard case .webSocket(let endpoint) = record.endpoint, let mac = endpoint.host(percentEncoded: false), !mac.isEmpty else {
                return .none
            }
            let bare = mac.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            parts.percentEncodedHost = bare.contains(":") ? "[\(bare)]" : bare
            place += " on \(machine)"
        }
        guard let opened = parts.url else { return .none }
        var path = parts.path.isEmpty ? "/" : parts.path
        if let query = parts.query, !query.isEmpty { path += "?" + query }
        return .web(opened, path: path, place: place)
    }
}

/// An OPEN test item of a workspace.
struct NeedsYouTest: Identifiable, Equatable, Sendable {
    var recordID: String
    var workspaceID: String
    var itemID: String
    var title: String
    var workspace: String
    var project: String
    var link: NeedsYouLink
    var steps: [String]
    var expect: String
    var machine: PhoneMachine
    /// `updated_ms` of the progress that holds the item.
    var progressMs: UInt64
    /// The answer on its way to the Mac, or nil.
    var sending: BNTestAnswer?
    /// Why the last answer was not taken, or nil.
    var failure: String?

    var id: String { recordID + "/" + workspaceID + "/" + itemID }
    var target: NeedsYouTestTarget?
    var canAnswer = true
    var key: NeedsYouAnswerKey { NeedsYouAnswerKey(recordID: recordID, workspaceID: workspaceID, itemID: itemID) }
}

/// A workspace whose setup failed.
struct NeedsYouSetup: Identifiable, Equatable, Sendable {
    var recordID: String
    var workspaceID: String
    var workspace: String
    var project: String
    /// The step and the host's message: "Starting setup: pnpm install exited with code 1".
    var cause: String
    var age: String
    var machine: PhoneMachine

    var id: String { recordID + "/" + workspaceID }
}

/// One part of the line under the title, and how it is colored.
struct NeedsYouSummaryPart: Equatable, Sendable {
    enum Tone: Equatable, Sendable {
        /// Chief's items: in the accent, Chief's color.
        case chief
        /// The agents stopped on the owner: in orange.
        case stopped
        case quiet
    }

    var text: String
    var tone: Tone
}

/// What the tab shows.
struct NeedsYouValues: Equatable, Sendable {
    /// The machine of the pill, as on the other tabs.
    var host: PhoneMachine
    var hostMuted = false
    /// A Mac is not connected, or catches up: the lists are the last known.
    var stale = false
    /// The items come from more than one Mac: each names its Mac.
    var manyMachines = false
    /// Card A3012: Chief's open items, the oldest first. They come first.
    var chief: [NeedsYouChief] = []
    var asks: [NeedsYouAsk] = []
    var tests: [NeedsYouTest] = []
    var setups: [NeedsYouSetup] = []
    var merges: [NeedsYouMerge] = []
    var proposals: [NeedsYouShipping] = []
    var reviews: [NeedsYouShipping] = []
    var projects: [PhoneGitKey: PhoneProject] = [:]

    /// The red count of the tab: Chief's items (CONTRACTS-30.md 10.4 rule
    /// 1) and the items that stop an agent.
    var count: Int { chief.count + asks.count }
    var shippingCount: Int { merges.count + proposals.count }
    var shippingNote: String? {
        stale || shippingCount == 0 ? nil : "\(shippingCount) ready to ship"
    }
    var isEmpty: Bool { chief.isEmpty && asks.isEmpty && tests.isEmpty && setups.isEmpty && shippingCount == 0 && reviews.isEmpty }

    /// The line under the title: "2 things from Chief · 1 agent is stopped
    /// on you · 3 more things can wait".
    var summary: String { summaryParts.map(\.text).joined(separator: " · ") }

    func workingLine(_ active: Int?) -> String? {
        guard isEmpty, !stale, let active, active > 0 else { return nil }
        return active == 1 ? "1 agent is still working." : "\(active) agents are still working."
    }

    /// The parts of `summary`, in order: Chief's items, the agents stopped,
    /// and what can wait.
    var summaryParts: [NeedsYouSummaryPart] {
        if isEmpty { return [NeedsYouSummaryPart(text: "Nothing waits on you", tone: .quiet)] }
        var parts: [NeedsYouSummaryPart] = []
        if !chief.isEmpty {
            parts.append(NeedsYouSummaryPart(text: chief.count == 1 ? "1 thing from Chief" : "\(chief.count) things from Chief", tone: .chief))
        }
        if !asks.isEmpty {
            let stopped = asks.count == 1 ? "1 agent is stopped on you" : "\(asks.count) agents are stopped on you"
            parts.append(NeedsYouSummaryPart(text: stopped, tone: .stopped))
        } else if chief.isEmpty {
            parts.append(NeedsYouSummaryPart(text: "No agent is stopped on you", tone: .quiet))
        }
        let rest = tests.count + setups.count + merges.count
        guard rest > 0 else { return parts }
        let more = parts.first?.tone == .quiet ? "" : " more"
        parts.append(NeedsYouSummaryPart(text: rest == 1 ? "1\(more) thing can wait" : "\(rest)\(more) things can wait", tone: .quiet))
        return parts
    }

    static let notUpToDate = "Not up to date"

    /// The tab of `hosts`, with the answers sent from this phone. A
    /// workspace that the list does not show (archived, restoring) has no
    /// item; one that moves has no chat that asks (the move stopped them).
    @MainActor
    static func of(hosts: [PhoneHost], facts: [String: PhoneChatFacts], answers: NeedsYouAnswerState, now: Date,
                   proposals: [NeedsYouShipping] = [], shipping: [PhoneGitKey: NeedsYouShipping]? = nil,
                   model: PhoneModel? = nil) -> NeedsYouValues {
        let nowMs = UInt64(max(0, now.timeIntervalSince1970 * 1000))
        func age(since ms: UInt64) -> String { PhoneFormat.age(seconds: Int((nowMs > ms ? nowMs - ms : 0) / 1000)) }
        var asks: [(since: UInt64, ask: NeedsYouAsk)] = []
        var tests: [(created: UInt64, place: Int, test: NeedsYouTest)] = []
        var setups: [(created: UInt64, setup: NeedsYouSetup)] = []
        var assignments: [PhoneGitKey: PhoneProject] = [:]
        for host in hosts {
            let machine = PhoneRoot.machine(of: host.record)
            let projects = Dictionary(host.work.projects.map { ($0.projectID, $0) }, uniquingKeysWith: { first, _ in first })
            for space in host.work.workspaces where PhoneRoot.isListed(space) {
                let name = space.label
                let project = projects[space.projectID]?.name ?? ""
                if !host.id.isEmpty, !space.workspaceID.isEmpty, !space.projectID.isEmpty, !project.isEmpty {
                    assignments[PhoneGitKey(recordID: host.id, workspaceID: space.workspaceID)] =
                        PhoneProject(
                            recordID: host.id, projectID: space.projectID, name: project, machine: machine,
                            face: ProjectFace.of(projects[space.projectID]))
                }
                if WorkspaceList.status(space.state) == .failed {
                    let step = WorkspaceList.stepText(space.step)
                    let cause = space.error.message.isEmpty ? step : step + ": " + space.error.message
                    setups.append(
                        (space.createdMs, NeedsYouSetup(
                            recordID: host.id, workspaceID: space.workspaceID, workspace: name, project: project, cause: cause,
                            age: age(since: space.createdMs), machine: machine)))
                }
                if PhoneMoveRows.detail(of: space.state) == nil {
                    for chat in host.work.chats(ofWorkspace: space.workspaceID) where stopsAnAgent(chat) {
                        let ask = NeedsYouAsk(
                            recordID: host.id, workspaceID: space.workspaceID, chatID: chat.chatID, workspace: name,
                            chat: chat.title == name ? "" : chat.title,
                            line: line(of: chat, tool: host.facts(for: chat, fallback: facts)?.approvalTool ?? ""),
                            age: age(since: chat.activeMs), machine: machine,
                            stoppedAtLimit: chat.state == .limitWait && chat.pendingApprovals == 0 ? chat : nil)
                        asks.append((chat.activeMs, ask))
                    }
                }
                guard let progress = host.work.progress[space.workspaceID] else { continue }
                for (place, item) in progress.tests.enumerated() where isOpen(item) {
                    let key = NeedsYouAnswerKey(recordID: host.id, workspaceID: space.workspaceID, itemID: item.id)
                    var test = NeedsYouTest(
                        recordID: host.id, workspaceID: space.workspaceID, itemID: item.id, title: item.title, workspace: name, project: project,
                        link: NeedsYouLink.of(item.url, record: host.record, machine: machine.name), steps: item.steps.filter { !$0.isEmpty },
                        expect: item.expect, machine: machine, progressMs: progress.updatedMs)
                    if let model {
                        test.target = NeedsYouTestTarget(test, model: model)
                        test.canAnswer = test.target != nil
                        if !test.canAnswer { test.failure = "Check this test on the connected Mac before answering." }
                    }
                    if model == nil || (test.target != nil && test.target == answers.targets[key]) {
                        if answers.hides(key, progressMs: progress.updatedMs) { continue }
                        test.sending = answers.sending[key]
                        test.failure = answers.failed[key]
                    }
                    tests.append((space.createdMs, place, test))
                }
            }
        }
        asks.sort { ($0.since, $0.ask.id) < ($1.since, $1.ask.id) }
        tests.sort { ($0.created, $0.test.recordID, $0.test.workspaceID, $0.place) < ($1.created, $1.test.recordID, $1.test.workspaceID, $1.place) }
        setups.sort { ($0.created, $0.setup.id) < ($1.created, $1.setup.id) }
        let merges = hosts.flatMap(NeedsYouMerge.rows).filter { row in
            guard let shipping else { return true }
            return shipping[row.id]?.row.stage == .readyToMerge
        }
        let proposals = shipping.map { targets in
            targets.values.filter { $0.row.stage == .readyForPr }.sorted { $0.row.id < $1.row.id }
        } ?? proposals
        let reviews = shipping?.values.filter { $0.review != nil }.sorted { $0.row.id < $1.row.id } ?? []
        let first = hosts.first
        let chief = Self.chief(of: hosts, answers: answers, nowMs: nowMs, model: model)
        let machines = Set(chief.map(\.recordID) + asks.map(\.ask.recordID) + tests.map(\.test.recordID) + setups.map(\.setup.recordID))
            .union(merges.map(\.id.recordID)).union(proposals.map(\.id.recordID))
            .union(reviews.map(\.id.recordID))
        return NeedsYouValues(
            host: first.map { PhoneRoot.machine(of: $0.record) } ?? PhoneMachine(name: "", shortName: "", color: C.mute),
            hostMuted: first?.row != nil, stale: hosts.contains { $0.row != nil || $0.catchingUp }, manyMachines: machines.count > 1,
            chief: chief, asks: asks.map(\.ask), tests: tests.map(\.test), setups: setups.map(\.setup),
            merges: merges, proposals: proposals, reviews: reviews, projects: assignments)
    }

    /// The agent of `chat` waits on the owner: the "needs you" of its dot
    /// (`AgentDot`), so the tab and the dot of the list always agree.
    static func stopsAnAgent(_ chat: BNChat) -> Bool {
        chat.pendingApprovals > 0 || chat.state == .requiresAction || chat.state == .limitWait
    }

    /// What the agent of `chat` waits for. `tool` is the tool of the
    /// approval that waits, known for a chat that the phone watched.
    static func line(of chat: BNChat, tool: String) -> String {
        if chat.pendingApprovals > 0 {
            if !tool.isEmpty { return "Approve or deny: \(tool)" }
            return chat.pendingApprovals == 1 ? "1 approval waits" : "\(chat.pendingApprovals) approvals wait"
        }
        if chat.state == .limitWait { return "Waits for a usage limit to reset" }
        return "Waits for your answer"
    }

    /// OPEN, or no answer at all (an engine that left the field out).
    static func isOpen(_ item: BNTestItem) -> Bool {
        item.answer == .open || item.answer == .unspecified
    }
}

// MARK: Answers

/// One test item of one Mac.
struct NeedsYouAnswerKey: Hashable, Sendable {
    var recordID: String
    var workspaceID: String
    var itemID: String
}

/// The answers sent from this phone, kept for this run only.
struct NeedsYouAnswerState: Equatable, Sendable {
    /// On their way: the item shows "Sending…" and takes no other answer.
    var sending: [NeedsYouAnswerKey: BNTestAnswer] = [:]
    /// Pending and completed answers do not carry over to new questions with a reused item ID.
    var targets: [NeedsYouAnswerKey: NeedsYouTestTarget] = [:]
    /// Not taken: the item says why, and takes an answer again.
    var failed: [NeedsYouAnswerKey: String] = [:]
    /// Taken (`done`): `updated_ms` of the item's progress when it was
    /// sent. The engine publishes the item's new answer at most
    /// `PROGRESS_EVERY` later; until a newer progress comes, the item stays
    /// hidden, so that it never comes back for a moment.
    var answered: [NeedsYouAnswerKey: UInt64] = [:]
    /// Card A3012. Chief's items: the answer on its way, with the item as
    /// its card showed it; why the last answer was not taken; and the items
    /// whose answer the Mac took, which never come back (an item is
    /// answered once, CONTRACTS-30.md 7 rule 1).
    var chiefSending: [NeedsYouChiefKey: NeedsYouChiefSent] = [:]
    var chiefFailed: [NeedsYouChiefKey: String] = [:]
    var chiefAnswered: Set<NeedsYouChiefKey> = []

    func hides(_ key: NeedsYouAnswerKey, progressMs: UInt64) -> Bool {
        answered[key].map { progressMs <= $0 } ?? false
    }
}

/// Sends the answers of the test items (`answer_current_test`, CONTRACTS-17.md
/// 7.4.4) on the connection of their Mac, one at a time for each item.
@MainActor
@Observable
final class NeedsYouAnswers {
    /// Set here, and by Chief's answers (NeedsYouChief.swift).
    var state = NeedsYouAnswerState()
    /// A disconnected card can disappear. Keep its outcome separate from any replacement.
    var interruption: String?

    // A reply belongs to a single submission during a single visible visit.
    // The existing answer state still follows its original target across visits.
    private struct TestSubmission {
        let id = UUID()
        let key: NeedsYouAnswerKey
        let answer: BNTestAnswer
        let homeVisit: UUID?
    }

    struct HomeTestAction {
        let visit: UUID
        let permits: @MainActor () -> Bool
        let report: @MainActor (String) -> Void
        var answer: BNTestAnswer = .works

        static func validNote(_ note: String) -> Bool {
            note.utf8.count <= Limits.testNoteMaxBytes && !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private(set) var listVisit: UUID?
    var pendingReopen: NeedsYouAnswerKey?
    var visiting: Bool { listVisit != nil }
    private var submission: TestSubmission?
    var chiefSubmission: NeedsYouChiefReceipt?

    func testVisit(_ visible: Bool) {
        listVisit = visible ? UUID() : nil
        submission = nil
        chiefSubmission = nil
    }

    func dismissTestReceipt(_ id: UUID? = nil) {
        if id == nil || submission?.id == id { submission = nil }
    }

    func staleTestReceipt(in model: PhoneModel) -> UUID? {
        guard let submission else { return nil }
        guard interruption == nil, model.answersOnTheirWay.isEmpty,
              state.targets[submission.key]?.acceptsReceipt(submission.answer, in: model) == true
        else { return submission.id }
        return nil
    }

    func dismissHomeTestReceipt(_ visit: UUID) {
        if submission?.homeVisit == visit { submission = nil }
    }

    func listSubmission(for key: NeedsYouAnswerKey) -> UUID? {
        guard visiting, let submission, submission.homeVisit == nil, submission.key == key else { return nil }
        return submission.id
    }

    func confirmedTest(in model: PhoneModel, homeVisit: UUID? = nil) -> UUID? {
        guard let submission, submission.homeVisit == homeVisit, state.answered[submission.key] != nil,
              staleTestReceipt(in: model) == nil else { return nil }
        return submission.id
    }

    /// What the item says when the answer did not reach its Mac.
    static func notSent(_ machine: String) -> String { "Your answer did not reach \(machine). Try again." }

    func canAnswer(_ test: NeedsYouTest, model: PhoneModel) -> Bool {
        guard let target = test.target, target == NeedsYouTestTarget(test, model: model) else { return false }
        let key = test.key
        return state.targets[key] != target || (state.sending[key] == nil && !state.hides(key, progressMs: test.progressMs))
    }

    /// The note is an instruction to the agent. Only the original question can receive it.
    func send(_ answer: BNTestAnswer, note: String, for test: NeedsYouTest, model: PhoneModel,
              home: HomeTestAction? = nil) {
        if let home {
            guard home.answer == answer, home.permits(),
                  answer != .doesNotWork || HomeTestAction.validNote(note) else { return }
        }
        guard state.chiefSending.isEmpty, canAnswer(test, model: model), let target = test.target,
              answer == .doesNotWork || ((answer == .works || answer == .later) && note.isEmpty),
              let connection = model.connection(ofRecord: test.recordID) else { return }
        let key = test.key
        let sent = TestSubmission(key: key, answer: answer, homeVisit: home?.visit)
        chiefSubmission = nil
        submission = (visiting || home != nil) && interruption == nil ? sent : nil
        state.targets[key] = target
        state.sending[key] = answer
        state.answered[key] = nil
        state.failed[key] = nil
        var command = target.request
        command.answer.answer = answer
        command.answer.note = note
        Task {
            guard self.state.targets[key] == target else { return }
            defer {
                if self.state.targets[key] == target { self.state.sending[key] = nil }
                if self.submission?.id == sent.id, self.confirmedTest(in: model, homeVisit: sent.homeVisit) == nil {
                    self.submission = nil
                }
            }
            @MainActor func interrupted(_ message: String) {
                if let home { home.report(message) } else { self.interruption = message }
            }
            guard home?.permits() != false else { return }
            guard target == NeedsYouTestTarget(test, model: model) else {
                interrupted("The test changed before your answer could be sent.")
                return
            }
            do {
                try await connection.answerCurrentTest(command, generation: target.source.commandGeneration,
                                                       expectedHostID: target.source.source.hostID)
                guard self.state.targets[key] == target else { return }
                self.state.answered[key] = test.progressMs
            } catch {
                guard self.state.targets[key] == target else { return }
                if let refusal = error as? CommandError {
                    needsYouLog.error("Test answer not confirmed, host code \(refusal.code.rawValue)")
                } else {
                    needsYouLog.error("Test answer not confirmed on the original connection")
                }
                let message = "Answer unconfirmed. Check the latest test on this Mac before trying again."
                // The connection can report a drop before the main actor receives the new host state.
                if error is CommandError, target == NeedsYouTestTarget(test, model: model) {
                    self.state.failed[key] = message
                } else {
                    interrupted(message)
                }
            }
        }
    }
}

/// What the tab does.
struct NeedsYouActions: Sendable {
    var openChat: @MainActor @Sendable (NeedsYouAsk) -> Void
    var openSetup: @MainActor @Sendable (NeedsYouSetup) -> Void
    /// The answer, and the note of "Does not work".
    var answer: @MainActor @Sendable (NeedsYouTest, BNTestAnswer, String) -> Void
    var permitsAnswer: (@MainActor @Sendable (NeedsYouTest) -> Bool)?
    /// Card A3012. An answer to an item of Chief: its choice (empty: the
    /// owner's words alone), and his words.
    var answerChief: @MainActor @Sendable (NeedsYouChief, String, String) -> Void = { _, _, _ in }
    var submitChief: (@MainActor @Sendable (NeedsYouChief, String, String, @escaping @MainActor () -> Bool) -> Void)?
    /// Card A3012. Opens the workspace that an item of Chief names, on its
    /// Mac. Nil: the item names it, and nothing opens.
    var openWorkspace: (@MainActor @Sendable (_ recordID: String, _ workspaceID: String) -> Void)?

    var showShip: (@MainActor @Sendable (NeedsYouMerge) -> Void)?
    var showProposal: (@MainActor @Sendable (NeedsYouShipping) -> Void)?
    var showReview: (@MainActor @Sendable (NeedsYouShipping) -> Void)?

    static let none = NeedsYouActions(openChat: { _ in }, openSetup: { _ in }, answer: { _, _, _ in })
}

// MARK: The screen

/// The item whose note is being written: a test's "Does not work", or an
/// answer of Chief's item that needs the owner's words.
private enum NeedsYouNoting: Identifiable {
    case test(NeedsYouTest)
    case chief(NeedsYouChief, choiceID: String, visit: UUID?, filter: NeedsYouFilter, id: UUID)

    var id: String {
        switch self {
        case .test(let test): "test/" + test.id
        case .chief(_, _, _, _, let id): "chief/" + id.uuidString
        }
    }
}

struct NeedsYouResponse: View {
    @Binding var response: String?

    static func testAnswer(_ answers: NeedsYouAnswers, id: UUID) -> Self {
        Self(response: Binding(get: { "Test answer sent to the workspace." }, set: { _ in answers.dismissTestReceipt(id) }))
    }

    static func chiefAnswer(_ answers: NeedsYouAnswers, id: UUID) -> Self {
        Self(response: Binding(get: { "Answer sent to Chief" }, set: { _ in answers.dismissChiefReceipt(id) }))
    }

    var body: some View {
        if let response {
            Button { self.response = nil } label: {
                HStack(spacing: N.buttonGap) {
                    Text(verbatim: response).phoneFont(N.stepSize).foregroundStyle(C.text)
                    Spacer(minLength: 0)
                    Image(systemName: "xmark").foregroundStyle(C.soft)
                }
                .padding(.horizontal, PhoneTheme.Metric.side)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .background(C.surface)
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityHint("Dismiss")
            .accessibilityIdentifier("needsYou.response")
        }
    }
}

struct NeedsYouChatActions: View {
    let ask: NeedsYouAsk
    let source: LocalNotifier?
    let open: @MainActor () -> Void
    let report: @MainActor (String) -> Void
    var review: NeedsYouSteps.Review?
    var inspector: NeedsYouSteps.Inspector?
    var recent: NeedsYouApproval.Recent?
    var agentVisit: PhoneAgentApproval.Visit?

    var body: some View {
        if let chat = ask.stoppedAtLimit, agentVisit == nil {
            NeedsYouLimitCard(ask: ask, chat: chat, model: source?.model, open: open, report: report)
        } else if let source, let target = NeedsYouCommandTarget.current(ask, model: source.model),
                  agentVisit == nil || (agentVisit?.review.id.command == target && agentVisit?.review.route.notifier === source) {
            NeedsYouCommandCard(source: source, ask: ask, target: target, report: report, review: review, inspector: inspector,
                                recent: recent, agentVisit: agentVisit)
                .id(target)
        }
    }
}

struct NeedsYouScreen: View {
    var values: NeedsYouValues
    var actions = NeedsYouActions.none
    var answers: NeedsYouAnswers?
    var failedStarts: NeedsYouFailedStarts?
    var failedTurns: NeedsYouFailedTurns?
    var working: Int?
    var requestedChief: Binding<NeedsYouChiefKey?>?
    var approvalSource: LocalNotifier?
    var review: NeedsYouSteps.Review?
    var inspector: NeedsYouSteps.Inspector?
    var recent: NeedsYouApproval.Recent?

    @Environment(\.scenePhase) private var phase
    @State private var response: String?

    @State private var moved = false
    @State private var noting: NeedsYouNoting?
    @State private var filter = NeedsYouFilter()
    @State private var retryVisit = UUID()
    private enum Next {
        case test(NeedsYouNextTest)
        case chief(NeedsYouNextChief)

        var submission: UUID {
            switch self {
            case .test(let next): next.submission
            case .chief(let next): next.submission
            }
        }
    }
    @State private var next: Next?
    @Environment(\.phoneChief) private var phoneChief

    private static let space = "needs-you.list"

    var body: some View {
        ScrollViewReader { reader in
            content(reader)
                .task(id: approvalSource == nil ? nil : requestedChief?.wrappedValue) {
                    guard approvalSource != nil, let target = requestedChief?.wrappedValue else { return }
                    defer { if !Task.isCancelled { requestedChief?.wrappedValue = nil } }
                    guard values.chief.contains(where: { $0.key == target }) else { return }
                    next = nil
                    if filter.isActive { filter = NeedsYouFilter() }
                    await Task.yield()
                    if !Task.isCancelled { reader.scrollTo(target, anchor: .top) }
                }
        }
    }

    private func answer(_ test: NeedsYouTest, _ choice: BNTestAnswer, note: String = "", visible: [NeedsYouTest]) {
        actions.answer(test, choice, note)
        next = answers.flatMap { NeedsYouNextTest(after: test, visible: visible, filter: filter, answers: $0) }.map(Next.test)
    }

    private func answer(_ chief: NeedsYouChief, _ choice: String, note: String = "", visible: [NeedsYouChief],
                        permits: @escaping @MainActor () -> Bool) {
        let previous = answers?.chiefSubmission?.id
        if let submit = actions.submitChief { submit(chief, choice, note, permits) }
        else { actions.answerChief(chief, choice, note) }
        guard answers?.chiefSubmission?.id != previous else { next = nil; return }
        next = answers.flatMap { NeedsYouNextChief(after: chief, visible: visible, filter: filter, answers: $0) }.map(Next.chief)
    }

    private func nextState(_ visible: NeedsYouValues) -> NeedsYouNextTest.State {
        guard let next, let answers, let model = approvalSource?.model, phase == .active,
              response == nil else { return .cancel }
        switch next {
        case .test(let test):
            guard noting == nil else { return .waiting }
            return test.state(visible: visible.tests, filter: filter, answers: answers, model: model)
        case .chief(let chief):
            let state = chief.state(visible: visible.chief, filter: filter, answers: answers, model: model)
            return state == .reveal && noting != nil ? .waiting : state
        }
    }

    private func revealTitle<Key: Hashable>(_ key: Key, submission: UUID, visible: NeedsYouValues, reader: ScrollViewProxy) -> some View {
        Color.clear.onGeometryChange(for: Bool.self) { geometry in
            NeedsYouNextTest.titleOutside(geometry.bounds(of: .scrollView))
        } action: { outside in
            guard next?.submission == submission else { return }
            defer { next = nil }
            if outside, nextState(visible) == .reveal { reader.scrollTo(key, anchor: .top) }
        }
    }

    private func content(_ reader: ScrollViewProxy) -> some View {
        let starts = phase == .active && noting == nil ? failedStarts?.starts ?? [] : []
        let turns = phase == .active && noting == nil ? failedTurns?.items ?? [] : []
        let matches = filter.apply(to: values, failedStarts: starts, failedTurns: turns)
        let state = nextState(matches.visible)
        let source = phase == .active && noting == nil ? approvalSource : nil
        let stopped = source.flatMap { review == nil ? nil : NeedsYouSteps.current(in: $0.model) }
        return VStack(spacing: 0) {
            NeedsYouHead(values: values, shipping: matches.visible.shippingCount, starts: starts.count, turns: turns.count)
                .overlay(alignment: .bottom) { PhoneHairline().opacity(moved ? 1 : 0) }
            if let answers, response == nil, let model = source?.model, let id = answers.confirmedTest(in: model) {
                NeedsYouResponse.testAnswer(answers, id: id)
            } else if let answers, response == nil, let model = source?.model, let id = answers.confirmedChief(in: model) {
                NeedsYouResponse.chiefAnswer(answers, id: id)
            } else if let answers, response == nil {
                NeedsYouResponse(response: Binding(get: { answers.interruption }, set: { answers.interruption = $0 }))
            } else {
                NeedsYouResponse(response: $response)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let stopped, stopped.matches(filter), let source, let review {
                        VStack(alignment: .leading, spacing: N.buttonGap) {
                            Text(verbatim: stopped.context)
                                .phoneFont(N.stepSize, .medium)
                                .foregroundStyle(C.text)
                            NeedsYouStepsView(run: stopped, review: review, inspector: inspector) { route in
                                guard phase == .active, noting == nil, stopped.matches(filter) else { return }
                                stopped.open(in: source.model, review: route)
                            }
                        }
                        .padding(PhoneTheme.Metric.side)
                    } else if values.isEmpty && starts.isEmpty && turns.isEmpty {
                        NothingWaits(working: values.workingLine(working))
                    } else if matches.isEmpty {
                        Text("No items match these filters.")
                            .phoneFont(N.emptyTitleSize, .semibold)
                            .foregroundStyle(C.text)
                            .padding(.horizontal, PhoneTheme.Metric.side)
                            .padding(.top, N.emptyTop)
                            .accessibilityIdentifier("needsYou.filteredEmpty")
                    }
                    groups(matches.visible, starts: matches.failedStarts, turns: matches.failedTurns,
                           reveal: state == .reveal ? next : nil, reader: reader)
                    if let source {
                        NeedsYouDoneToday(model: source.model, filter: filter, answers: answers, presented: { [retryVisit, filter] in
                            phase == .active && noting == nil && self.retryVisit == retryVisit && self.filter == filter
                        })
                    }
                }
                .animation(.snappy, value: values.chief.map(\.id))
                .animation(.snappy, value: values.tests.map(\.id))
                .animation(.snappy, value: values.asks.map(\.id))
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: ListOffsetKey.self, value: proxy.frame(in: .named(Self.space)).minY)
                    }
                )
            }
            .contentMargins(.bottom, W.listBottom, for: .scrollContent)
            .coordinateSpace(name: Self.space)
            .onPreferenceChange(ListOffsetKey.self) {
                moved = $0 < -PhoneTheme.Metric.moved
                if state == .waiting { next = nil }
            }
            if !values.isEmpty || !starts.isEmpty || !turns.isEmpty || filter.isActive {
                NeedsYouFilterBar(filter: $filter, matches: matches)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(C.bg.ignoresSafeArea())
        // Touch down precedes the answer button's release. A later touch belongs to the owner.
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in
            if next != nil { next = nil }
        })
        .onChange(of: state) { _, state in if state == .cancel { next = nil } }
        .onChange(of: filter) { retryVisit = UUID(); next = nil }
        .onDisappear { retryVisit = UUID(); next = nil }
        .onChange(of: noting?.id) { _, item in
            retryVisit = UUID()
            if item != nil {
                next = nil
                answers?.dismissTestReceipt()
                answers?.dismissChiefReceipt()
            }
        }
        .onChange(of: approvalSource.flatMap { answers?.staleChiefReceipt(in: $0.model) }) { _, id in
            if let id { answers?.dismissChiefReceipt(id) }
        }
        .sheet(item: $noting) { noting in
            switch noting {
            case .test(let test):
                NeedsYouNoteSheet(words: .doesNotWork(test), available: {
                    phase == .active && (actions.permitsAnswer?(test) ?? test.canAnswer)
                }) { note in answer(test, .doesNotWork, note: note, visible: matches.visible.tests) }
            case .chief(let chief, let choiceID, let visit, let selection, _):
                let present: @MainActor () -> Bool = {
                    guard actions.submitChief != nil else { return true }
                    guard visit != nil, visit == answers?.listVisit, selection == filter, phase == .active,
                          let source = approvalSource, NeedsYouChiefReceipt(chief, in: source.model) != nil
                    else { return false }
                    return self.noting == nil || self.noting?.id == noting.id
                }
                NeedsYouNoteSheet(
                    words: NeedsYouChiefWords.note(chief, choiceID: choiceID),
                    available: { self.noting?.id == noting.id && present() },
                    valid: { !chief.checked || CheckedChiefAnswer.request(chief.item, choiceID: choiceID, note: $0) != nil },
                    unavailable: "This item is no longer available. Copy your note before closing."
                ) { note in
                    guard self.noting?.id == noting.id, present() else { return }
                    answer(chief, choiceID, note: note, visible: matches.visible.chief, permits: present)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.needsYou")
    }

    private func chiefCard(_ item: NeedsYouChief, in values: NeedsYouValues) -> some View {
        let live = actions.submitChief != nil
        let visit = answers?.listVisit
        let selection = filter
        let draw = retryVisit
        let current: @MainActor () -> Bool = {
            guard live else { return true }
            guard phase == .active, noting == nil, visit != nil, answers?.listVisit == visit, retryVisit == draw,
                  filter == selection, let source = approvalSource, NeedsYouChiefReceipt(item, in: source.model) != nil
            else { return false }
            return true
        }
        return ChiefAnswerArm(chief: item, visit: live && current() ? draw : nil) { armed in
            let permits: @MainActor () -> Bool = { !live || (current() && armed()) }
            return NeedsYouChiefCard(
                chief: item, manyMachines: values.manyMachines,
                answer: { choice in
                    guard permits() else { return }
                    answer(item, choice, visible: values.chief, permits: permits)
                },
                note: { choice in
                    guard permits() else { return }
                    noting = .chief(item, choiceID: choice, visit: visit, filter: selection, id: UUID())
                },
                openWorkspace: opener(item),
                openPlan: { phoneChief.showPlan(item.recordID, item.item.planID) },
                blocked: !permits() || (live && answers?.state.chiefSending.isEmpty != true),
                workSession: approvalSource.flatMap {
                    PhoneChiefWork.session(item.recordID, thread: item.item.threadID, model: $0.model, visible: current)
                }
            )
        }
    }

    @ViewBuilder private func groups(_ values: NeedsYouValues, starts: [PhoneHomeFailedStart], turns: [NeedsYouFailedTurns.Item],
                                     reveal: Next?, reader: ScrollViewProxy) -> some View {
        let heads = [!values.asks.isEmpty, !values.tests.isEmpty, !values.setups.isEmpty, !starts.isEmpty, !turns.isEmpty]
        let chief = !values.chief.isEmpty
        if chief {
            NeedsYouChiefHead(count: values.chief.count)
            VStack(spacing: N.cardGap) {
                ForEach(values.chief) { item in
                    chiefCard(item, in: values)
                    .id(item.key)
                    .background {
                        if case .chief(let pending) = reveal, pending.key == item.key {
                            revealTitle(item.key, submission: pending.submission, visible: values, reader: reader)
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .leading)))
                }
            }
        }
        if heads[0] {
            WorkspaceGroupHead(title: "Stops an agent", count: values.asks.count, first: !chief)
            ForEach(Array(values.asks.enumerated()), id: \.element.id) { place, ask in
                VStack(alignment: .leading, spacing: 0) {
                    Button { actions.openChat(ask) } label: {
                        NeedsYouAskRow(ask: ask, manyMachines: values.manyMachines)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityLabel(NeedsYouAskRow.spoken(ask, manyMachines: values.manyMachines))
                    .accessibilityHint("Opens the chat")
                    .accessibilityIdentifier("needsYou.ask.\(ask.recordID).\(ask.chatID)")
                    NeedsYouChatActions(
                        ask: ask, source: phase == .active && noting == nil ? approvalSource : nil,
                        open: { actions.openChat(ask) }, report: {
                            answers?.dismissTestReceipt()
                            answers?.dismissChiefReceipt()
                            response = $0
                        },
                        review: review, inspector: inspector, recent: recent)
                }
                .phoneCardRow(first: place == 0, last: place == values.asks.count - 1, inset: W.rowDot + W.rowDotGap)
            }
        }
        if let failedStarts, !starts.isEmpty {
            WorkspaceGroupHead(title: "Couldn’t start", count: starts.count, first: !chief && !heads[0])
            PhoneHomeFailedStarts(starts: starts, controls: failedStarts.controls, presented: { [retryVisit, filter] start in
                phase == .active && noting == nil && self.retryVisit == retryVisit && self.filter == filter
                    && failedStarts.current(start)
            }, inspect: failedStarts.open)
            .id(retryVisit)
            .padding(.horizontal, PhoneTheme.Metric.side)
        }
        if let failedTurns, !turns.isEmpty {
            WorkspaceGroupHead(title: "Failed turns", count: turns.count, first: !chief && !heads[0] && starts.isEmpty)
            ForEach(Array(turns.enumerated()), id: \.element.id) { index, item in
                Button { [retryVisit, filter] in
                    guard phase == .active, noting == nil, self.retryVisit == retryVisit, self.filter == filter else { return }
                    failedTurns.open(item)
                } label: { NeedsYouFailedTurnRow(item: item) }
                .buttonStyle(PhoneCardRowStyle(first: index == 0, last: index == turns.count - 1))
                .accessibilityHint("Opens the agent to review this failure")
                .accessibilityIdentifier("needsYou.failedTurn.\(item.agent.id.recordID).\(item.agent.id.chatID)")
            }
        }
        let firstWork = !chief && !heads[0] && starts.isEmpty && turns.isEmpty
        if heads[1] {
            WorkspaceGroupHead(title: "To test", count: values.tests.count, first: firstWork)
            VStack(spacing: N.cardGap) {
                ForEach(values.tests) { test in
                    TestCard(
                        test: test, project: values.projects[PhoneGitKey(recordID: test.recordID, workspaceID: test.workspaceID)],
                        openWorkspace: opener(test), answer: { answer(test, $0, visible: values.tests) }, note: { noting = .test(test) }
                    )
                    .id(test.key)
                    .background {
                        if case .test(let pending) = reveal, pending.key == test.key {
                            revealTitle(test.key, submission: pending.submission, visible: values, reader: reader)
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .leading)))
                }
            }
        }
        if heads[2] {
            WorkspaceGroupHead(title: "To do", count: values.setups.count, first: firstWork && !heads[1])
            ForEach(Array(values.setups.enumerated()), id: \.element.id) { place, setup in
                Button { actions.openSetup(setup) } label: { SetupRow(setup: setup, manyMachines: values.manyMachines) }
                    .buttonStyle(PhoneCardRowStyle(first: place == 0, last: place == values.setups.count - 1, inset: W.rowDot + W.rowDotGap))
                    .accessibilityLabel(SetupRow.spoken(setup))
                    .accessibilityHint("Opens the workspace")
                    .accessibilityIdentifier("needsYou.setup.\(setup.recordID).\(setup.workspaceID)")
            }
        }
        if !values.merges.isEmpty {
            WorkspaceGroupHead(title: "Ready to merge", count: values.merges.count, first: !chief && !heads.contains(true))
            ForEach(Array(values.merges.enumerated()), id: \.element.id) { index, row in
                Button {
                    if noting == nil { actions.showShip?(row) }
                } label: { NeedsYouMergeRow(row: row) }
                    .buttonStyle(PhoneCardRowStyle(first: index == 0, last: index == values.merges.count - 1))
                    .disabled(actions.showShip == nil)
                    .accessibilityHint("Opens the review sheet before merging")
                    .accessibilityIdentifier("needsYou.merge.\(row.id.recordID).\(row.id.workspaceID)")
            }
        }
        if !values.proposals.isEmpty {
            WorkspaceGroupHead(title: "Ready for PR", count: values.proposals.count, first: !chief && !heads.contains(true) && values.merges.isEmpty)
            ForEach(Array(values.proposals.enumerated()), id: \.element.id) { index, item in
                Button {
                    guard noting == nil else { return }
                    actions.showProposal?(item)
                } label: {
                    NeedsYouStageRow(name: item.row.workspace.name, stage: .readyForPr, number: nil,
                                     detail: item.detail, changes: item.row.menu?.changes ?? "")
                }
                .buttonStyle(PhoneCardRowStyle(first: index == 0, last: index == values.proposals.count - 1))
                .disabled(actions.showProposal == nil)
                .accessibilityHint("Opens Ship to review before creating a pull request")
                .accessibilityIdentifier("needsYou.proposal.\(item.id.recordID).\(item.id.workspaceID)")
            }
        }
        if !values.reviews.isEmpty {
            WorkspaceGroupHead(title: "Waiting on review", count: values.reviews.count,
                               first: !chief && !heads.contains(true) && values.shippingCount == 0)
            ForEach(Array(values.reviews.enumerated()), id: \.element.id) { index, item in
                if let review = item.review {
                    Button {
                        guard noting == nil else { return }
                        actions.showReview?(item)
                    } label: { NeedsYouReviewRow(item: item, review: review) }
                    .buttonStyle(PhoneCardRowStyle(first: index == 0, last: index == values.reviews.count - 1))
                    .disabled(actions.showReview == nil)
                    .accessibilityHint("Opens the review in Ship")
                    .accessibilityIdentifier("needsYou.review.\(item.id.recordID).\(item.id.workspaceID)")
                }
            }
        }
    }
}

extension NeedsYouScreen {
    fileprivate func opener(_ test: NeedsYouTest) -> (@MainActor () -> Void)? {
        guard phase == .active, noting == nil, let model = approvalSource?.model,
            let open = actions.openWorkspace, let target = NeedsYouTestDestination.current(test, model: model)
        else { return nil }
        return {
            guard NeedsYouTestDestination.current(test, model: model) == target else { return }
            open(test.recordID, test.workspaceID)
        }
    }

    /// Card A3012. Opens the workspace that `item` names, when the root can.
    fileprivate func opener(_ item: NeedsYouChief) -> (@MainActor () -> Void)? {
        guard let open = actions.openWorkspace else { return nil }
        return { open(item.recordID, item.item.workspaceID) }
    }
}

// MARK: Head

struct NeedsYouHead: View {
    var values: NeedsYouValues
    let shipping: Int
    let starts: Int
    let turns: Int

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let factor = PhoneTheme.factor(setting)
        HStack(spacing: 0) {
            PhoneDrawerMenuButton(id: "needsYou.menu")
            if !setting.isAccessibilitySize {
                RoundedRectangle(cornerRadius: W.orgRadius * factor, style: .continuous)
                    .fill(C.accent)
                    .frame(width: W.orgSquare * factor, height: W.orgSquare * factor)
                    .overlay {
                        Image(systemName: "hand.raised.fill")
                            .phoneFont(N.headIcon, .semibold)
                            .foregroundStyle(C.bg)
                    }
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("Needs you")
                    .phoneFont(W.orgNameSize, .semibold)
                    .foregroundStyle(C.text)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                summary
                    .phoneFont(W.orgMetaSize)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(spokenSummary)
                    .accessibilityIdentifier("needsYou.summary")
                if shipping > 0 {
                    Text("\(shipping) ready to ship")
                        .phoneFont(W.orgMetaSize, .medium)
                        .foregroundStyle(C.accent)
                        .accessibilityIdentifier("needsYou.shipping")
                }
            }
            .padding(.leading, W.orgGap)
            Spacer(minLength: W.orgGap)
            HostPill(machine: values.host, muted: values.hostMuted)
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .frame(minHeight: W.headHeight)
    }

    // Failure rows are separate from the waiting badge, but the list is not empty.
    var summaryParts: [NeedsYouSummaryPart] {
        guard values.isEmpty, starts > 0 || turns > 0 else { return values.summaryParts }
        var parts = [NeedsYouSummaryPart]()
        if starts > 0 {
            parts.append(.init(text: starts == 1 ? "1 failed start" : "\(starts) failed starts", tone: .quiet))
        }
        if turns > 0 {
            parts.append(.init(text: turns == 1 ? "1 failed turn" : "\(turns) failed turns", tone: .quiet))
        }
        return parts
    }

    var spokenSummary: String {
        let text = summaryParts.map(\.text).joined(separator: " · ")
        return values.stale ? text + " · " + NeedsYouValues.notUpToDate : text
    }

    /// Chief's items in the accent, the agents stopped in orange, what can
    /// wait in the muted text, and "Not up to date" in amber while a Mac is
    /// away: on one line when it fits, else broken at the dots, never inside
    /// a part.
    private var summary: some View {
        let lines = parts
        let dot = Text(" · ").foregroundColor(C.faint)
        return ViewThatFits(in: .horizontal) {
            lines.dropFirst().reduce(lines[0]) { $0 + dot + $1 }
                .lineLimit(1)
                .fixedSize()
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    line.fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// The parts, never empty: "Not up to date" goes after the last part of
    /// what can wait, or alone.
    private var parts: [Text] {
        let parts = summaryParts
        var texts = parts.map { part in
            switch part.tone {
            case .chief: Text(part.text).foregroundColor(C.accent)
            case .stopped: Text(part.text).foregroundColor(C.orange)
            case .quiet: Text(part.text).foregroundColor(C.mute)
            }
        }
        guard values.stale else { return texts }
        let away = Text(NeedsYouValues.notUpToDate).foregroundColor(C.amber)
        if let last = parts.last, last.tone == .quiet, texts.count > 1 {
            texts[texts.count - 1] = texts[texts.count - 1] + Text(" · ").foregroundColor(C.faint) + away
        } else {
            texts.append(away)
        }
        return texts
    }
}

// MARK: Rows

/// The first line of a row: the name, the age at the right.
private struct RowHead: View {
    var name: String
    var age: String

    var body: some View {
        HStack(spacing: W.detailGap) {
            Text(name)
                .phoneFont(W.nameSize, .semibold)
                .foregroundStyle(C.text)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            Text(age)
                .phoneFont(W.ageSize)
                .foregroundStyle(C.mute)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// A row with the dot of the workspace list at its left.
private struct DotRow<Lines: View>: View {
    var dot: Color
    @ViewBuilder var lines: Lines

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        HStack(alignment: .top, spacing: W.rowDotGap) {
            PhoneDot(color: dot, size: W.rowDot)
                .frame(height: W.nameLine * PhoneTheme.factor(setting))
            VStack(alignment: .leading, spacing: W.rowLineGap) { lines }
        }
        .padding(.vertical, W.rowVertical)
        .frame(maxWidth: .infinity, minHeight: W.rowMinHeight, alignment: .topLeading)
    }
}

/// The small line under a row: the chat, the project, the Mac.
@MainActor private func metaLine(_ parts: [String]) -> some View {
    Text(parts.filter { !$0.isEmpty }.joined(separator: " · "))
        .phoneFont(N.chatSize)
        .foregroundStyle(C.mute)
        .lineLimit(1)
        .truncationMode(.tail)
}

private struct NeedsYouAskRow: View {
    var ask: NeedsYouAsk
    var manyMachines: Bool

    var body: some View {
        DotRow(dot: C.orange) {
            RowHead(name: ask.workspace, age: ask.age)
            Text(ask.line)
                .phoneFont(W.detailSize)
                .foregroundStyle(C.orange)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if !ask.chat.isEmpty || manyMachines {
                metaLine([ask.chat, manyMachines ? ask.machine.name : ""])
            }
        }
    }

    static func spoken(_ ask: NeedsYouAsk, manyMachines: Bool) -> String {
        [ask.workspace, ask.line, ask.chat, manyMachines ? ask.machine.name : "", ask.age].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

private struct SetupRow: View {
    var setup: NeedsYouSetup
    var manyMachines: Bool

    var body: some View {
        DotRow(dot: C.del) {
            RowHead(name: Self.title(setup), age: setup.age)
            Text(setup.cause)
                .phoneFont(W.detailSize)
                .foregroundStyle(C.del)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            if !setup.project.isEmpty || manyMachines {
                metaLine([setup.project, manyMachines ? setup.machine.name : ""])
            }
        }
    }

    static func title(_ setup: NeedsYouSetup) -> String { "The setup of \(setup.workspace) failed" }

    static func spoken(_ setup: NeedsYouSetup) -> String {
        [title(setup), setup.cause, setup.project, setup.age].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

// MARK: A test item

struct NeedsYouTestInstructions: View {
    let test: NeedsYouTest
    let ids: String
    var permitsOpening: @MainActor () -> Bool = { true }
    @Environment(\.openURL) private var openURL

    var body: some View {
        opener
        if !test.steps.isEmpty { steps }
        if !test.expect.isEmpty { expect }
    }

    /// The title and the link: a tap opens the link in Safari.
    @ViewBuilder private var opener: some View {
        if case .web(let url, _, _) = test.link {
            Button { if permitsOpening() { openURL(url) } } label: { titleAndLink }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel("\(test.title). Opens \(linkSpoken), in Safari")
                .accessibilityIdentifier(ids + ".open")
        } else {
            titleAndLink
                .accessibilityElement(children: .combine)
        }
    }

    private var linkSpoken: String {
        switch test.link {
        case .web(_, let path, let place): "\(path), \(place)"
        case .devServer(let path): path
        case .none: ""
        }
    }

    private var titleAndLink: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(test.title)
                .phoneFont(N.titleSize, .semibold, lineHeight: N.titleLine)
                .foregroundStyle(C.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, N.titleTop)
            link
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var link: some View {
        switch test.link {
        case .none:
            EmptyView()
        case .web(_, let path, let place):
            LinkBox(icon: "safari", path: path, place: place, opens: true)
                .padding(.top, N.linkTop)
        case .devServer(let path):
            LinkBox(icon: "desktopcomputer", path: path, place: "On the dev server of this workspace: open it on your Mac", opens: false)
                .padding(.top, N.linkTop)
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: N.stepGap) {
            ForEach(Array(test.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("\(index + 1)")
                        .phoneFont(N.stepNumberSize, .medium, mono: true)
                        .foregroundStyle(C.mute)
                        .frame(width: N.stepNumberWidth, alignment: .leading)
                    Text(step)
                        .phoneFont(N.stepSize, lineHeight: N.stepLine)
                        .foregroundStyle(C.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(verbatim: "\(index + 1). \(step)"))
                .accessibilityIdentifier(ids + ".step.\(index + 1)")
            }
        }
        .padding(.top, N.stepsTop)
    }

    private var expect: some View {
        VStack(alignment: .leading, spacing: N.labelGap) {
            Text("What to expect")
                .phoneFont(N.labelSize, .medium)
                .foregroundStyle(C.mute)
                .accessibilityHidden(true)
            Text(test.expect)
                .phoneFont(N.stepSize, lineHeight: N.stepLine)
                .foregroundStyle(C.body)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("What to expect: \(test.expect)")
                .accessibilityIdentifier(ids + ".expect")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, N.labelTop)
    }
}

private struct TestCard: View {
    var test: NeedsYouTest
    var project: PhoneProject?
    var openWorkspace: (@MainActor () -> Void)?
    var answer: @MainActor (BNTestAnswer) -> Void
    var note: @MainActor () -> Void

    private var sending: Bool { test.sending != nil || !test.canAnswer }

    /// The identifier of the card; its parts add ".open", ".works" and so on.
    private var ids: String { "needsYou.test.\(test.recordID).\(test.workspaceID).\(test.itemID)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: W.detailGap) {
                NeedsYouProjectHeader(test: test, project: project, openWorkspace: openWorkspace)
                    .accessibilityIdentifier(ids + ".workspace")
                Spacer(minLength: 0)
                LaterButton(sending: test.sending == .later, off: sending) { answer(.later) }
                    .fixedSize()
                    .accessibilityIdentifier(ids + ".later")
            }
            NeedsYouTestInstructions(test: test, ids: ids)
            buttons
            if let failure = test.failure { failureLine(failure) }
        }
        .padding(.vertical, N.cardVertical)
        .phoneCardRow(first: true, last: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(ids)
    }

    private var buttons: some View {
        HStack(spacing: N.buttonGap) {
            AnswerButton(
                title: "Does not work", filled: false, sending: test.sending == .doesNotWork, off: sending, action: note
            )
            .accessibilityIdentifier(ids + ".doesNotWork")
            AnswerButton(title: "Works", filled: true, sending: test.sending == .works, off: sending) { answer(.works) }
                .accessibilityIdentifier(ids + ".works")
        }
        .padding(.top, N.buttonsTop)
    }

    private func failureLine(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: N.laterGap) {
            Image(systemName: "exclamationmark.triangle.fill")
                .phoneFont(N.failureSize)
                .accessibilityHidden(true)
            Text(text)
                .phoneFont(N.failureSize, .medium)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(C.amber)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, N.failureTop)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(ids + ".failed")
    }
}

/// The address of a test item: the path first, in the code font, the site
/// under it, and an arrow when a tap opens it.
struct LinkBox: View {
    var icon: String
    var path: String
    var place: String
    var opens: Bool
    /// The path in the code font; card A3012: a PR's name is not code.
    var mono = true

    var body: some View {
        HStack(alignment: .center, spacing: N.linkGap) {
            Image(systemName: icon)
                .phoneFont(N.linkIcon)
                .foregroundStyle(opens ? C.blue : C.mute)
                .frame(width: N.linkIconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: N.placeTop) {
                Text(path)
                    .phoneFont(N.linkSize, .medium, mono: mono)
                    .foregroundStyle(opens ? C.text : C.soft)
                    .lineLimit(2)
                    .truncationMode(.middle)
                Text(place)
                    .phoneFont(N.placeSize)
                    .foregroundStyle(C.mute)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if opens {
                Image(systemName: "arrow.up.right")
                    .phoneFont(N.linkArrow, .semibold)
                    .foregroundStyle(C.soft)
                    .accessibilityHidden(true)
            }
        }
        .padding(N.linkInside)
        .background(RoundedRectangle(cornerRadius: N.linkRadius, style: .continuous).fill(C.bg))
        .overlay(
            RoundedRectangle(cornerRadius: N.linkRadius, style: .continuous)
                .strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline)
        )
    }
}

/// "Works" (filled) or "Does not work": a capsule as the buttons of an
/// approval card. While an answer of the item is on its way, the one sent
/// says "Sending…" and every button of the item is off.
struct AnswerButton: View {
    var title: String
    var filled: Bool
    var sending: Bool
    var off: Bool
    var action: @MainActor () -> Void

    private var fill: Color {
        if sending { return filled ? C.text : C.faint }
        if off { return filled ? C.hover : C.raised }
        return filled ? C.text : C.raised
    }

    private var ink: Color {
        if sending { return filled ? C.bg : C.text }
        if off { return filled ? C.soft : C.mute }
        return filled ? C.bg : C.body
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: N.laterGap) {
                if sending { ProgressView().controlSize(.small).tint(ink) }
                Text(sending ? "Sending…" : title)
                    .phoneFont(N.buttonSize, filled ? .semibold : .medium)
                    .lineLimit(1)
                    .minimumScaleFactor(N.buttonMinScale)
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, N.buttonSide)
            .phoneMinHeight(N.buttonHeight, text: N.buttonSize)
            .background(Capsule().fill(fill))
            .contentShape(Capsule())
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(off)
        .accessibilityLabel(title)
        .accessibilityValue(sending ? "Sending" : "")
    }
}

/// "Later": the item leaves the list for `TEST_LATER_FOR` (12 hours).
private struct LaterButton: View {
    var sending: Bool
    var off: Bool
    var action: @MainActor () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: N.laterGap) {
                if sending {
                    ProgressView().controlSize(.mini).tint(C.soft)
                } else {
                    Image(systemName: "clock")
                        .phoneFont(N.laterIcon, .semibold)
                        .accessibilityHidden(true)
                }
                Text(sending ? "Sending…" : "Later")
                    .phoneFont(N.laterSize, .medium)
                    .lineLimit(1)
            }
            .foregroundStyle(off && !sending ? C.mute : C.soft)
            .padding(.horizontal, N.laterSide)
            .phoneMinHeight(N.laterHeight, text: N.laterSize)
            .background(Capsule().fill(C.raised))
            .fixedSize()
        }
        .buttonStyle(PhonePlainStyle())
        .tapTarget(height: N.laterHeight)
        .disabled(off)
        .accessibilityLabel("Later")
        .accessibilityHint("Hides it for 12 hours")
        .accessibilityValue(sending ? "Sending" : "")
    }
}

// MARK: Nothing waits

private struct NothingWaits: View {
    let working: String?

    static let kinds: [(symbol: String, text: String)] = [
        ("questionmark.bubble", "A question or a result from Chief, or a lane of one of its plans to test."),
        ("hand.raised", "An agent that asks for your answer, or waits for a usage limit."),
        ("checklist", "Work that an agent finished for you to test, with its link, its steps and what to expect."),
        ("exclamationmark.triangle", "A workspace whose setup failed."),
    ]

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let box = N.emptyBox * PhoneTheme.factor(setting)
        VStack(alignment: .leading, spacing: 0) {
            Label("Nothing waits on you", systemImage: "checkmark.circle")
                .phoneFont(N.emptyTitleSize, .semibold)
                .foregroundStyle(C.text)
            if let working {
                Text(verbatim: working)
                    .phoneFont(W.detailSize)
                    .foregroundStyle(C.mute)
            }
            Text("What your agents need from you shows here, from every Mac:")
                .phoneFont(W.detailSize)
                .foregroundStyle(C.mute)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, N.emptyTextTop)
            VStack(alignment: .leading, spacing: N.emptyGap) {
                ForEach(Array(Self.kinds.enumerated()), id: \.offset) { _, kind in
                    HStack(alignment: .center, spacing: N.emptyIconGap) {
                        Image(systemName: kind.symbol)
                            .phoneFont(N.emptyIcon, .medium)
                            .foregroundStyle(C.soft)
                            .frame(width: box, height: box)
                            .background(RoundedRectangle(cornerRadius: N.emptyRadius, style: .continuous).fill(C.raised))
                            .accessibilityHidden(true)
                        Text(kind.text)
                            .phoneFont(N.emptySize, lineHeight: N.emptyLine)
                            .foregroundStyle(C.body)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.top, N.emptyStepsTop)
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, N.emptyTop)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("needsYou.empty")
    }
}

// MARK: The note of "Does not work"

/// The words of the sheet of a note.
struct NeedsYouNoteWords: Equatable, Sendable {
    /// The title in the middle of its head.
    var title: String
    /// Over the field: what the owner answers.
    var ask: String
    var placeholder: String
    /// Under the field: where the words go.
    var hint: String
    /// What VoiceOver calls the field.
    var field: String

    /// A test item's "Does not work".
    static func doesNotWork(_ test: NeedsYouTest) -> NeedsYouNoteWords {
        NeedsYouNoteWords(
            title: "Does not work", ask: "What goes wrong in “\(test.title)”?", placeholder: "The second chart stays empty when…",
            hint: "Your note goes to the agent of \(test.workspace), and it starts on a fix at once.", field: "What goes wrong")
    }
}

/// The owner says what is wrong; Send answers DOES_NOT_WORK with the note,
/// which the engine hands to the workspace's chat, and the agent starts again
/// (CONTRACTS-17.md 7.4.4). Card A3012: also the owner's words to Chief, and
/// his answer to a question of a plan, with their own `words`.
struct NeedsYouNoteSheet: View {
    var words: NeedsYouNoteWords
    var available: @MainActor () -> Bool = { true }
    var valid: @MainActor (String) -> Bool = { _ in true }
    var unavailable = "This test is no longer available. Copy your note before closing."
    var send: @MainActor (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @FocusState private var focused: Bool

    private var trimmed: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            head
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(words.ask)
                        .phoneFont(N.noteAskSize, .medium, lineHeight: N.noteAskLine)
                        .foregroundStyle(C.body)
                        .fixedSize(horizontal: false, vertical: true)
                    TextField(words.placeholder, text: $note, axis: .vertical)
                        .phoneFont(N.noteFieldSize, lineHeight: N.noteFieldLine)
                        .foregroundStyle(C.text)
                        .tint(C.accent)
                        .lineLimit(N.noteFieldMinLines...N.noteFieldMaxLines)
                        .focused($focused)
                        .padding(N.noteFieldInside)
                        .background(RoundedRectangle(cornerRadius: N.noteFieldRadius, style: .continuous).fill(C.bg))
                        .overlay(
                            RoundedRectangle(cornerRadius: N.noteFieldRadius, style: .continuous)
                                .strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline)
                        )
                        .padding(.top, N.noteFieldTop)
                        .accessibilityLabel(words.field)
                        .accessibilityIdentifier("needsYou.note.field")
                    Text(available() ? words.hint : unavailable)
                        .phoneFont(N.noteHintSize, lineHeight: N.noteHintLine)
                        .foregroundStyle(C.mute)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, N.noteHintTop)
                }
                .padding(.horizontal, PhoneTheme.Metric.side)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.surface.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(C.surface)
        .presentationCornerRadius(N.noteRadius)
        .onAppear { focused = true }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.needsYouNote")
    }

    private var head: some View {
        HStack(spacing: W.detailGap) {
            Button("Cancel") { dismiss() }
                .phoneFont(N.noteCancelSize)
                .foregroundStyle(C.soft)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .buttonStyle(PhonePlainStyle())
                .accessibilityIdentifier("needsYou.note.cancel")
            Spacer(minLength: 0)
            // A long title wraps at a large text size, between Cancel and Send.
            Text(words.title)
                .phoneFont(N.noteTitleSize, .semibold)
                .foregroundStyle(C.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            let shown = note
            Button {
                guard available(), !trimmed.isEmpty, valid(trimmed), shown.utf8.elementsEqual(note.utf8) else { return }
                send(trimmed)
                dismiss()
            } label: {
                Text("Send")
                    .phoneFont(N.noteSendSize, .semibold)
                    .foregroundStyle(trimmed.isEmpty ? C.soft : C.bg)
                    .padding(.horizontal, N.noteSendSide)
                    .phoneMinHeight(N.noteSendHeight, text: N.noteSendSize)
                    .background(Capsule().fill(trimmed.isEmpty ? C.hover : C.text))
                    .contentShape(Capsule())
            }
            .buttonStyle(PhonePlainStyle())
            .tapTarget(height: N.noteSendHeight)
            .disabled(trimmed.isEmpty || !available() || !valid(trimmed))
            .accessibilityIdentifier("needsYou.note.send")
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, N.noteHeadTop)
        .frame(minHeight: N.noteHeadHeight)
    }
}

// MARK: The fixture (`--fixture`)

#if DEBUG || targetEnvironment(simulator)
// Compiled where `FixtureHost` is.

/// The fixture host of card A715 sends no progress yet: its dialer is
/// wrapped, so that each reset of the `host` stream holds the progress of the
/// sample workspaces (their stages, `next` lines and test items), and with
/// `--setup-failed` one more workspace, "Stripe checkout", whose setup
/// failed. The app reads them on its real path (`WorkStore`). An answer goes
/// to the fixture host, which takes a command that it does not know with
/// `done`; the item then leaves the tab by the rule of `NeedsYouAnswerState`.
enum NeedsYouFixture {
    /// `inner`, with every reset of the `host` stream made by `add(to:setupFailed:now:)`.
    static func dialer(_ inner: any TransportDialer, setupFailed: Bool) -> any TransportDialer {
        NeedsYouFixtureDialer(inner: inner, setupFailed: setupFailed)
    }

    /// The workspace of `--setup-failed`.
    static let failedID = "ws-checkout"

    /// When the sample progress was computed, on the host's clock: one
    /// value, so that a reconnect brings no newer progress.
    static let updatedMs = FixtureContent.secondTurnMs

    /// The progress of each sample workspace that `snapshot` lists, and the
    /// failed workspace with `setupFailed`.
    static func add(to snapshot: inout BNHostSnapshot, setupFailed: Bool, now: Date) {
        let nowMs = UInt64(max(0, now.timeIntervalSince1970 * 1000))
        let listed = Set(snapshot.workspaces.map(\.workspaceID))
        let known = Set(snapshot.workspaceProgress.map(\.workspaceID))
        snapshot.workspaceProgress += progress(nowMs: nowMs).filter { listed.contains($0.workspaceID) && !known.contains($0.workspaceID) }
        // Card A3012: with `--chief`, the workspaces that Chief's items name.
        addChiefPlaces(to: &snapshot, nowMs: nowMs)
        guard setupFailed, !listed.contains(failedID) else { return }
        var space = BNWorkspace()
        space.workspaceID = failedID
        space.projectID = snapshot.projects.first { $0.name == "fitfight" }?.projectID ?? snapshot.projects.first?.projectID ?? ""
        space.name = "Stripe checkout"
        space.branch = "bern/stripe-checkout"
        space.state = .failed
        space.step = .setup
        space.error.code = .internal
        space.error.message = "pnpm install exited with code 1"
        space.createdMs = nowMs - 25 * 60_000
        snapshot.workspaces.append(space)
    }

    private static let pr = "https://github.com/bern/bastion/pull/"
    private static let hour: UInt64 = 3_600_000

    /// The progress of the sample workspaces (`PhoneSample.workspaces`), as
    /// the engine of card E1712 computes it (CONTRACTS-17.md 7.2, 7.3).
    static func progress(nowMs: UInt64) -> [BNWorkspaceProgress] {
        let early = (row("agent_done", .done), row("committed", .done), row("questions", .done))
        let ready = PhoneShipSample.git(of: PhoneShipSample.readyID).pullRequest.url
        return [
            make(
                "ws-tie", .building, .you, next: "next: the agent finishes",
                left: [
                    row("agent_done", .notDone, .agent, "An agent is working"), row("committed", .notDone, .agent, "4 files not committed"),
                    row("questions", .notDone, .you, "1 approval waits"), row("pr_open", .notDone, .agent, "No PR yet"),
                    row("merge", .notDone, .you, "Merge it"),
                ]),
            make(
                "ws-ide", .building, .working, next: "next: the agent finishes",
                left: [
                    row("agent_done", .notDone, .agent, "An agent is working"), row("committed", .notDone, .agent, "12 files not committed"),
                    early.2, row("pr_open", .notDone, .agent, "No PR yet"), row("merge", .notDone, .you, "Merge it"),
                ]),
            make(
                "ws-strava", .building, .working, next: "next: the agent finishes",
                left: [
                    row("agent_done", .notDone, .agent, "An agent is working"), row("committed", .notDone, .agent, "1 file not committed"),
                    early.2, row("pr_open", .notDone, .agent, "No PR yet"), row("merge", .notDone, .you, "Merge it"),
                ]),
            make(
                "ws-scaleway", .building, .idle, next: "next: commit and push", idleSinceMs: nowMs - 3 * hour,
                left: [
                    early.0, row("committed", .notDone, .agent, "3 files not committed"), early.2,
                    row("pr_open", .notDone, .agent, "No PR yet"), row("merge", .notDone, .you, "Merge it"),
                ]),
            make(
                "ws-voice", .idea, .idle, next: "next: open the PR", idleSinceMs: nowMs - hour / 4,
                left: [early.0, early.1, early.2, row("pr_open", .notDone, .agent, "No PR yet"), row("merge", .notDone, .you, "Merge it")]),
            make(
                "ws-images", .readyForPr, .idle, next: "next: open the PR", idleSinceMs: nowMs - 4 * hour,
                left: [early.0, early.1, early.2, row("pr_open", .notDone, .agent, "No PR yet"), row("merge", .notDone, .you, "Merge it")]),
            make(
                "ws-admin", .inReview, .you, next: "next: you test the three admin charts",
                left: [
                    early.0, early.1, early.2, row("pr_open", .done, url: pr + "212"), row("ci", .done, url: pr + "212/checks"),
                    row("preview", .done, url: "https://admin-charts-git-bern.vercel.app"), row("tested", .notDone, .you, "2 of 2 to test"),
                    row("up_to_date", .done), row("merge", .notDone, .you, "Merge it", url: pr + "212"),
                ],
                tests: [
                    item(
                        "charts", "Test the three admin charts", url: "/admin/charts",
                        steps: ["Log in with the admin account of .env.local", "Open Admin, then Charts", "Switch the range to 30 days"],
                        expect: "Three charts load in under a second, in the colors of the app."),
                    item(
                        "light", "Check the charts in the light theme", url: "http://localhost:3000/admin/charts?theme=light",
                        steps: ["Turn on the light theme in Settings", "Open Admin, then Charts"], expect: "Every line and label stays readable on white."),
                ]),
            make(
                "ws-f1", .inReview, .github, next: "next: checks run",
                left: [
                    early.0, early.1, early.2, row("pr_open", .done, url: pr + "208"), row("ci", .notDone, .github, "3 checks run", url: pr + "208/checks"),
                    row("preview", .notDone, .github, "The preview builds", url: pr + "208"), row("tested", .notDone, .you, "1 of 2 to test"),
                    row("up_to_date", .done), row("merge", .notDone, .you, "Merge it", url: pr + "208"),
                ],
                tests: [
                    item(
                        "laps", "Watch the lap times refresh", url: "https://f1-realtime-git-bern.vercel.app/live",
                        steps: ["Start the replay of the last race", "Keep the live page open for a minute"],
                        expect: "Each lap time changes within a second of the replay."),
                    item(
                        "pit", "Check the pit stop timer", url: "/live/pit", steps: [], expect: "", answer: .later,
                        laterUntilMs: nowMs + UInt64(Limits.testLaterFor * 1000)),
                ]),
            make(
                "ws-glossary", .readyToMerge, .you, next: "next: you merge",
                left: [
                    early.0, early.1, early.2, row("pr_open", .done, url: ready), row("ci", .done, url: ready + "/checks"),
                    row("tested", .done), row("up_to_date", .done), row("merge", .notDone, .you, "Merge it", url: ready),
                ],
                tests: [item("search", "Search a term in French", url: "/glossary?q=garde%20%C3%A0%20vue", steps: [], expect: "", answer: .works)]),
            make(
                "ws-cap", .merged, .nobody, next: "",
                left: [early.0, early.1, early.2, row("pr_open", .done, url: pr + "187"), row("ci", .done), row("up_to_date", .done), row("merge", .done)]),
            make(
                "ws-blend", .inReview, .idle, next: "next: address the review", idleSinceMs: nowMs - 3 * 24 * hour,
                left: [
                    early.0, early.1, early.2, row("pr_open", .done, url: pr + "181"), row("ci", .done),
                    row("reviews", .notDone, .agent, "Changes asked", url: pr + "181"), row("up_to_date", .notDone, .agent, "Behind main"),
                    row("merge", .notDone, .you, "Merge it", url: pr + "181"),
                ]),
        ]
    }

    private static func make(
        _ workspaceID: String, _ stage: BNWorkspaceStage, _ waitsOn: BNWaitsOn, next: String, idleSinceMs: UInt64 = 0, left: [BNLeftRow],
        tests: [BNTestItem] = []
    ) -> BNWorkspaceProgress {
        var progress = BNWorkspaceProgress()
        progress.workspaceID = workspaceID
        progress.stage = stage
        progress.waitsOn = waitsOn
        progress.next = next
        progress.left = left
        progress.tests = tests
        progress.idleSinceMs = idleSinceMs
        progress.updatedMs = updatedMs
        if workspaceID == FixtureChanges.id {
            progress.linesAdded = UInt32(FixtureChanges.summary.added)
            progress.linesRemoved = UInt32(FixtureChanges.summary.removed)
        }
        return progress
    }

    private static func row(_ id: String, _ state: BNLeftState, _ who: BNLeftWho = .unspecified, _ text: String = "", url: String = "") -> BNLeftRow {
        var row = BNLeftRow()
        row.id = id
        row.state = state
        row.who = who
        row.text = text
        row.url = url
        return row
    }

    private static func item(
        _ id: String, _ title: String, url: String, steps: [String], expect: String, answer: BNTestAnswer = .open, laterUntilMs: UInt64 = 0
    ) -> BNTestItem {
        var item = BNTestItem()
        item.id = id
        item.title = title
        item.url = url
        item.steps = steps
        item.expect = expect
        item.answer = answer
        item.laterUntilMs = laterUntilMs
        return item
    }
}

private struct NeedsYouFixtureDialer: TransportDialer {
    let inner: any TransportDialer
    let setupFailed: Bool

    var endpoint: URL? { inner.endpoint }

    func dial() async throws -> any Transport {
        NeedsYouFixtureTransport(inner: try await inner.dial(), setupFailed: setupFailed)
    }
}

/// The fixture's transport, with the reset of the `host` stream made by
/// `NeedsYouFixture.add`. Every other frame passes as it is.
private struct NeedsYouFixtureTransport: Transport {
    let inner: any Transport
    let setupFailed: Bool

    func send(_ frame: Data) async throws {
        try await inner.send(frame)
    }

    func receive() async throws -> Data? {
        guard let frame = try await inner.receive() else { return nil }
        guard case .message(var message)? = try? FrameCodec.decodeFromHost(frame), case .resumeReset(let reset)? = message.body,
            case .host? = reset.state
        else { return frame }
        NeedsYouFixture.add(to: &message.resumeReset.host.snapshot, setupFailed: setupFailed, now: Date())
        return try FrameCodec.encode(message)
    }

    func close() async {
        await inner.close()
    }
}
#endif
