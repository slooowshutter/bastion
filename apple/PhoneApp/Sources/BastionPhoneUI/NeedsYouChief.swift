import BastionKit
import Foundation
import os

// Card A3012 (CONTRACTS-30.md 11.2 rule 1, which repeats 10.4, and section
// 7). Chief's open items on the phone's "Needs you": a question, with its
// choices or none; the final result of a workspace that Chief steered, with
// what Chief decided there for the owner; and the test of a lane of a plan.
// They come from each Mac's `WorkState.chief.items` (the open ones, which
// card A3000 folds), first in the list, the oldest first, each one whole.
//
// An answer (`answer_chief_item`) goes once, however often the owner taps:
// the item shows "Sending…" until its Mac answers. Taken, it leaves for good
// (an item is answered once, 7 rule 1). An item that the Mac stops listing
// was answered elsewhere: it leaves at once, and an answer of this phone that
// the Mac refused for that alone shows no error. The views are in
// NeedsYouChiefCard.swift.

private let chiefLog = Logger(subsystem: "com.marclamy.bastion", category: "needs-you")

/// One item of one Mac.
struct NeedsYouChiefKey: Hashable, Sendable {
    var recordID: String
    var itemID: String

    var id: String { recordID + "/" + itemID }
}

/// An open item of Chief on a paired Mac, as its card shows it.
struct NeedsYouChief: Identifiable, Equatable, Sendable {
    var recordID: String
    var item: BNChiefItem
    /// The workspace it names, as the Mac lists it, and that workspace's
    /// project. Empty when it names none, or one the list does not show
    /// (archived, restoring, or not known).
    var workspace: String
    var project: String
    /// A test: the titles of its plan and of its lane, while the Mac holds
    /// the plan open. Empty otherwise.
    var plan: String
    var lane: String
    var machine: PhoneMachine
    /// How long it has waited: "now", "6m", "2h".
    var age: String
    /// The choice of the answer on its way ("" for the owner's words alone),
    /// or nil.
    var sending: String?
    /// Why the last answer was not taken, or nil.
    var failure: String?
    var receiptSource: PhoneMachineLink.ID?
    var checked = false
    var workspaceCreated: UInt64?
    var projectID: String?

    @MainActor func samePlace(on host: PhoneHost) -> Bool {
        guard PhoneRoot.machine(of: host.record) == machine else { return false }
        if !item.planID.isEmpty {
            let current = host.work.chief.plan(item.planID)
            guard (current?.title ?? "").utf8.elementsEqual(plan.utf8),
                  (current?.lanes.first(where: { $0.laneID == item.laneID })?.title ?? "").utf8.elementsEqual(lane.utf8)
            else { return false }
        }
        guard !item.workspaceID.isEmpty else { return workspace.isEmpty && project.isEmpty }
        let spaces = host.work.workspaces.filter { $0.workspaceID == item.workspaceID && PhoneRoot.isListed($0) }
        guard let space = spaces.first else { return workspaceCreated == nil && workspace.isEmpty }
        let projects = host.work.projects.filter { $0.projectID == space.projectID }
        return spaces.count == 1 && projects.count <= 1 && space.createdMs == workspaceCreated && space.projectID == projectID
            && (space.name.isEmpty ? "New workspace" : space.name).utf8.elementsEqual(workspace.utf8)
            && (projects.first?.name ?? "").utf8.elementsEqual(project.utf8)
    }

    func samePresentation(as other: Self) -> Bool {
        receiptSource == other.receiptSource && checked == other.checked && machine == other.machine
            && workspaceCreated == other.workspaceCreated && projectID == other.projectID
            && workspace.utf8.elementsEqual(other.workspace.utf8) && project.utf8.elementsEqual(other.project.utf8)
            && plan.utf8.elementsEqual(other.plan.utf8) && lane.utf8.elementsEqual(other.lane.utf8)
            && CheckedChiefAnswer.matches(item, other.item)
    }

    var key: NeedsYouChiefKey { NeedsYouChiefKey(recordID: recordID, itemID: item.itemID) }
    var id: String { key.id }

    /// It names a workspace that the Mac lists: that workspace opens from it
    /// (10.4 rule 4).
    var opensWorkspace: Bool { !item.workspaceID.isEmpty && !workspace.isEmpty }

    /// A test of a plan that the Mac holds: the plan opens from it.
    var opensPlan: Bool { item.kind == .test && !item.planID.isEmpty && !plan.isEmpty }

