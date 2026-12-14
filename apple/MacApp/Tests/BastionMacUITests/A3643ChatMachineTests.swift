import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3643_theMachineFollowsTheEmptyChatAndLeavesTheStartersAlone() async throws {
    for layout in [PageLayout.classic, .notion] {
        try await a2206Layout(layout) {
            let scene = A3002Chat(A3002Place.seoul, A3002Place.seoulChat)
            let list = scene.pane.list
            let machine = try #require(find(list, "chat.empty.machine") as? NSTextField)
            let context = try #require(find(list, ChatListID.empty) as? NSTextField)
            let size = NSSize(width: 336, height: 360)
            list.frame.size = size
            list.layoutSubtreeIfNeeded()
            #expect(machine.stringValue == "On Home Mac")
            #expect(!machine.isHidden && machine.frame.minY >= context.frame.maxY)
            #expect(machine.alignment == context.alignment)
            #expect(list.bounds.contains(machine.frame))
            let buttons = list.subviews.compactMap { $0 as? ChatStarterButton }
            #expect(buttons.count == 3 && buttons.allSatisfy { !$0.isHidden && $0.frame.minY >= machine.frame.maxY })
            Attachment.record(try Snapshotter.png(of: list, size: size, scale: 1), named: "a3643-\(layout).png")
            list.emptyMachineName = String(repeating: "Machine ", count: 15)
            list.layoutSubtreeIfNeeded()
            #expect(list.bounds.contains(machine.frame) && machine.toolTip == list.emptyMachineName)
            list.isCatchingUp = true
            #expect(machine.isHidden)
            list.isCatchingUp = false
            list.frame.size = NSSize(width: 160, height: 80)
            list.layoutSubtreeIfNeeded()
            #expect(machine.isHidden)
            scene.chat.hosts = { [] }
            scene.render()
            #expect(list.emptyMachineName == nil)
            #expect(scene.host.sent.isEmpty && scene.box.isEmpty)
        }
    }
}
