import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of the lead for the composer of the chat (review findings 6 and
// 12): a prompt that the host refuses after the owner began the next one,
// and a paste above the prompt limit of the host. The fixture window of
// design 15 joined to the scripted host of `A35Support.swift`.

/// The text view of the composer.
@MainActor
private func composer(_ bench: A35Bench) throws -> NSTextView {
    try #require(find(bench.shell, ComposerID.text) as? NSTextView)
}

/// Puts a text in the box, as a paste does.
@MainActor
private func paste(_ view: NSTextView, _ text: String) {
    view.string = text
    view.didChangeText()
}

private func prompts(_ bench: A35Bench) async -> [PWSendPrompt] {
    await bench.commands { if case .sendPrompt(let send) = $0 { send } else { nil } }
}

// Review finding 6: a paste above PROMPT_TEXT_MAX_BYTES of UTF-8 stays in the box, is not sent, and the line says why.
@MainActor @Test func lead_aPromptAboveTheByteLimitStaysInTheBoxAndIsNotSent() async throws {
    try await withA35(answer: { command in
        guard case .sendPrompt(let send) = command.body else { return nil }
        var status = PWPromptStatus()
        status.promptID = send.promptID
        status.state = .accepted
        return .prompt(status)
    }) { bench in
        let view = try composer(bench)
        // Two bytes in UTF-8 for each character: fewer characters than the limit, more bytes.
        let large = String(repeating: "é", count: Limits.promptTextMaxBytes / 2 + 1)
        #expect(large.count < Limits.promptTextMaxBytes && large.utf8.count > Limits.promptTextMaxBytes)
        paste(view, large)
        #expect(press(bench.shell, ComposerID.send))
        #expect(view.string == large, "the box was emptied")
        #expect(bench.chat.lastError == "The prompt was not sent: its text is larger than \(Limits.promptTextMaxBytes / 1024) KB")
        try await Task.sleep(for: .milliseconds(200))
        #expect(await prompts(bench).isEmpty, "the prompt went to the host")

        // A prompt at the limit goes, and the box is emptied.
        let limit = String(repeating: "a", count: Limits.promptTextMaxBytes)
        paste(view, limit)
        #expect(press(bench.shell, ComposerID.send))
        #expect(view.string.isEmpty)
        try await a35Until("the prompt at the limit is at the host") { await prompts(bench).count == 1 }
        #expect(await prompts(bench).first?.blocks.first?.text.utf8.count == Limits.promptTextMaxBytes)
    }
}
