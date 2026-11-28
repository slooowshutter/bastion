import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A405: what the acceptance tests do not reach. The
// tests of the editor's view are gone with it (fix wave of 25 Nov 2026):
// the Agents page's sub-agents are tested in A948AgentsPageTests.

@MainActor @Test func a405_toolsAndLimitsOfTheForm() throws {
    var form = validExtra()
    form.toolsText = "\r\n Read  \r\n\n"
    #expect(form.tools == ["Read"])
    form.name = "a-1"
    #expect(form.validate().isEmpty)
    form.family = "opencode"
    form.toolsText = "bash\nbash"
    #expect(form.validate().isEmpty)
    // The description may hold a line end and a multi-byte character.
    form.description = "Zeile\nzwei ü"
    #expect(form.validate().isEmpty)
    // The model counts bytes, not characters.
    form.family = "claude"
    form.model = String(repeating: "é", count: Limits.subagentModelMaxBytes / 2 + 1)
    #expect(form.validate().count == 1)
}

private func validExtra() -> SubAgentForm {
    var form = SubAgentForm(organizationID: "o1")
    form.name = "quick"
    form.description = "Small lookups."
    form.prompt = "You list files."
    return form
}
