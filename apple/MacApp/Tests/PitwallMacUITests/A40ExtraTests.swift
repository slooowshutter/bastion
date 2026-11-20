import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A40. Card A948: the list of the sheet is the Settings
// window's Agents page; the tests of its scroll and of the fill of its
// buttons, which only asked the sheet's frame, are retired
// (tasks/A948-tests.md). The form of an entry stays.

// Second round: a note shows its whole text, and a button inside the list
// looks like a button.

/// The height that the cell of `field` needs at the width that the field has.
@MainActor
private func needed(_ field: NSTextField) -> CGFloat {
    guard let cell = field.cell else { return 0 }
    return ceil(cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: field.frame.width, height: 10_000)).height)
}

@MainActor @Test func a40_theNotesUnderTheFieldsShowTheirWholeText() throws {
    var isNew = AgentEditModel()
    isNew.draft.kind = .acp
    var exists = AgentEditModel()
    exists.draft = AgentDraft(agent: AgentSamples.agents[3])
    for model in [isNew, exists] {
        let sheet = AgentEditSheet(model: model)
        let window = host(sheet, size: AgentEditSheet.size)
        _ = window
        for id in [AgentEditID.commandNote, AgentEditID.variablesNote, AgentEditID.providerNote] {
            guard let note = find(sheet, id) as? NSTextField else { continue }
            #expect(note.frame.height >= needed(note), "\(id) is cut: \(note.frame.height) < \(needed(note))")
        }
        let variables = try #require(find(sheet, AgentEditID.variablesNote) as? NSTextField)
        #expect(variables.maximumNumberOfLines == 0)
        #expect(variables.frame.height > Theme.Sheet.textLineHeight, "the note wraps on more than one line")
        #expect(variables.frame.height >= needed(variables))
    }
}
