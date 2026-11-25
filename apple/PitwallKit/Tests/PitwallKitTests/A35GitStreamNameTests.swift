import Foundation
import Testing

@testable import PitwallKit

// Card A35: the `git:` stream has its name in `StreamName`, read and written
// as the host's `StreamName::parse` does (engine/protocol/src/ids.rs,
// CONTRACTS-2.md 9): a workspace ID of version 4.

@Test func a35_aGitStreamNameIsReadAndWritten() {
    let id = PitwallID.make()
    let name = "git:\(id)"
    #expect(StreamName(name) == .git(id))
    #expect(StreamName(name)?.name == name)
    #expect(StreamName.git(id).name == name)
    for bad in [
        "git", "git:", "git:not-an-id", "Git:\(id)", "git:\(id.uppercased())", "git:\(id):x",
        // A workspace ID is version 4, as the host's `is_valid_id` reads it.
        "git:0190a5c8-3b2e-7d4f-9a1b-2c3d4e5f6a7b",
    ] {
        #expect(StreamName(bad) == nil, "\(bad) must not parse")
    }
}
