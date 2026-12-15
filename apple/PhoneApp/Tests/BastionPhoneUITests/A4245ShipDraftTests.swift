import BastionKit
import Testing
@testable import BastionPhoneUI

@Test func a4245_createCapturesOneCompleteDraftBeforeTheNextEdit() {
    var editing = PhoneShipDraft(title: "  Revise the chart\n", body: "First\n  second\n", draft: true)
    let submitted = editing
    editing.title = "Updated"
    editing.body = ""
    editing.draft = false
    let workspace = BastionID.make()
    let request = submitted.request(for: workspace)
    #expect(request.workspaceID == workspace)
    #expect(request.title == "Revise the chart")
    #expect(request.body == "First\n  second\n")
    #expect(request.draft)
    #expect(editing.request(for: workspace).title == "Updated")
}
