import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func bug_returnInTheBoxWhileTheStripSendIsOnItsWay_losesTheWordsTypedBeforeEdit() async throws {
    let host = A3002Host()
    let harness = A3002Chat(A3002Place.tokyo, A3002Place.tokyoChat, host: host)
    defer { harness.close() }
    harness.type("Half a thought")
    #expect(harness.click(ChiefStripID.edit(ChiefSamples.draftActionID)))
    harness.type("Totals in euros, please.")
    host.holds = true
    #expect(harness.click(ChiefStripID.send(ChiefSamples.draftActionID)))
    try harness.returnKey()
    // The box's Send runs on a later turn of the main loop.
    for _ in 0..<20 { await Task.yield() }
    #expect(harness.box.isEmpty, "the box cleared itself")
    host.release()
    harness.layout()
    #expect(host.decisions.count == 1)
    #expect(harness.box == "Half a thought")
    #expect(harness.chat.chief.edits.isEmpty && harness.chat.chief.marks.editing.isEmpty)
}
