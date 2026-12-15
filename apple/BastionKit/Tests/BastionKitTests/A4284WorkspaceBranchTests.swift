import SwiftUI
import Testing
@testable import BastionKit

private struct Family84 {
    let workspace = BastionID.make()
    let interval: Range<UInt64> = 10..<1_000

    func chat(_ born: UInt64, parent: String = "") -> BNChat {
        .with {
            $0.chatID = BastionID.make()
            $0.workspaceID = workspace
            $0.createdMs = born
            $0.title = "Work \(born)"
            $0.model = "current-model"
            $0.parentChatID = parent
        }
    }

    func branches(_ chats: [BNChat]) -> WorkspaceUsageBranches {
        let rows = WorkspaceUsageTask.rows(workspaceID: workspace, interval: interval, chats: chats, running: [])
        return WorkspaceUsageBranches(rows: rows, chats: chats)
    }
}

@Test func a4284_trueParentAndChronologicalFamiliesWithKeyboardNavigation() throws {
    let f = Family84()
    let one = f.chat(5), two = f.chat(20), three = f.chat(30), single = f.chat(40)
    let helper = f.chat(50, parent: one.chatID)
    let grandchild = f.chat(60, parent: helper.chatID)
    let equal = f.chat(20, parent: two.chatID)
    let hidden = f.chat(70, parent: three.chatID)
    let chats = [helper, single, grandchild, one, hidden, three, equal, two]
    let tree = f.branches(chats)
    let folded = tree.initiallyFolded
    #expect(folded == [three.chatID])
    let shown = tree.visible(folded: folded)
    #expect(shown.map(\.id) == [one.chatID, helper.chatID, grandchild.chatID, two.chatID, equal.chatID, three.chatID, single.chatID])
    #expect(shown.map(\.descendants) == [2, 0, 0, 1, 0, 1, 0])
    #expect(shown[2].parentTitle == helper.title && shown[2].root == one.chatID)
    #expect(shown[2].model == grandchild.model)
    #expect(tree.links == f.branches(chats.reversed()).links)
    #expect(tree.move(.rightArrow, from: three.chatID, folded: folded) == .fold(three.chatID, false))
    #expect(tree.move(.upArrow, from: single.chatID, folded: folded) == .focus(three.chatID))
    #expect(tree.move(.downArrow, from: three.chatID, folded: folded) == .focus(single.chatID))
    #expect(tree.move(.leftArrow, from: grandchild.chatID, folded: folded) == .focus(one.chatID))
    #expect(tree.move(.leftArrow, from: one.chatID, folded: folded) == .fold(one.chatID, true))
    #expect(tree.move(.rightArrow, from: one.chatID, folded: folded) == .focus(helper.chatID))
    #expect(tree.move(.downArrow, from: hidden.chatID, folded: folded) == nil)
    #expect(tree.move(.upArrow, from: one.chatID, folded: folded) == nil)
    #expect(tree.move(.downArrow, from: single.chatID, folded: folded) == nil)
    #expect(tree.move(.rightArrow, from: single.chatID, folded: []) == nil)
    #expect(tree.visible(folded: []).count == chats.count)
}

@Test func a4284_missingAmbiguousLaterOrCyclicAncestorsDoNotAbsorbOtherTasks() {
    let f = Family84()
    var root = f.chat(20)
    var child = f.chat(30, parent: root.chatID)
    let next = f.chat(40, parent: child.chatID)
    let initial = f.branches([root, child, next])
    var other = root
    other.workspaceID = BastionID.make()
    func independent(_ chats: [BNChat], expected: Int) {
        let display = f.branches(chats)
        #expect(display.links != initial.links)
        #expect(display.members.count == expected)
        #expect(display.members.allSatisfy { $0.root == $0.id && $0.descendants == 0 && $0.parentTitle == nil })
    }
    independent([root, other, child, next], expected: 2)
    independent([other, child, next], expected: 2)
    root.createdMs = 35
    independent([root, child, next], expected: 3)
    root.createdMs = 30
    root.parentChatID = child.chatID
    independent([root, child, next], expected: 3)
    child.parentChatID = child.chatID
    child.model = "model\ntext"
    independent([root, child, next], expected: 3)
    #expect(f.branches([child]).members.first?.model == nil)
}

@MainActor @Test func a4284_foldingAwayAChildCancelsItsInspectionWithoutReadingAnotherChat() async throws {
    let f = Family84()
    let root = f.chat(20)
    let helper = f.chat(25, parent: root.chatID)
    let tree = f.branches([helper, root])
    let reader = WorkspaceUsageTurnsReader<UUID>()
    let scope = WorkspaceUsageTurnsReader<UUID>.Scope(visit: UUID(), host: Data("host".utf8),
                                                       interval: f.interval, workspace: f.workspace)
    let request = try #require(tree.members.last?.task.request)
    var reads = 0
    reader.open(request, in: scope, current: { _ in true }) { _ in
        reads += 1
        throw ConnectionError.stopped
    }
    reader.retainSelection(in: tree.visible(folded: []))
    #expect(reader.selection?.request == request)
    let job = try #require(reader.task)
    reader.retainSelection(in: tree.visible(folded: [root.chatID]))
    await job.value
    #expect(job.isCancelled && reader.task == nil && reader.selection == nil && reads == 0)
    let view = try #require(WorkspaceUsageTurns(
        visit: UUID(), hostID: BastionID.make(), workspaceID: f.workspace,
        interval: f.interval, chats: [root, helper], current: { _ in reads += 1; return true },
        readTurns: { _ in reads += 1; throw ConnectionError.stopped },
        readCalls: { _ in reads += 1; throw ConnectionError.stopped },
        readPreview: { _ in reads += 1; throw ConnectionError.stopped }))
    for width: CGFloat in [220, 640] {
        let content = view.frame(width: width).environment(\.dynamicTypeSize, .accessibility2)
        let image = try #require(ImageRenderer(content: content).cgImage)
        #expect(image.width == Int(width) && image.height > 100)
    }
    #expect(reads == 0)
}
