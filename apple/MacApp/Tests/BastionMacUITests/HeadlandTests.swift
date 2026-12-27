import AppKit
import Testing

@testable import BastionMacUI

@Test @MainActor func headland_tourShowsTheBundledBastionMark() throws {
    let card = TourCardView()
    let mark = try #require(card.subviews.compactMap { $0 as? NSImageView }.first)
    let image = try #require(mark.image)
    #expect(image === bastionMark)
    #expect(image.size.width == image.size.height)
    #expect(mark.accessibilityLabel() == "Bastion")
}
