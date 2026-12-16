import SwiftUI
import Testing
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor @Test func a4313_onlyExistingDestinationsAreListedWithoutReadingAnything() async throws {
    let values = PhoneHomeValues.of(rows: [], needsYou: 0, machines: [])
    let standalone = PhoneHomeScreen(values: values)
    #expect(standalone.pageEntries.map(\.title) == ["Agents", "Projects", "Activity"])

    let actions = PhoneHomeActions(openNeedsYou: {}, openMachines: {})
    let home = PhoneHomeScreen(values: values, actions: actions)
    #expect(home.pageEntries.map(\.title) == ["Needs you", "Agents", "Projects", "Machines", "Activity"])

    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let full = PhoneHomeScreen(values: values, actions: actions, memoryModel: setup.model)
    #expect(full.pageEntries.map(\.title) == [
        "Needs you", "Agents", "Projects", "Machines", "Activity", "Memory", "Habits", "Artifacts"
    ])
    #expect(Set(full.pageEntries.map(\.id)).count == full.pageEntries.count)
    let commands = await setup.host.commands
    #expect(commands.isEmpty)
}

@MainActor @Test func a4313_coveredAndRetiredButtonsCannotOpenOrInterruptTheCurrentVisit() throws {
    var events: [String] = []
    let actions = PhoneHomeActions(openNeedsYou: { events.append("needsYou") },
                                   openMachines: { events.append("machines") },
                                   interacted: { events.append("cancel opening") })
    let home = PhoneHomeScreen(values: PhoneHomeValues.of(rows: [], needsYou: 0, machines: []), actions: actions)
    let machines = try #require(home.pageEntries.first { $0.id == "machines" })
    let needs = try #require(home.pageEntries.first { $0.id == "needsYou" })
    let old = PhoneHomePages.Visit()
    old.choose(machines, available: { false }, interacted: actions.interacted)
    old.retire()
    old.choose(machines, available: { true }, interacted: actions.interacted)
    #expect(events.isEmpty)

    let fresh = PhoneHomePages.Visit()
    fresh.choose(machines, available: { true }, interacted: actions.interacted)
    fresh.choose(needs, available: { true }, interacted: actions.interacted)
    #expect(events == ["cancel opening", "machines"])
    PhoneHomePages.Visit().choose(needs, available: { true }, interacted: actions.interacted)
    #expect(events == ["cancel opening", "machines", "cancel opening", "needsYou"])
}

#if os(macOS)
@MainActor @Test func a4313_narrowHeaderKeepsOneMenuAndTheExistingShortcuts() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let home = PhoneHomeScreen(values: PhoneHomeValues.of(rows: [], needsYou: 1, machines: []),
                               actions: PhoneHomeActions(openNeedsYou: {}, openMachines: {}), memoryModel: setup.model)
        .environment(\.phoneCommandOpen, {})
        .environment(\.scenePhase, .active)
        .frame(width: 284)
    let (window, root) = PhoneSnapshot.laidOutView(of: home, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.close() }
    #expect(!window.isVisible)
    let nodes = a3012Nodes(root)
    for id in ["home.pages", "home.needsYou", "home.agents", "home.projects", "home.memory",
               "home.habits", "home.artifacts", "home.commands", "home.talk"] {
        #expect(nodes.count { $0.id == id } == 1, "Missing or duplicate \(id)")
    }
    let menu = try #require(nodes.first { $0.id == "home.pages" })
    #expect(menu.object.accessibilityLabel?() == "Pages")
    let commands = await setup.host.commands
    #expect(commands.isEmpty)
}
#endif
