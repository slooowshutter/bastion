import Foundation
import Testing

@testable import PitwallMacUI

// Each built-in key of the Vault has a How that opens its steps, one row at a time, each step linking the page itself.

@MainActor @Test func vaulthow_oneRowsHowIsOpenAtATime() {
    let feed = VaultFeed(source: VaultSource(hosts: { [] }, current: { nil }, send: { _, _, _ in }))
    feed.toggleHow(VaultX.elevenLabsID)
    #expect(feed.facts.howOpen == VaultX.elevenLabsID && !feed.facts.stepsOpen)
    feed.toggleSteps()
    #expect(feed.facts.howOpen == VaultX.keyID && feed.facts.stepsOpen, "X's How closes ElevenLabs'")
    feed.toggleHow(VaultX.keyID)
    #expect(feed.facts.howOpen == nil)
}

@MainActor @Test func vaulthow_theBuiltInKeysLinkThePageThatMakesTheKey() throws {
    func row(_ id: String) -> VaultRow {
        VaultRow(
            id: id, hostID: "home", name: id, use: "", masked: "", builtin: id != "mine", editing: true, focusesField: false, busy: nil,
            error: nil, question: nil)
    }
    let eleven = try #require(row(VaultX.elevenLabsID).guide)
    let links = try eleven.steps.flatMap { try AttributedString(markdown: $0).runs.compactMap(\.link) }
    #expect(links == [URL(string: "https://elevenlabs.io/app/developers/api-keys")])
    #expect(eleven.steps.contains { $0.contains("**ElevenAgents** Write") && $0.contains("**Voices** Read") })
    #expect(row(VaultX.keyID).guide?.steps == VaultX.steps)
    #expect(row("mine").guide == nil, "a key of the owner's: Bastion does not know where it comes from")
}
