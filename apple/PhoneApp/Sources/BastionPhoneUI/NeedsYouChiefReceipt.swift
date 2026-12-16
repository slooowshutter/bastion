import BastionKit
import Foundation

/// Hold the exact item, host capabilities and visit across the command and the host update.
struct NeedsYouChiefReceipt {
    let id = UUID()
    let machine: PhoneMachineLink.ID
    let item: BNChiefItem
    let checked: Bool
    let homeVisit: UUID?
    var accepted = false

    @MainActor static func link(_ record: String, in model: PhoneModel) -> PhoneMachineLink? {
        guard model.presence.active, let connection = model.connection(ofRecord: record),
              let generation = model.modelListsConnection[record],
              let link = PhoneMachineLink(record, hosts: model.hosts, connection: connection, generation: generation),
              link.id.epoch != nil, link.id.commandGeneration > 0 else { return nil }
        return link
    }

    @MainActor init?(_ chief: NeedsYouChief, in model: PhoneModel, homeVisit: UUID? = nil) {
        guard model.answersOnTheirWay.isEmpty, let source = chief.receiptSource,
              let live = Self.link(chief.recordID, in: model), live.id == source,
              !chief.item.itemID.isEmpty, ChiefState.isOpen(chief.item),
              live.host.work.chief.items.count(where: { $0.itemID == chief.item.itemID }) == 1,
              let item = live.host.work.chief.item(chief.item.itemID), CheckedChiefAnswer.matches(item, chief.item),
              live.host.work.supportsCheckedChiefAnswers == chief.checked,
              !chief.checked || CheckedChiefAnswer.eligible(item),
              chief.samePlace(on: live.host) else { return nil }
        checked = chief.checked
        self.homeVisit = homeVisit
        machine = source
        self.item = item
    }

    func accepts(_ reply: BNChiefItem, choiceID: String, note: String) -> Bool {
        var expected = item
        expected.answeredMs = reply.answeredMs
        expected.choiceID = choiceID
        expected.note = note
        return reply.answeredMs > 0 && CheckedChiefAnswer.matches(reply, expected)
    }
}

extension NeedsYouAnswers {
    func dismissChiefReceipt(_ id: UUID? = nil) {
        if id == nil || chiefSubmission?.id == id { chiefSubmission = nil }
    }

    func staleChiefReceipt(in model: PhoneModel) -> UUID? {
        guard let sent = chiefSubmission else { return nil }
        guard visiting == (sent.homeVisit == nil), interruption == nil, model.answersOnTheirWay.isEmpty,
              let live = NeedsYouChiefReceipt.link(sent.machine.source.recordID, in: model),
              live.id == sent.machine, live.host.work.supportsCheckedChiefAnswers == sent.checked else { return sent.id }
        // The Mac publishes the answered item before replying, so it may already be off the list.
        let current = live.host.work.chief.items.filter { $0.itemID == sent.item.itemID }
        if let item = current.first, current.count != 1 || !CheckedChiefAnswer.matches(item, sent.item) { return sent.id }
        return nil
    }

    func confirmedChief(in model: PhoneModel, homeVisit: UUID? = nil) -> UUID? {
        guard let sent = chiefSubmission, sent.homeVisit == homeVisit, sent.accepted, staleChiefReceipt(in: model) == nil else { return nil }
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
              receipt.homeVisit == nil, CheckedChiefAnswer.matches(receipt.item, chief.item), answers.state.chiefSending.count == 1,
              answers.state.chiefSending[chief.key] != nil, answers.state.sending.isEmpty,
              let index = visible.firstIndex(where: { $0.key == chief.key && $0.receiptSource == receipt.machine && CheckedChiefAnswer.matches($0.item, chief.item) }),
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
              row.recordID.utf8.elementsEqual(key.recordID.utf8), row.receiptSource == source, CheckedChiefAnswer.matches(item, row.item),
              let live = NeedsYouChiefReceipt.link(key.recordID, in: model), live.id == source,
              live.host.work.chief.items.count(where: { $0.itemID == key.itemID }) == 1,
              let current = live.host.work.chief.item(key.itemID), CheckedChiefAnswer.matches(item, current) else { return .cancel }
        let keys = visible.map(\.key)
        if keys == order { return .waiting }
        guard keys == order.filter({ $0 != answered }) else { return .cancel }
        // A refusal can retire the old card too. Only this phone's confirmed reply permits a scroll.
        guard answers.confirmedChief(in: model) == submission else { return .waiting }
        return answers.state.chiefSending.isEmpty ? .reveal : .cancel
    }

}
