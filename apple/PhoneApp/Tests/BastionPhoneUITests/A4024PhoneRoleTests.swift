import SwiftUI
import Testing
@testable import BastionPhoneUI

#if os(macOS)
import AppKit

@MainActor @Test func a4024_roleAndActionMatchTheBridgeWithoutSharingAnything() throws {
    let bridge = PhoneBridgeManager(providers: [], defaults: nil, deviceName: { "Fixture" })
    for enabled in [nil, false, true] as [Bool?] {
        var actions = WorkspacesActions.none
        if let enabled {
            bridge.setEnabled(enabled)
            actions.phoneBridge = bridge
        }
        var opens = 0
        let sheet = MachinesSheetList(machines: [], actions: actions, openPhoneBridge: { opens += 1 })
            .frame(width: 320)
        let (window, root) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        let row = try #require(a3012Nodes(root).first { $0.id == "machines.thisPhone" })
        let words = try #require(row.object.accessibilityLabel?())
        if enabled == true {
            #expect(words.contains("bridge on") && words.contains("0 apps enabled"))
            #expect(!words.contains("screen only"))
        } else {
            #expect(words.contains("screen only. Work runs on your Macs."))
        }
        #expect(opens == 0)
        if let enabled {
            #expect(words.contains(enabled ? "Tap to configure" : "Tap to connect iPhone apps"))
            #expect(row.press() && opens == 1)
            #expect(bridge.config.enabled == enabled && bridge.config.enabledSources.isEmpty)
        } else {
            #expect(!words.contains("Tap to"))
        }
    }
}
#endif
