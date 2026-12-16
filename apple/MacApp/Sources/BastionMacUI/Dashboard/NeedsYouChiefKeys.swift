import AppKit
import BastionKit
import SwiftUI

extension NeedsYouChief {
    var hasQuestionKeys: Bool {
        guard item.kind == .question, !item.itemID.isEmpty, ChiefState.isOpen(item) else { return false }
        var ids = Set<String>(), labels = Set<String>()
        for choice in item.choices {
            let label = choice.label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !choice.choiceID.isEmpty, !choice.choiceID.contains(where: \.isWhitespace), !label.isEmpty,
                  !(choice.choiceID + label).unicodeScalars.contains(where: { $0.properties.isBidiControl || $0.properties.generalCategory == .control }),
                  ids.insert(choice.choiceID).inserted, labels.insert(label).inserted else { return false }
        }
        return true
    }
}

struct NeedsYouChiefKeys: View {
    let model: DashboardModel
    let work: NeedsYouWork
    let chief: NeedsYouChief
    let token: UUID
    let choose: (String) -> Void
    let focusNote: () -> Void

    var body: some View {
        NeedsYouWorkKeys(model: model, work: work, key: chief.id, drawing: .chief(chief.card), token: token,
                         field: "chief.keys", label: "Question shortcuts",
                         help: "Focus the question mark. Press a choice number to answer or the note number to write.") {
            text, flags, visit, window in
            guard flags.isEmpty, text.utf8.count == 1, let number = Int(text), number > 0,
                  number <= chief.item.choices.count + 1, chief.hasQuestionKeys,
                  model.currentWorkCard(chief.id, token: token),
                  work.acceptsKey(chief.id, card: .chief(chief.card), token: token, visit: visit, in: window),
                  work.source.testApp == nil || (window.isVisible && window.isKeyWindow && NSApp.isActive),
                  currentQuestion() else { return false }
            if number > chief.item.choices.count {
                focusNote()
                return true
            }
            choose(chief.item.choices[number - 1].choiceID)
            return true
        }
    }

    // The list folds duplicate IDs. A shortcut needs one original question.
    private func currentQuestion() -> Bool {
        let hosts = work.source.hosts().filter { $0.chip.id == chief.hostID }
        guard hosts.count == 1, let host = hosts.first, host.chip.id.utf8.elementsEqual(chief.hostID.utf8) else { return false }
        let items = host.work.chief.items.filter { $0.itemID == chief.item.itemID }
        guard items.count == 1, let item = items.first, item == chief.item,
              item.itemID.utf8.elementsEqual(chief.item.itemID.utf8) else { return false }
        return zip(item.choices, chief.item.choices).allSatisfy { $0.choiceID.utf8.elementsEqual($1.choiceID.utf8) }
    }
}
