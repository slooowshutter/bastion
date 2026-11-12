import AppKit
import Foundation
import PitwallKit
@testable import PitwallMacUI
import Testing

/// The App Transport Security keys of the bundle (apple/MacApp/project.yml,
/// from which xcodegen makes Info.plist). On 12 Nov the paired app could not
/// reach the 14: NSAllowsLocalNetworking does not cover a tailnet address
/// (100.64.0.0/10), and with it present macOS ignores NSAllowsArbitraryLoads.
@Test func lead_theBundleAllowsPlainSocketsToTailnetAddresses() throws {
    let project = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("project.yml")
    let text = try String(contentsOf: project, encoding: .utf8)
    let keys = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.hasPrefix("#") }
    #expect(keys.contains("NSAllowsArbitraryLoads: true"))
    #expect(!keys.contains { $0.hasPrefix("NSAllowsLocalNetworking") }, "this key makes macOS ignore NSAllowsArbitraryLoads")
    #expect(!keys.contains { $0.hasPrefix("NSExceptionDomains") })
}

@MainActor @Test func lead_aHostThatIsNotReadySaysWhyInTheMenu() throws {
    _ = NSApplication.shared
    let home = HostChip(id: "home", name: "14", shortName: "14", colorHex: "#4ade80")
    let input = HostTabsInput(chip: home, isLocal: false, connection: .connecting, state: HostState(), catchingUp: [], failure: "The resource could not be loaded (NSURLErrorDomain -1022)")
    let menu = TerminalTabs.newTerminalMenu(hosts: [input], onPick: { _ in })
    #expect(menu.items.first?.isEnabled == false)
    #expect(menu.items.first?.toolTip == "Not connected: The resource could not be loaded (NSURLErrorDomain -1022)")
}

/// The owner could not find the list of the workspaces (12 Nov): the button
/// at the bottom of the rail says what it is.
@MainActor @Test func lead_theRailButtonSaysWhatItOpens() throws {
    _ = NSApplication.shared
    let window = try Fixture.window()
    let shell = window.shell
    shell.frame = NSRect(origin: .zero, size: Theme.Metric.referenceSize)
    shell.layoutSubtreeIfNeeded()
    func find(_ view: NSView) -> NSView? {
        if view.identifier?.rawValue == ShellID.railButton { return view }
        for child in view.subviews { if let found = find(child) { return found } }
        return nil
    }
    let button = try #require(find(shell))
    #expect(button.toolTip == "Workspaces (⇧⌘L)")
    #expect(button.accessibilityLabel() == "Workspaces")
}
