#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import BastionPhoneUI

@MainActor @Test func a4160_onlyOneUsageCardAndSettingsActionWhenNoAccountIsAvailable() throws {
    let values = PhoneHomeValues.of(rows: [], needsYou: 1, machines: [])
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        var opens = 0
        let actions = PhoneHomeActions(usageSource: { _ in
            Issue.record("No machine is paired")
            return nil
        }, openSettings: { opens += 1 })
        let screen = PhoneHomeScreen(values: values, actions: actions).frame(width: 320)
        let (window, page) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: size)
        defer { window.orderOut(nil) }
        let nodes = a3012Nodes(page)
        #expect(nodes.count { $0.id == "home.usage" } == 1)
        #expect(nodes.contains { $0.id == "home.usage.note" })
        #expect(!nodes.contains { $0.id == "home.usage.window" || $0.id == "home.usage.refresh" })
        let urgent = try #require(nodes.first { $0.id == "home.needsYou" })
        let settings = try #require(nodes.first { $0.id == "home.usage.settings" })
        let urgentFrame = try #require(urgent.object.accessibilityFrame?())
        let settingsFrame = try #require(settings.object.accessibilityFrame?())
        #expect(urgentFrame.minY >= settingsFrame.maxY)
        #expect(opens == 0)
        #expect(settings.press() && opens == 1)
    }
}
#endif
