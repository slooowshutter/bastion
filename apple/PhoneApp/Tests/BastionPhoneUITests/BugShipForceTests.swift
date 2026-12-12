import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@Suite("Bug ShipForce")
struct BugShipForceTests {
    // Any FAILED_PRECONDITION turned "Push" into "Push with force…"; 5.2 (decision 34) offers it on the host's words.
    @Test func bug_force_is_offered_only_for_the_moved_origin() {
        let moved = CommandError(code: .failedPrecondition, message: "origin has commits that this branch does not have")
        #expect(PhoneShip.offersForce(moved, force: false))
        #expect(!PhoneShip.offersForce(moved, force: true))
        #expect(!PhoneShip.offersForce(CommandError(code: .failedPrecondition, message: "no GitHub origin"), force: false))
        #expect(!PhoneShip.offersForce(CommandError(code: .toolFailed, message: moved.message), force: false))
        #expect(!PhoneShip.offersForce(NSError(domain: "x", code: 1), force: false))
    }
}
