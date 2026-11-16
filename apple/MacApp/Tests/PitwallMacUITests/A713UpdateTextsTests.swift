import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Card A713: the texts of CONTRACTS-7.md 2.2 on the Mac, when a host refuses
// it with `UPDATE_REQUIRED`. The Mac sends `protocol` 2 and `protocol_min` 1
// (2.3): a range in the reject means this Mac is too old; no range is a host
// of protocol 1, which is too old.

private func a713Reject(min: UInt32, max: UInt32) -> PWReject {
    var reject = PWReject()
    reject.code = .updateRequired
    reject.message = "This client speaks protocol 1 to 2, this host \(min) to \(max)."
    reject.hostBuild = "abc123"
    reject.protocolMin = min
    reject.protocolMax = max
    return reject
}

/// Each case of 2.2, as the text alone.
@MainActor @Test func a713_updateTextsOfEachCase() {
    // A host of protocol 1 sends no range (2.1 rule 3).
    #expect(AppModel.updateText(a713Reject(min: 0, max: 0), hostName: "home-mac") == "Update Pitwall on home-mac.")
    #expect(AppModel.updateText(nil, hostName: "home-mac") == "Update Pitwall on home-mac.")
    // A host whose lowest version is above what this Mac speaks.
    #expect(AppModel.updateText(a713Reject(min: 3, max: 4), hostName: "home-mac") == "Update Pitwall on this Mac.")
    #expect(AppModel.updateText(a713Reject(min: 3, max: 3), hostName: "home-mac") == "Update Pitwall on this Mac.")
}

/// Through the app: the connection is refused, the text of the case is the
/// notice of the app and the reason under the host in the "+" menu, and the
/// Mac does not dial again by itself.
@MainActor @Test(arguments: [(UInt32(0), UInt32(0), "Update Pitwall on home-mac."), (3, 4, "Update Pitwall on this Mac.")])
func a713_updateTexts(_ min: UInt32, _ max: UInt32, _ text: String) async throws {
    let bench = try await A713Bench(reject: a713Reject(min: min, max: max))
    try await a35Until("the notice of the update") { bench.app.lastNotice == text }
    try await a35Until("the reason in the + menu") { bench.app.tabInputs().first.map(TerminalTabs.reason(for:)) == text }
    let menu = TerminalTabs.newTerminalMenu(hosts: bench.app.tabInputs()) { _ in }
    #expect(menu.items.contains { $0.toolTip == text || $0.title.contains(text) }, "the + menu shows it")
    #expect(await bench.host.dials == 1, "no retry until the owner acts")
    #expect(await bench.host.presences.isEmpty)
    await bench.stop()
}

/// The reason of the "+" menu for a refusal with `UPDATE_REQUIRED` and no
/// text found yet: the host is named, never the code.
@MainActor @Test func a713_updateReasonWithoutText() {
    let input = HostTabsInput(
        chip: HostChip(id: "h", name: "home-mac", shortName: "home", colorHex: "#5b8def"), isLocal: false,
        connection: .rejected(.updateRequired), state: HostState(), catchingUp: [])
    #expect(TerminalTabs.reason(for: input) == "Update Pitwall on home-mac.")
}
