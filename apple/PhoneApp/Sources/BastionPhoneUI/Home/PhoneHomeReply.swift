import Foundation

/// Continue shows one chat per workspace. Only that named chat can use the drawer's checked preview.
@MainActor
struct PhoneHomeReply {
    struct Choice {
        let source: PhoneDrawerReply
        let target: PhoneDrawerReply.Target
    }

    let home: PhoneHomeValues
    let owners: [PhoneDrawerGroups]
    let model: PhoneModel
    let controls: PhoneAgentControls
    let interacted: @MainActor () -> Void
    let visible: @MainActor () -> Bool

    func choices(_ cards: [PhoneHomeValues.Continuation]) -> [String: Choice] {
        guard visible(), model.presence.active else { return [:] }
        let values = PhoneDrawerValues(rows: home.rows, groupHosts: owners)
        let sources = PhoneDrawerReply.projected(cards.map(\.row), in: values, project: nil, model: model, controls: controls)
        var choices: [String: Choice] = [:]
        for card in cards {
            guard let source = sources[card.id], let target = source.targets[card.chat.id],
                  card.row.chats.contains(card.chat), card.chat.state != .needsYou,
                  controls.currentDashboardRow(card.row, in: home) else { continue }
            choices[card.id] = Choice(source: source, target: target)
        }
        return choices
    }
}
