import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A40: a long list scrolls inside the sheet.

@MainActor @Test func a40_fortyRowsScrollInsideTheSheetAndDoneStays() throws {
    var model = AgentsSheetModel()
    model.hostName = "Home Mac"
    model.rows = (0..<40).map { index in
        AgentRow(
            id: "agent-\(index)", name: "Agent \(index)", kindText: "ACP", commandText: "agent\(index) --acp", statusText: "Version 1.\(index)",
            statusIsProblem: false, buttons: [], isBuiltIn: false, chatCount: 0)
    }
    let sheet = AgentsSheet(model: model)
    let window = host(sheet, size: AgentsSheet.size)
    _ = window
    let scroll = try #require(sheet.subviews.compactMap { $0 as? NSScrollView }.first)
    let documentHeight = try #require(scroll.documentView).frame.height
    #expect(documentHeight > scroll.frame.height * 4, "the rows are higher than the list")
    #expect(scroll.frame.maxY < AgentsSheet.size.height - Theme.Sheet.padding - Theme.Sheet.buttonHeight)

    let done = topFrame(try #require(find(sheet, AgentsSheetID.done)), in: sheet)
    #expect(abs(done.maxY - (AgentsSheet.size.height - Theme.Sheet.padding)) <= 0.5)
    #expect(abs(done.maxX - (AgentsSheet.size.width - Theme.Sheet.padding)) <= 0.5)
    #expect(strays(sheet).isEmpty, "\(strays(sheet))")

    // A scroll to the end moves the rows, not the buttons.
    scroll.contentView.scroll(to: NSPoint(x: 0, y: documentHeight - scroll.frame.height))
    scroll.reflectScrolledClipView(scroll.contentView)
    let after = topFrame(try #require(find(sheet, AgentsSheetID.done)), in: sheet)
    #expect(after == done)
}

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

@MainActor @Test func a40_theButtonsInsideTheListAreFilledApartFromTheRow() throws {
    var model = AgentsSheetModel()
    model.hostName = "Home Mac"
    model.rows = AgentRegistry.rows(agents: AgentSamples.agents, statuses: AgentSamples.statuses, chats: [AgentSamples.codexChat, AgentSamples.openCodeChat], hostName: "Home Mac")
    let sheet = AgentsSheet(model: model)
    let window = host(sheet, size: AgentsSheet.size)
    _ = window
    let raised = Theme.Color.raised.cgColor
    var seen = 0
    for view in findAll(sheet, prefix: "agents.button.") + findAll(sheet, prefix: "agents.edit.") {
        guard let button = view as? NSButton else { continue }
        seen += 1
        #expect(button.layer?.backgroundColor != raised, "\(button.identifier?.rawValue ?? "") has the fill of its row")
    }
    #expect(seen > 0)
    let add = try #require(find(sheet, AgentsSheetID.add) as? NSButton)
    #expect(add.layer?.backgroundColor == raised)
}
