import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Acceptance tests of card A406 in MacApp: the card panel of a device
// request (CONTRACTS-4.md 14.4 rules 7 and 8). The rules are in the doc
// comments of `Tools/DeviceCardPanel.swift`. The request is the fixture
// `device-request.json`, read from the resources folder directly.

private func fixtureRequest() throws -> BNDeviceRunRequest {
    let url = repoRoot.appendingPathComponent("apple/MacApp/Sources/BastionMacUI/Resources/Fixtures/device-request.json")
    return try BNDeviceRunRequest(jsonString: String(contentsOf: url, encoding: .utf8))
}

private func card(offersAlways: Bool = true, listFull: Bool = false) throws -> DeviceCard {
    let request = try fixtureRequest()
    // What `DeviceRequests.escaped` gives for the fixture: the U+202E and the line end shown.
    let shown = request.command.replacingOccurrences(of: "\u{202E}", with: "\\u{202E}").replacingOccurrences(of: "\n", with: "\\n\n")
    return DeviceCard(
        hostRecord: "rec-home", hostShortName: "Home", hostColorHex: "#4f8cff", request: request, shownCommand: shown,
        byteCount: request.command.utf8.count, lineCount: 2, shownAt: Date(), offersAlways: offersAlways, listFull: listFull)
}

@MainActor
private final class Box {
    var decisions: [BNDeviceDecision] = []
}

@MainActor
private func makePanel(_ card: DeviceCard) throws -> (DeviceCardPanel, NSView, Box) {
    _ = NSApplication.shared
    let panel = DeviceCardPanel(card: card)
    let box = Box()
    panel.onDecision = { box.decisions.append($0) }
    let content = try #require(panel.contentView)
    content.layoutSubtreeIfNeeded()
    return (panel, content, box)
}

/// Runs the main run loop, so the timers of the panel fire.
@MainActor
private func spin(_ seconds: TimeInterval) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
}

private func key(_ characters: String, _ code: UInt16) -> NSEvent? {
    NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: characters,
        charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
}

@MainActor @Test func a406_returnDoesNotRun() throws {
    let (panel, content, box) = try makePanel(try card())
    #expect(!panel.canBecomeKey && !panel.canBecomeMain)
    #expect(panel.level == .floating && !panel.hidesOnDeactivate)
    #expect(panel.defaultButtonCell == nil)
    spin(Limits.deviceCardArm + 0.3)
    #expect(isOn(content, DeviceCardID.runOnce))
    // No button has a key: Return, Enter, Space and Escape do nothing, armed or not.
    for id in [DeviceCardID.runOnce, DeviceCardID.always, DeviceCardID.deny] {
        #expect((find(content, id) as? NSButton)?.keyEquivalent.isEmpty == true, "\(id)")
    }
    for (characters, code) in [("\r", UInt16(36)), ("\u{3}", UInt16(76)), (" ", UInt16(49)), ("\u{1B}", UInt16(53))] {
        let event = try #require(key(characters, code))
        _ = panel.performKeyEquivalent(with: event)
        panel.keyDown(with: event)
    }
    #expect(box.decisions.isEmpty)

    // The whole command shows, escaped, with the size and the fixed lines.
    let request = try fixtureRequest()
    let shown = shownText(content)
    #expect(text(content, DeviceCardID.command) == (try card()).shownCommand)
    #expect(shown.contains("\\u{202E}") && !shown.contains("\u{202E}"))
    #expect(text(content, DeviceCardID.size) == "\(request.command.utf8.count) bytes · 2 lines")
    #expect(text(content, DeviceCardID.timeLimit) == "Time limit: 60 seconds")
    #expect(text(content, DeviceCardID.output) == "The output goes to the agent.")
    #expect(text(content, DeviceCardID.folder) == "~/code")
    for part in ["Home", "Fix the build", "caracas", "Claude Code"] { #expect(shown.contains(part), "\(part)") }
    panel.close()
}

@MainActor @Test func a406_buttonsArmAfterOneSecond() throws {
    let (panel, content, box) = try makePanel(try card())
    #expect(isShown(content, DeviceCardID.runOnce) && !isOn(content, DeviceCardID.runOnce))
    #expect(isShown(content, DeviceCardID.always) && !isOn(content, DeviceCardID.always))
    #expect(isOn(content, DeviceCardID.deny))
    spin(Limits.deviceCardArm / 2)
    #expect(!isOn(content, DeviceCardID.runOnce))
    spin(Limits.deviceCardArm / 2 + 0.4)
    #expect(isOn(content, DeviceCardID.runOnce) && isOn(content, DeviceCardID.always))
    #expect(press(content, DeviceCardID.runOnce))
    // One decision only.
    _ = press(content, DeviceCardID.deny)
    _ = press(content, DeviceCardID.always)
    #expect(box.decisions == [.runOnce])
    panel.close()

    // A full list: no "Always", the line instead.
    let (full, fullContent, _) = try makePanel(try card(offersAlways: false, listFull: true))
    #expect(!isShown(fullContent, DeviceCardID.always))
    #expect(text(fullContent, DeviceCardID.listFull) == "The list is full.")
    full.close()
}
