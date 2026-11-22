import Foundation
import SwiftUI
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

#if os(macOS)
import AppKit
#endif

// The bars of section 10 and of row 25 of 5.3, built by S7e so that no card
// waits for another to draw them. These tests pass now.

#if os(macOS)
@MainActor @Test func s7e_catchingUpBarPicture() throws {
    #expect(CatchingUpBar.text == "Catching up…")
    expectThemePicture(try phonePicture(CatchingUpBar()), "the bar Catching up…", colors: 2)
}

@MainActor @Test func s7e_notificationsOffBarPicture() throws {
    #expect(PairingTexts.rows[25]?.text == "Notifications are off for Bastion. You will not hear when a chat needs you.")
    #expect(PairingTexts.rows[25]?.buttons == ["Open Settings"])
    expectThemePicture(try phonePicture(NotificationsOffBar(actions: .none)), "the bar of row 25", colors: 2)
}

/// Two real frames of one live view, 0.6 seconds apart, as the app draws
/// it (not a still picture).
@MainActor
private func s7e_twoFrames<Content: View>(_ view: Content) throws -> (Data?, Data?) {
    let (window, hosting) = PhoneSnapshot.laidOutView(
        of: view.environment(\.phoneStillPicture, false), dynamicTypeSize: .large)
    defer { withExtendedLifetime(window) {} }
    func frame() -> Data? {
        guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        return bitmap.tiffRepresentation
    }
    let first = frame()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
    return (first, frame())
}

/// The check sees motion: a working dot pulses between two frames.
@MainActor @Test func s7e_twoFramesSeeMotion() throws {
    let (first, second) = try s7e_twoFrames(PhoneDot(color: PhoneTheme.Color.amber, size: 40, pulses: true))
    #expect(first != nil && second != nil)
    #expect(first != second, "a view that moves gives two different frames")
}

/// The bar has no spinner and nothing that moves: two frames are the same.
@MainActor @Test func s7e_catchingUpBarIsStill() throws {
    let (first, second) = try s7e_twoFrames(CatchingUpBar())
    #expect(first != nil)
    #expect(first == second, "no spinner, nothing that moves")
}
#endif