    /// Its title: a question's and a test's own; a result is named by its
    /// workspace, which is its title (section 7).
    var title: String {
        switch item.kind {
        case .result:
            let name = item.title.isEmpty ? workspace : item.title
            return name.isEmpty ? "The result of a workspace" : "The result of \(name)"
        case .test:
            guard item.title.isEmpty else { return item.title }
            return lane.isEmpty ? "Test a lane of a plan" : "Test \(lane)"
        default:
            return item.title.isEmpty ? "A question from Chief" : item.title
        }
    }

    /// Where it is, over its title: "tokyo · Bastion", with the Mac's name
    /// when the list holds items of more than one Mac. A test with no
    /// workspace says its plan.
    func place(manyMachines: Bool) -> String {
        let at = workspace.isEmpty && item.kind == .test ? plan : workspace
        return [at, workspace.isEmpty ? "" : project, manyMachines ? machine.name : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// An answer on its way: the item as its card showed it, and the choice.
struct NeedsYouChiefSent: Equatable, Sendable {
    var chief: NeedsYouChief
    var choiceID: String
}

/// One answer that a result or a test offers.
struct NeedsYouChiefAnswer: Equatable, Sendable, Identifiable {
    var choiceID: String
    var title: String
    /// Drawn filled: the answer that says yes.
    var filled: Bool
    /// It goes only with the owner's words: "Something is wrong", "Does not
    /// work".
    var needsNote: Bool

    var id: String { choiceID }
}

/// The words of Chief's items, as the phone's "Needs you" says them.
enum NeedsYouChiefWords {
    /// The head of their group.
    static let head = "From Chief"

    /// The choices of a result and of a test (CONTRACTS-30.md 2.2).
    static let right = "right"
    static let wrong = "wrong"
    static let works = "works"
    static let doesNotWork = "does_not_work"

    /// The two answers of a result or a test, the one that needs a note
    /// first, as the buttons of a test item sit: empty for a question,
    /// whose choices are its own.
    static func answers(of item: BNChiefItem) -> [NeedsYouChiefAnswer] {
        let pair: [(String, Bool)]
        switch item.kind {
        case .result: pair = [(wrong, true), (right, false)]
        case .test: pair = [(doesNotWork, true), (works, false)]
        default: return []
        }
        return pair.map { NeedsYouChiefAnswer(choiceID: $0.0, title: label($0.0, of: item), filled: !$0.1, needsNote: $0.1) }
    }

    /// The label of a choice: the Mac's; for a choice of the contract that
    /// it gives no label for, the contract's words.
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

    /// True when an answer with `choiceID` needs the owner's words (section
    /// 7 rules 2 and 3, 8.5 step 5): "Something is wrong", "Does not work",
    /// and a question answered with no choice.
    static func needsNote(_ item: BNChiefItem, choiceID: String) -> Bool {
        switch item.kind {
        case .result: choiceID == wrong
        case .test: choiceID == doesNotWork
        default: choiceID.isEmpty
        }
    }

    /// Why nothing was sent: the words that the answer needs are empty.
    static func noNote(_ item: BNChiefItem) -> String {
        switch item.kind {
        case .result: "Say what is wrong first: your note goes to Chief."
        case .test: "Say what does not work first: your note goes to the agent of the lane."
        default: "Write your answer first: it goes to Chief."
        }
    }

    /// An address without its scheme, so its site shows first.
    static func shown(_ address: String) -> String {
        guard let scheme = address.range(of: "://") else { return address }
        return String(address[scheme.upperBound...])
    }

    /// The sheet of the owner's words for `choiceID` of `chief`: "" is a
    /// question's own answer.
    static func note(_ chief: NeedsYouChief, choiceID: String) -> NeedsYouNoteWords {
        switch chief.item.kind {
        case .result:
            let name = chief.item.title.isEmpty ? chief.workspace : chief.item.title
            return NeedsYouNoteWords(
                title: label(choiceID, of: chief.item), ask: name.isEmpty ? "What is wrong?" : "What is wrong in the result of \(name)?",
                placeholder: "The login still fails on Safari after…", hint: "Your note goes to Chief with your answer.", field: "What is wrong")
        case .test:
            let name = chief.lane.isEmpty ? chief.title : chief.lane
            return NeedsYouNoteWords(
                title: label(choiceID, of: chief.item), ask: "What goes wrong in “\(name)”?", placeholder: "The badge stays empty when…",
                hint: "Your note goes to the agent of the lane, and it works on it again.", field: "What goes wrong")
        default:
            return NeedsYouNoteWords(
                title: "Your answer", ask: chief.title, placeholder: "Your own answer…", hint: "It goes to Chief, in your words.",
                field: "Your answer")
        }
    }
}

// MARK: The answers

extension NeedsYouAnswers {
    /// Card A3012. `choiceID` (empty: the owner's words alone) and `note`
    /// for `chief`, on the connection of its Mac.
    func answerChief(_ chief: NeedsYouChief, choiceID: String, note: String, model: PhoneModel,
                     home: PhoneHomeTestVisit? = nil, permits: (@MainActor () -> Bool)? = nil) {
        guard let host = model.hosts.first(where: { $0.id == chief.recordID }),
              host.work.supportsCheckedChiefAnswers == chief.checked else { return }
        if home != nil {
            guard chief.checked, chief.item.kind == .question, !choiceID.isEmpty, note.isEmpty else { return }
        }
        let visit = listVisit
        if chief.checked || permits != nil {
            if let sent = chiefSubmission, sent.accepted, sent.machine == chief.receiptSource,
               CheckedChiefAnswer.matches(sent.item, chief.item) { return }
            guard let permits, permits(), (home?.visible() ?? visiting), (home == nil) == visiting,
                  interruption == nil, pendingReopen == nil, state.sending.isEmpty, state.chiefSending.isEmpty,
                  NeedsYouChiefReceipt(chief, in: model, homeVisit: home?.id) != nil else { return }
            dismissTestReceipt()
        }
        answerChief(chief, choiceID: choiceID, note: note, model: model, home: home, permits: {
            // Legacy submissions are already accepted locally. Leaving retires only their receipt.
            guard let permits else { return !chief.checked && home == nil }
            return self.listVisit == visit && home?.visible() != false && permits()
        }, send: nil) { [weak model] in
            model?.hosts.first { $0.id == chief.recordID }?.work.chief.item(chief.item.itemID) != nil
        }
    }

    /// The answer, with its way to the Mac given (`nil`: no connection).
    /// A second answer while one is on its way does nothing. `listed` says
    /// whether the Mac still lists the item, once it refused the answer.
    func answerChief(
        _ chief: NeedsYouChief, choiceID: String, note: String, model: PhoneModel? = nil,
        home: PhoneHomeTestVisit? = nil, permits: @escaping @MainActor () -> Bool = { true },
        send: (@Sendable (String, String, String) async throws -> Void)?,
        listed: @escaping @MainActor () -> Bool
    ) {
        let key = chief.key
        guard state.chiefSending[key] == nil, !state.chiefAnswered.contains(key) else { return }
        dismissChiefReceipt()
        let request = chief.checked ? CheckedChiefAnswer.request(chief.item, choiceID: choiceID, note: note) : nil
        if chief.checked && request == nil { return }
        let words = request?.answer.note ?? note.trimmingCharacters(in: .whitespacesAndNewlines)
        if NeedsYouChiefWords.needsNote(chief.item, choiceID: choiceID), words.isEmpty {
            state.chiefFailed[key] = NeedsYouChiefWords.noNote(chief.item)
            return
        }
        let connection = model?.connection(ofRecord: chief.recordID)
        let legacy = model?.hosts.first(where: { $0.id == chief.recordID }).flatMap { host in
            host.record.firstHostID.map { (id: $0, generation: host.commandGeneration) }
        }
        guard connection != nil || send != nil else {
            chiefLog.error("answer_chief_item not sent: no connection to its Mac")
            state.chiefFailed[key] = Self.notSent(chief.machine.name)
            return
        }
        var shown = chief
        shown.sending = nil
        shown.failure = nil
        state.chiefSending[key] = NeedsYouChiefSent(chief: shown, choiceID: choiceID)
        state.chiefFailed[key] = nil
        let itemID = chief.item.itemID
        let machine = chief.machine.name
        let receipt = (visiting || home != nil) && interruption == nil
            ? model.flatMap { NeedsYouChiefReceipt(chief, in: $0, homeVisit: home?.id) } : nil
        chiefSubmission = receipt
        let origin = listVisit
        Task {
            var failure: String?
            let unconfirmed = "Answer unconfirmed. Check the current item on this Mac before trying again."
            defer {
                self.state.chiefSending[key] = nil
                if let receipt, self.chiefSubmission?.accepted != true { self.dismissChiefReceipt(receipt.id) }
            }
            guard permits() else { return }
            do {
                if let connection, let model {
                    if let receipt {
                        guard NeedsYouChiefReceipt(chief, in: model, homeVisit: home?.id) != nil,
                              !chief.checked || self.chiefSubmission?.id == receipt.id else { return }
                    } else {
                        guard !chief.checked, chief.receiptSource == nil,
                              model.hosts.first(where: { $0.id == chief.recordID })?.work.supportsCheckedChiefAnswers == false
                        else { return }
                    }
                    let reply: BNChiefItem
                    if let request, let source = receipt?.machine {
                        reply = try await connection.answerCurrentChiefItem(
                            request, generation: source.commandGeneration, expectedHostID: source.source.hostID)
                    } else {
                        guard !chief.checked, let legacy else { return }
                        var original = BNAnswerChiefItem()
                        original.itemID = itemID
                        original.choiceID = choiceID
                        original.note = words
                        reply = try await connection.answerChiefItem(
                            original, generation: legacy.generation, expectedHostID: legacy.id)
                    }
                    if let receipt, await connection.chatActionGeneration == receipt.machine.commandGeneration,
                       self.chiefSubmission?.id == receipt.id, self.staleChiefReceipt(in: model) == nil,
                       home?.visible() != false, let live = model.hosts.first(where: { $0.id == chief.recordID }),
                       chief.samePlace(on: live), receipt.accepts(reply, choiceID: choiceID, note: words) {
                        self.chiefSubmission?.accepted = true
                    } else if chief.checked {
                        failure = unconfirmed
                    }
                } else if let send {
                    try await send(itemID, choiceID, words)
                }
            } catch let refused as CommandError {
                chiefLog.error("Chief answer refused: \(refused.code.rawValue, privacy: .public)")
                if chief.checked { failure = unconfirmed }
                else if listed() { failure = refused.message.isEmpty ? Self.notSent(machine) : "Not taken: \(refused.message)" }
            } catch {
                chiefLog.error("Chief answer failed: \(String(describing: type(of: error)), privacy: .public)")
                failure = chief.checked ? unconfirmed : Self.notSent(machine)
            }
            if let failure {
                if !chief.checked { self.state.chiefFailed[key] = failure }
                else if let home { home.report(failure) }
                else if origin != nil && origin == self.listVisit { self.interruption = failure }
            } else if !chief.checked {
                self.state.chiefAnswered.insert(key)
            }
        }
    }
}

extension NeedsYouValues {
    /// Card A3012. The open items of Chief of `hosts`, the oldest first (by
    /// the time its Mac made it, then the order of the Macs, then its ID),
    /// with the answers of this phone: one taken stays out, and one on its
    /// way keeps its card, also once its Mac stopped listing it.
    @MainActor
    static func chief(of hosts: [PhoneHost], answers: NeedsYouAnswerState, nowMs: UInt64, model: PhoneModel? = nil) -> [NeedsYouChief] {
        var made: [(host: Int, chief: NeedsYouChief)] = []
        for (index, host) in hosts.enumerated() {
            let work = host.work
            guard !work.chief.items.isEmpty else { continue }
            let source = model.flatMap { NeedsYouChiefReceipt.link(host.id, in: $0)?.id }
            let machine = PhoneRoot.machine(of: host.record)
            for item in work.chief.items where ChiefState.isOpen(item) {
                let key = NeedsYouChiefKey(recordID: host.id, itemID: item.itemID)
                guard !answers.chiefAnswered.contains(key) else { continue }
                let space = item.workspaceID.isEmpty ? nil : work.workspaces.first { $0.workspaceID == item.workspaceID && PhoneRoot.isListed($0) }
                let plan = item.planID.isEmpty ? nil : work.chief.plan(item.planID)
                let chief = NeedsYouChief(
                    recordID: host.id, item: item, workspace: space.map { $0.name.isEmpty ? "New workspace" : $0.name } ?? "",
                    project: space.flatMap { space in work.projects.first { $0.projectID == space.projectID }?.name } ?? "",
                    plan: plan?.title ?? "", lane: plan?.lanes.first { $0.laneID == item.laneID }?.title ?? "", machine: machine,
                    age: PhoneFormat.age(seconds: Int((nowMs > item.createdMs ? nowMs - item.createdMs : 0) / 1000)),
                    sending: answers.chiefSending[key]?.choiceID, failure: answers.chiefFailed[key], receiptSource: source,
                    checked: work.supportsCheckedChiefAnswers, workspaceCreated: space?.createdMs, projectID: space?.projectID)
                made.append((index, chief))
            }
        }
        for sent in answers.chiefSending.values where !made.contains(where: { $0.chief.key == sent.chief.key }) {
            var chief = sent.chief
            chief.sending = sent.choiceID
            made.append((hosts.firstIndex { $0.id == chief.recordID } ?? hosts.count, chief))
        }
        return made.sorted { a, b in
            let x = a.chief.item, y = b.chief.item
            if x.createdMs != y.createdMs { return x.createdMs < y.createdMs }
            if a.host != b.host { return a.host < b.host }
            return x.itemID < y.itemID
        }
        .map(\.chief)
    }
}
