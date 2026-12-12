import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@Suite("Bug ShipTitle")
struct BugShipTitleTests {
    // The host counts the title in Unicode scalars; the phone counted Characters, so 60 family emoji passed here and failed there.
    @Test func bug_title_limit_counts_scalars_like_the_host() {
        let family = String(repeating: "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", count: 60)
        #expect(family.count == 60)
        #expect(PhoneShip.createOff(title: family, body: "") != nil)
        #expect(PhoneShip.defaultTitle([family], workspace: "ws").unicodeScalars.count <= Limits.prTitleMax)
    }
}
