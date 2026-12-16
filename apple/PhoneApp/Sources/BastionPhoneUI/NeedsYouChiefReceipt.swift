import BastionKit
import Foundation

/// Keep the question as displayed. The owner's answer is checked at the command reply only.
struct NeedsYouChiefReceipt {
    let id = UUID()
    let machine: PhoneMachineLink.ID
    let item: BNChiefItem
    var accepted = false

    @MainActor static func link(_ record: String, in model: PhoneModel) -> PhoneMachineLink? {
        guard model.presence.active, let connection = model.connection(ofRecord: record),
              let generation = model.modelListsConnection[record],
              let link = PhoneMachineLink(record, hosts: model.hosts, connection: connection, generation: generation),
              link.id.epoch != nil, link.id.commandGeneration > 0 else { return nil }
        return link
    }

    @MainActor init?(_ chief: NeedsYouChief, in model: PhoneModel) {
        guard model.answersOnTheirWay.isEmpty, let source = chief.receiptSource,
              let live = Self.link(chief.recordID, in: model), live.id == source,
              !chief.item.itemID.isEmpty, ChiefState.isOpen(chief.item),
              live.host.work.chief.items.count(where: { $0.itemID == chief.item.itemID }) == 1,
              live.host.work.chief.item(chief.item.itemID) == chief.item else { return nil }
        machine = source
        item = chief.item
    }

    func accepts(_ reply: BNChiefItem, choiceID: String, note: String) -> Bool {
        var expected = item
        expected.answeredMs = reply.answeredMs
        expected.choiceID = choiceID
        expected.note = note
        return reply.answeredMs > 0 && reply == expected && reply.itemID.utf8.elementsEqual(item.itemID.utf8)
            && reply.choiceID.utf8.elementsEqual(choiceID.utf8) && reply.note.utf8.elementsEqual(note.utf8)
    }
}

extension NeedsYouAnswers {
    func dismissChiefReceipt(_ id: UUID? = nil) {
        if id == nil || chiefSubmission?.id == id { chiefSubmission = nil }
    }

    func staleChiefReceipt(in model: PhoneModel) -> UUID? {
        guard let sent = chiefSubmission else { return nil }
        guard visiting, interruption == nil, model.answersOnTheirWay.isEmpty,
              let live = NeedsYouChiefReceipt.link(sent.machine.source.recordID, in: model),
              live.id == sent.machine else { return sent.id }
        // The Mac publishes the answered item before replying, so it may already be off the list.
        let current = live.host.work.chief.items.filter { $0.itemID == sent.item.itemID }
        if !current.isEmpty, current != [sent.item] { return sent.id }
        return nil
    }

    func confirmedChief(in model: PhoneModel) -> UUID? {
        guard let sent = chiefSubmission, sent.accepted, staleChiefReceipt(in: model) == nil else { return nil }
        return sent.id
    }
}

/// Keep the next decision as it was when the owner answered, even if the list changes before the reply.
struct NeedsYouNextChief {
    let submission: UUID
    let key: NeedsYouChiefKey
    private let answered: NeedsYouChiefKey
    private let source: PhoneMachineLink.ID
    private let item: BNChiefItem
    private let order: [NeedsYouChiefKey]
    private let filter: NeedsYouFilter

    @MainActor init?(after chief: NeedsYouChief, visible: [NeedsYouChief], filter: NeedsYouFilter, answers: NeedsYouAnswers) {
        guard answers.visiting, let receipt = answers.chiefSubmission, receipt.machine == chief.receiptSource,
              receipt.item == chief.item, answers.state.chiefSending.count == 1,
              answers.state.chiefSending[chief.key] != nil, answers.state.sending.isEmpty,
              let index = visible.firstIndex(where: { $0.key == chief.key && $0.receiptSource == receipt.machine && $0.item == chief.item }),
              visible.indices.contains(index + 1) else { return nil }
        let next = visible[index + 1]
        let keys = visible.map(\.key)
        guard Set(keys).count == keys.count, next.sending == nil, let source = next.receiptSource,
              !next.item.itemID.isEmpty, ChiefState.isOpen(next.item) else { return nil }
        submission = receipt.id
        key = next.key
        answered = chief.key
        self.source = source
        item = next.item
        order = keys
        self.filter = filter
    }

    @MainActor func state(visible: [NeedsYouChief], filter: NeedsYouFilter, answers: NeedsYouAnswers, model: PhoneModel) -> NeedsYouNextTest.State {
        guard self.filter == filter, answers.chiefSubmission?.id == submission, answers.staleChiefReceipt(in: model) == nil,
              answers.state.sending.isEmpty, answers.state.chiefSending.keys.allSatisfy({ $0 == answered }),
              let row = visible.first(where: { $0.key == key }), row.sending == nil,
              row.recordID.utf8.elementsEqual(key.recordID.utf8), row.receiptSource == source, matches(row.item),
              let live = NeedsYouChiefReceipt.link(key.recordID, in: model), live.id == source,
              live.host.work.chief.items.count(where: { $0.itemID == key.itemID }) == 1,
              let current = live.host.work.chief.item(key.itemID), matches(current) else { return .cancel }
        let keys = visible.map(\.key)
        if keys == order { return .waiting }
        guard keys == order.filter({ $0 != answered }) else { return .cancel }
        // A refusal can retire the old card too. Only this phone's confirmed reply permits a scroll.
        guard answers.confirmedChief(in: model) == submission else { return .waiting }
        return answers.state.chiefSending.isEmpty ? .reveal : .cancel
    }

    private func matches(_ other: BNChiefItem) -> Bool {
        // Protobuf string equality alone accepts canonically equivalent replacements.
        func same(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }
        return item == other && same(item.itemID, other.itemID) && same(item.threadID, other.threadID)
            && same(item.workspaceID, other.workspaceID) && same(item.planID, other.planID) && same(item.laneID, other.laneID)
            && same(item.title, other.title) && same(item.body, other.body) && same(item.pullRequestURL, other.pullRequestURL)
            && same(item.cost, other.cost) && same(item.choiceID, other.choiceID) && same(item.note, other.note)
            && zip(item.choices, other.choices).allSatisfy { same($0.choiceID, $1.choiceID) && same($0.label, $1.label) }
            && zip(item.decisions, other.decisions).allSatisfy { same($0.question, $1.question) && same($0.answer, $1.answer) }
    }
}
