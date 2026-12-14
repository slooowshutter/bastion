#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4037_homeShortcutsMatchTheCardAndOpenOnlyOnAnExplicitVisibleTap() throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let start = PhoneWorkspaceStart(model: phoneModel(folder, host: PhoneTestHost(), keys: MemoryDeviceKeys()))
    start.draft = "Keep this draft"
    let footer = PhoneHomeStart(start: start) { Issue.record("Talk must not open the composer") }
    for talking in [false, true] {
        for shown in [false, true] {
            var taps = 0
            let values = PhoneHomeValues.of(rows: [], needsYou: 1, machines: [], talking: talking)
            let home = PhoneHomeScreen(values: values, actions: PhoneHomeActions(talk: { taps += 1 }),
                                       shown: shown, workspaceStart: footer)
                .environment(\.phoneDrawerMenu, {})
                .environment(\.phoneCommandOpen, {})
            let (window, view) = PhoneSnapshot.laidOutView(of: home, dynamicTypeSize: .large)
            defer { window.orderOut(nil) }
            let nodes = a3012Nodes(view)
            #expect(taps == 0)
            for id in ["home.talk.header", "home.talk.footer", "home.talk"] {
                let buttons = nodes.filter { $0.id == id }
                try #require(buttons.count == 1)
                let button = buttons[0]
                #expect(button.object.accessibilityLabel?() == (talking ? "Talking" : "Talk"))
                let before = taps
                _ = button.press()
                #expect(taps == before + (shown ? 1 : 0))
            }
            #expect(start.draft == "Keep this draft" && start.workspace == nil && start.chat == nil)
        }
    }
}

@MainActor @Test func a4037_largeTextKeepsTheComposerAndHeaderControlsOnANarrowScreen() throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let start = PhoneWorkspaceStart(model: phoneModel(folder, host: PhoneTestHost(), keys: MemoryDeviceKeys()))
    start.draft = "Keep this draft"
    var opened = 0
    let values = PhoneHomeValues.of(rows: [], needsYou: 1, machines: [])
    let actions = PhoneHomeActions(talk: { Issue.record("The composer must not start a talk") })
    let home = PhoneHomeScreen(values: values, actions: actions, workspaceStart: PhoneHomeStart(start: start) { opened += 1 })
        .environment(\.phoneDrawerMenu, {})
        .environment(\.phoneCommandOpen, {})
        .frame(width: 320)
    let (window, view) = PhoneSnapshot.laidOutView(of: home, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(view)
    for id in ["home.menu", "home.agents", "home.projects", "home.commands", "home.talk", "home.start"] {
        #expect(nodes.count { $0.id == id } == 1)
    }
    #expect(!nodes.contains { $0.id == "home.talk.footer" })
    let compose = try #require(nodes.first { $0.id == "home.start" })
    #expect(compose.press() && opened == 1)
    #expect(start.draft == "Keep this draft" && start.workspace == nil && start.chat == nil)
}
#endif
