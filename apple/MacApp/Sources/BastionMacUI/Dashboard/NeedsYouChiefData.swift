import Foundation
import BastionKit

// Card A3003 (CONTRACTS-30.md 10.4 and 7). Chief's open items on "Needs you":
// a question, with its choices or none; the final result of a workspace that
// Chief steered, with what Chief decided there for the owner; and the test of
// a lane of a plan. They are read from each host's `WorkState.chief.items`
// (the open ones, which card A3000 folds), with the workspace that each
// names and the plan of a test, as plain values. They come first in the list,
// under "From Chief", the oldest first.
//
// What the page does with them (the answer, the pin in front, "Sending…") is
// in NeedsYouTestsModel.swift, by the rules of the A959 blocker; their views
// are in NeedsYouChiefFront.swift.

/// What an item's card shows: the item as the host gave it, every word of it. An answer goes only while the host
/// still lists that very item, open, with these words.
struct NeedsYouChiefCard: Equatable, Sendable {
    /// Host and item.
    let key: String
    let item: BNChiefItem
    var current: NeedsYouCurrentChief?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.key == rhs.key && lhs.current == rhs.current && CheckedChiefAnswer.matches(lhs.item, rhs.item)
    }
}

/// One open item of Chief on a host.
struct NeedsYouChief: Equatable, Identifiable, Sendable {
    let hostID: String
    let hostName: String
    let item: BNChiefItem
    /// The workspace it names, as the host lists it: its name and its project. Empty when it names none, or one that
    /// the host does not list (or that is archived).
    let workspace: String
    let project: String
    /// A test: the title of its plan, while the host holds that plan open. Empty otherwise.
    let plan: String
    var current: NeedsYouCurrentChief?

    /// Host and item.
    var id: String { NeedsYouKey.chief(hostID, item.itemID) }
    var card: NeedsYouChiefCard { NeedsYouChiefCard(key: id, item: item, current: current) }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.card == rhs.card && lhs.hostID.utf8.elementsEqual(rhs.hostID.utf8)
            && lhs.hostName.utf8.elementsEqual(rhs.hostName.utf8) && lhs.workspace.utf8.elementsEqual(rhs.workspace.utf8)
            && lhs.project.utf8.elementsEqual(rhs.project.utf8) && lhs.plan.utf8.elementsEqual(rhs.plan.utf8)
    }

    /// True when it names a workspace that the host lists: that workspace opens from it.
    var opensWorkspace: Bool { !item.workspaceID.isEmpty && !workspace.isEmpty }

    /// What the list and the card call it: a question's and a test's own title; a result is named by its workspace,
    /// which is its title (CONTRACTS-30.md 7).
    var title: String {
        switch item.kind {
        case .result:
            let name = item.title.isEmpty ? workspace : item.title
            return name.isEmpty ? "The result of a workspace" : "The result of \(name)"
        case .test:
            guard item.title.isEmpty else { return item.title }
            return plan.isEmpty ? "Test a lane of a plan" : "Test a lane of \(plan)"
        default:
            return item.title.isEmpty ? "A question from Chief" : item.title
        }
    }

    /// Under its title in the list: its kind, then where it is. "Question · tokyo, Bastion", "Test · Ten things
    /// from the walk".
    var place: String {
        let at = item.kind == .test && !plan.isEmpty ? plan : [workspace, project].filter { !$0.isEmpty }.joined(separator: ", ")
        return [NeedsYouChiefWords.kind(item.kind), at].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Every open item of `hosts`, the oldest first: by the time its host made it, then the order of the hosts, then
    /// its ID.
    static func all(_ hosts: [WorkHost]) -> [NeedsYouChief] {
        var made: [(host: Int, chief: NeedsYouChief)] = []
        for (index, host) in hosts.enumerated() {
            let work = host.work
            for item in work.chief.items where ChiefState.isOpen(item) {
                let workspace =
                    item.workspaceID.isEmpty
                    ? nil : work.workspaces.first { $0.workspaceID == item.workspaceID && NeedsYouWorkState.counts($0) }
                let project = workspace.flatMap { workspace in work.projects.first { $0.projectID == workspace.projectID } }?.name ?? ""
                let name = workspace.map { $0.name.isEmpty ? "New workspace" : $0.name } ?? ""
                let plan = item.planID.isEmpty ? "" : work.chief.plan(item.planID)?.title ?? ""
                made.append(
                    (index, NeedsYouChief(hostID: host.chip.id, hostName: host.chip.name, item: item, workspace: name, project: project, plan: plan)))
            }
        }
        var seen: Set<String> = []
        return made.sorted { a, b in
            let x = a.chief.item, y = b.chief.item
            if x.createdMs != y.createdMs { return x.createdMs < y.createdMs }
            if a.host != b.host { return a.host < b.host }
            return x.itemID < y.itemID
        }
        .map(\.chief)
        .filter { seen.insert($0.id).inserted }
    }
}

