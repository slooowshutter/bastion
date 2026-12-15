import BastionKit
import Testing
@testable import BastionPhoneUI

@Test func a4167_onlyAnUnchangedNoteKeepsDraftAndForgetConfirmation() {
    var original = BNOwnerMemory()
    original.memoryID = BastionID.make()
    original.kind = .fact
    original.learnedMs = 10
    original.words = "Caf\u{e9}"
    let id = PhoneMemoryEditID(original)
    var draft = [id: "Unsubmitted draft"]
    var changed = original
    changed.words = "Cafe\u{301}"
    #expect(changed.words == original.words)
    #expect(draft[PhoneMemoryEditID(changed)] == nil)
    changed = original
    changed.kind = .idea
    #expect(draft[PhoneMemoryEditID(changed)] == nil)
    changed = original
    changed.learnedMs += 1
    #expect(draft[PhoneMemoryEditID(changed)] == nil)
    changed = original
    changed.memoryID = BastionID.make()
    draft[PhoneMemoryEditID(changed)] = "Another note"
    #expect(draft[PhoneMemoryEditID(original)] == "Unsubmitted draft")
}
