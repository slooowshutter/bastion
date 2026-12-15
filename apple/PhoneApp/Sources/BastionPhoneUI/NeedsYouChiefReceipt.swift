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
