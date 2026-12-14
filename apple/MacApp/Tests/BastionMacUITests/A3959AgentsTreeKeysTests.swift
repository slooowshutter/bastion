import AppKit
import SwiftUI
import Testing
@testable import BastionMacUI

/// A waiting lead with an active child. Selecting either must leave the approval untouched.
@MainActor private func a3959Tree(_ check: @MainActor (A3725Scene, DashboardAgent, DashboardAgent) async throws -> Void) async throws {
    try await a3725Scene { scene in
        let parent = try scene.agent
        var child = a959Chat("review", parent.workspaceID, state: .running, minutesAgo: 1)
        child.parentChatID = parent.id
        scene.hosts[0].work.chats.append(child)
        scene.model.openChat = { _ in Issue.record("Selection opened the chat") }
        scene.model.needsYou.send = { _, _, done in Issue.record("Selection sent an answer"); done(nil) }
        scene.model.refresh()
        scene.dashboard.view.window?.makeFirstResponder(nil)
        let lead = try scene.agent
        let member = try #require(lead.children.first)
        let watched = await scene.wire.host.subscribed
        try await check(scene, lead, member)
        #expect(await scene.wire.host.commands.isEmpty)
        #expect(await scene.wire.host.subscribed == watched)
        #expect(scene.chat.slots[parent.id] == nil)
    }
}

@MainActor @Test func a3959_onlyAnUnmodifiedKeyDownOnTheCardChoosesItsAgent() async throws {
    try await a3959Tree { scene, lead, child in
        let model = scene.model
        let link = scene.link
        let keys = AgentsTreeKeys(child, in: model, link: link)
        @MainActor func select(_ agent: DashboardAgent) { #expect(link.pin(agent, in: model.state)) }
        @MainActor func press(_ key: KeyEquivalent, _ modifiers: EventModifiers = [], phase: KeyPress.Phases = .down,
                              focus: AgentsTreeKeys.Focus? = .card) -> Bool {
            keys.handle(key, modifiers: modifiers, phase: phase, focus: focus, visible: true, select: select)
        }
        for key in [KeyEquivalent.return, .space] {
            #expect(!press(key, focus: nil))
            #expect(!press(key, focus: .fold))
            #expect(!press(key, phase: .repeat))
            #expect(!press(key, phase: .up))
            for modifier in [EventModifiers.command, .option, .control, .shift] {
                #expect(!press(key, modifier))
            }
        }
        #expect(!press(.escape))
        #expect(!press(.downArrow))
        #expect(link.pinned == lead.id)
        try #require(press(.return))
        #expect(link.pinned == child.id && !link.arming.isArmed)
        #expect(!press(.space))
        let parent = AgentsTreeKeys(lead, in: model, link: link)
        try #require(parent.handle(.space, modifiers: [], phase: .down, focus: .card, visible: true, select: select))
        #expect(link.pinned == lead.id && !link.arming.isArmed)
    }
}

@MainActor @Test func a3959_oldCoveredReplacedOrHiddenCardsCannotSelect() async throws {
    try await a3959Tree { scene, lead, child in
        let model = scene.model
        let link = scene.link
        @MainActor func current() -> AgentsTreeKeys { AgentsTreeKeys(child, in: model, link: link) }
        @MainActor func refuse(_ keys: AgentsTreeKeys, visible: Bool = true) {
            let select: (DashboardAgent) -> Void = { _ in Issue.record("An old card selected an agent") }
            #expect(!keys.press(visible: visible, select: select))
            #expect(!keys.handle(.return, modifiers: [], phase: .down, focus: .card, visible: visible, select: select))
        }
        let first = current()
        try #require(first.press(visible: true) { _ in })
        refuse(first, visible: false)
        let cover = NSView(frame: scene.dock.root.bounds)
        scene.dock.root.addSubview(cover)
        refuse(first)
        cover.removeFromSuperview()
        link.accessCover?.look()
        try #require(first.press(visible: true) { _ in })
        scene.hosts[0].work.chats[1].title = "A renamed child"
        refuse(first)
        scene.hosts[0].work.chats[1].title = child.name
        try #require(first.press(visible: true) { _ in })
        scene.hosts[0].work.chats[1].createdMs += 1
        model.refresh()
        refuse(first)
        let beforeMove = current()
        try #require(beforeMove.press(visible: true) { _ in })
        link.presentationChanged()
        refuse(beforeMove)
        let beforeFilter = current()
        link.focus(lead.project?.id)
        link.focus(nil)
        refuse(beforeFilter)
        let beforePage = current()
        model.page = .needsYou
        refuse(beforePage)
        model.page = .agents
        model.cameForward()
        refuse(beforePage)
        link.disappeared()
        refuse(current())
        #expect(link.pinned != child.id)
    }
}

@MainActor @Test func a3959_voiceOverSelectsOnTheMountedPageAndFoldsIndependently() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
    try await a3959Tree { scene, lead, child in
        let view = scene.dashboard.view
        @MainActor func node(_ id: String) -> AnyObject? {
            scene.dock.root.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [view]
            var seen = Set<ObjectIdentifier>()
            while let next = stack.popLast() {
                guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
                if next.accessibilityIdentifier?() == id { return next }
                stack += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        let parent = AgentsID.card(lead.id)
        let fold = parent + ".fold"
        let card = AgentsID.card(child.id)
        try await a923Until("the live tree and its separate fold button") { node(card) != nil && node(fold) != nil }
        let element = try #require(node(card))
        #expect(element.accessibilityLabel?() == "\(child.name), \(child.status.word)")
        try #require(element.accessibilityPerformPress?() == true)
        try await a923Until("the child's card is selected") {
            scene.link.pinned == child.id && node(card)?.isAccessibilitySelected?() == true
        }
        try #require(node(fold)?.accessibilityPerformPress?() == true)
        try await a923Until("only the child row is folded") { node(card) == nil && node(parent) != nil }
        #expect(scene.link.pinned == child.id)
        try #require(node(fold)?.accessibilityPerformPress?() == true)
        try await a923Until("the same selected card returned") { node(card)?.isAccessibilitySelected?() == true }
        try #require(node(parent)?.accessibilityPerformPress?() == true)
        try await a923Until("the lead is selected without folding") {
            scene.link.pinned == lead.id && node(parent)?.isAccessibilitySelected?() == true && node(card) != nil
        }
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3959-agents.png")
    }
}
