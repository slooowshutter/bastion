import Foundation
import Testing

@testable import PitwallKit

// Card A1: `PitwallID.isLowerUUID` is the host's `is_lower_uuid`
// (engine/protocol/src/ids.rs): a lower-case UUID of any version. The ID of
// an idea, of a photo of an idea and of a talk (CONTRACTS-15.md 3).

@Test func a01_lowerUUIDTakesAnyVersionAndNothingElse() {
    let v4 = "3f8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4b"
    let v7 = "0190a5c8-3b2e-7d4f-9a1b-2c3d4e5f6a7b"
    for good in [v4, v7, "00000000-0000-0000-0000-000000000000", PitwallID.make()] {
        #expect(PitwallID.isLowerUUID(good), "\(good)")
    }
    #expect(PitwallID.isValid(v4) && !PitwallID.isValid(v7), "isValid keeps its version 4 rule")
    for bad in [
        "", v7.uppercased(), "0190A5C8-3b2e-7d4f-9a1b-2c3d4e5f6a7b",
        // Wrong length.
        String(v7.dropLast()), v7 + "0", "0190a5c83b2e7d4f9a1b2c3d4e5f6a7b",
        // A hyphen one place off, and a slash where a hyphen goes.
        "0190a5c-83b2e-7d4f-9a1b-2c3d4e5f6a7b", "0190a5c8-3b2e-7d4f-9a1b/2c3d4e5f6a7b",
        // Not hex.
        "g190a5c8-3b2e-7d4f-9a1b-2c3d4e5f6a7b", "{190a5c8-3b2e-7d4f-9a1b-2c3d4e5f6a7}",
    ] {
        #expect(!PitwallID.isLowerUUID(bad), "\(bad) must not be a lower-case UUID")
    }
}
