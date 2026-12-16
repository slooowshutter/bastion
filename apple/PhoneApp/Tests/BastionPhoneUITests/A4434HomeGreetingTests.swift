import SwiftUI
import Testing
@testable import BastionPhoneUI

@Test func a4434_greetingUsesLocalPeriodsAcrossTheDateBoundary() throws {
    let instant = try Date("2026-12-16T00:30:00Z", strategy: .iso8601)
    for (place, greeting) in [
        ("America/Los_Angeles", "Good afternoon"),
        ("America/New_York", "Good evening"),
        ("America/Sao_Paulo", "Welcome back"),
        ("Asia/Tokyo", "Good morning")
    ] {
        let zone = try #require(TimeZone(identifier: place))
        #expect(PhoneHomeOverviewHeader.greeting(at: instant, timeZone: zone) == greeting)
    }
}

#if os(macOS)
import AppKit

@MainActor @Test func a4434_greetingKeepsTheDateAndWorkingButtonSeparate() throws {
    let instant = try Date("2026-12-16T00:30:00Z", strategy: .iso8601)
    let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        var opens = 0
        let view = PhoneHomeOverviewHeader(date: instant, active: 2) { opens += 1 }
            .environment(\.timeZone, zone)
            .environment(\.locale, Locale(identifier: "fr_FR"))
            .frame(width: 284)
        let (window, root) = PhoneSnapshot.laidOutView(of: view, dynamicTypeSize: size)
        defer { window.orderOut(nil) }
        let nodes = a3012Nodes(root)
        let greeting = try #require(nodes.first { $0.id == "home.greeting" })
        let value: (() -> Any?)? = greeting.object.accessibilityValue
        let words = value?() as? String ?? greeting.object.accessibilityLabel?() ?? ""
        #expect(words == "Good morning")
        #expect(nodes.count { $0.id == "home.date" } == 1)
        let button = try #require(nodes.first { $0.id == "home.working" })
        #expect(opens == 0)
        #expect(button.press())
        #expect(opens == 1)
    }
}
#endif