/// One answer that a card offers: a choice of the host's, sent alone or with the note.
struct NeedsYouChiefAnswer: Equatable, Identifiable, Sendable {
    let choiceID: String
    let title: String
    let look: NeedsYouButton.Look
    /// It goes only with a note: "Something is wrong", "Does not work".
    let needsNote: Bool

    var id: String { choiceID }
}

/// The words of Chief's items, as "Needs you" says them.
enum NeedsYouChiefWords {
    /// The head of their group in the list.
    static let head = "From Chief"

    /// The choices of a result and of a test (CONTRACTS-30.md 2.2).
    static let right = "right"
    static let wrong = "wrong"
    static let works = "works"
    static let doesNotWork = "does_not_work"

    /// "Question", "Result", "Test". A kind this app does not know is drawn as a question: it has its choices, or a
    /// note.
    static func kind(_ kind: BNChiefItemKind) -> String {
        switch kind {
        case .result: "Result"
        case .test: "Test"
        default: "Question"
        }
    }

    /// The answers of a result and of a test, the one that needs a note first (the web's "deny" first), each with
    /// the host's label. A question's choices are its own (`item.choices`), each sent at once.
    static func answers(of item: BNChiefItem) -> [NeedsYouChiefAnswer] {
        let pair: [(String, NeedsYouButton.Look, Bool)]
        switch item.kind {
        case .result: pair = [(wrong, .soft, true), (right, .solid, false)]
        case .test: pair = [(doesNotWork, .soft, true), (works, .solid, false)]
        default: return []
        }
        return pair.map { id, look, needsNote in
            NeedsYouChiefAnswer(choiceID: id, title: label(id, of: item), look: look, needsNote: needsNote)
        }
    }

    /// The label of a choice: the host's; for a choice of the contract it gives no label for, the contract's words.
    static func label(_ choiceID: String, of item: BNChiefItem) -> String {
        if let choice = item.choices.first(where: { $0.choiceID == choiceID }), !choice.label.isEmpty { return choice.label }
        switch choiceID {
        case right: return "Looks right"
        case wrong: return "Something is wrong"
        case works: return "Works"
        case doesNotWork: return "Does not work"
        default: return choiceID
        }
    }

    /// True when an answer with `choiceID` needs the owner's note (CONTRACTS-30.md 7 rules 2 and 3, 8.5 step 5):
    /// "Something is wrong", "Does not work", and a question answered with no choice.
    static func needsNote(_ item: BNChiefItem, choiceID: String) -> Bool {
        switch item.kind {
        case .result: choiceID == wrong
        case .test: choiceID == doesNotWork
        default: choiceID.isEmpty
        }
    }

    /// Why a click sent nothing: the note it needs is empty.
    static func noNote(_ item: BNChiefItem) -> String {
        switch item.kind {
        case .result: "Say what is wrong first: your note goes to Chief."
        case .test: "Say what does not work first: your note goes to the agent of the lane."
        default: "Write your answer first: it goes to Chief."
        }
    }

    /// What "Done today" says of an answer: the choice ("Euros", "Looks right"), with the first line of its note;
    /// a note alone as "You said: …".
    static func how(_ item: BNChiefItem, choiceID: String, note: String) -> String {
        let line = note.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? ""
        guard !choiceID.isEmpty else { return line.isEmpty ? "Answered" : "You said: \(line)" }
        let label = label(choiceID, of: item)
        return line.isEmpty ? label : "\(label): \(line)"
    }

    /// The line above an item's card: what waits on the owner, and since when, on the host's clock ("Chief waits for
    /// your answer", ", for 6 min").
    static func line(_ item: BNChiefItem, nowMs: UInt64) -> (words: String, since: String) {
        let span = item.createdMs > 0 && nowMs >= item.createdMs ? NeedsYouWords.span(Double(nowMs - item.createdMs) / 1000) : nil
        switch item.kind {
        case .result: return ("Chief says it is done", span.map { ", \($0) ago" } ?? "")
        case .test: return ("Its lane waits for your test", span.map { ", for \($0)" } ?? "")
        default: return ("Chief waits for your answer", span.map { ", for \($0)" } ?? "")
        }
    }

    /// How long an item has waited, in the list's words ("6 min"); nil when its host gave no time.
    static func waited(_ item: BNChiefItem, nowMs: UInt64) -> String? {
        guard item.createdMs > 0, nowMs >= item.createdMs else { return nil }
        return NeedsYouWords.span(Double(nowMs - item.createdMs) / 1000)
    }

    /// The words of a PR's button: `ChiefLinks`'s label ("PR #176", or the host of another address), else "the PR".
    static func pullRequest(_ address: String) -> String {
        ChiefLinks.pullRequest(address)?.label ?? "the PR"
    }

    /// An address without its scheme, so its domain shows first.
    static func shown(_ address: String) -> String {
        guard let scheme = address.range(of: "://") else { return address }
        return String(address[scheme.upperBound...])
    }
}
