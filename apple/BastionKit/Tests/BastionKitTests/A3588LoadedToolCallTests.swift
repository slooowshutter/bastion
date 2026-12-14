import Foundation
import Testing
@testable import BastionKit

private func tool88(_ id: String, edit: (inout BNItem) -> Void = { _ in }) -> ChatEntry {
    var item = BNItem()
    item.itemID = id
    item.kind = .toolCall
    item.toolKind = .read
    item.status = .completed
    item.title = "Résumé.swift"
    item.inputJson = #"{"file":"Résumé.swift"}"#
    item.output = "Résumé"
    edit(&item)
    return ChatEntry(id: id, turnID: "turn", tsMs: 21, body: .item(item))
}

private func history88(_ entries: [ChatEntry]) -> [LoadedToolCall] {
    var state = ChatState()
    state.entries = entries
    return LoadedToolCall.history(in: state, rows: ChatRows.make(state, timeZone: .gmt, locale: .current))
}

@Test func a3588_historyIgnoresCollisionsBeforeFilteringByStatus() {
    let calls = history88([
        tool88("valid"), tool88("pending") { $0.status = .awaitingApproval },
        tool88("duplicate") { $0.itemID = "pending" },
        tool88("redacted") { $0.redacted = true },
        tool88("duplicate2") { $0.itemID = "redacted" },
        tool88("hidden\u{202E}"), tool88("hé") { $0.itemID = "he\u{301}" },
        tool88("again"), tool88("again"), tool88("fin")
    ])
    #expect(calls.map(\.id) == ["valid", "fin"])
    #expect(calls.first?.shortName == "Résumé.swift")
    #expect(calls.first?.output == "Résumé")
}

@Test func a3588_malformedAndCutDataCannotReappearInCaptions() throws {
    let calls = history88([
        tool88("first") { $0.inputJson = #"{"file":".env"}"# },
        tool88("second") { $0.inputJson = #"{"cut":true}"#; $0.outputCut = true },
        tool88("third") { $0.status = .pending },
    ])
    try #require(calls.count == 3)
    #expect(calls.allSatisfy { $0.shortName == nil })
    #expect(calls[0].input == "Sensitive content hidden.")
    #expect(calls[1].input == "Input was cut by the host.")
    #expect(calls[1].output == "Output was cut by the host.")
    #expect(calls[2].input == "Waiting for input…")
    #expect(calls[2].output == "Waiting for the result…")
}
