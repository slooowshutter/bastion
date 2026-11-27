import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

@MainActor @Test func a940_closedChecklistDefersColorChangesAndAnOpenBurstRebuildsOnce() async throws {
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let style = StyleModel(defaults: defaults)
    let other = StyleModel(defaults: defaults)
    let dock = DockAppHost(style: style, store: nil)
    let controller = GetStartedController(defaults: nil)
    controller.dock = dock
    let closed = try #require(find(controller.view, GetStartedID.progress))
    func afterUpdates() async {
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
    style.select("cursor")
    style.select("clay")
    await afterUpdates()
    #expect(find(controller.view, GetStartedID.progress) === closed)
    controller.show()
    let open = try #require(find(controller.view, GetStartedID.progress))
    #expect(open !== closed)
    let reopenedTitle = try #require(find(controller.view, GetStartedID.pageTitle) as? NSTextField)
    #expect(reopenedTitle.textColor == style.tokens.text.color())
    other.select("cursor")
    await afterUpdates()
    #expect(find(controller.view, GetStartedID.progress) === open)

    let first: NSView? = await withCheckedContinuation { done in
        style.select("cursor")
        DispatchQueue.main.async {
            let progress = find(controller.view, GetStartedID.progress)
            DispatchQueue.main.async { done.resume(returning: progress) }
        }
        style.select("graphite")
    }
    let last = try #require(find(controller.view, GetStartedID.progress))
    #expect(last !== open)
    #expect(first === last)
    let finalTitle = try #require(find(controller.view, GetStartedID.pageTitle) as? NSTextField)
    #expect(finalTitle.textColor == style.tokens.text.color())

    let group = try #require(dock.dockView.model.group(holding: GetStartedController.panelID))
    let cover = DockPanel(id: "other", title: "Other", isWork: true, view: NSView())
    dock.dockView.open(cover, in: group.id)
    #expect(controller.isOpen && controller.view.superview == nil)
    style.select("clay")
    await afterUpdates()
    #expect(find(controller.view, GetStartedID.progress) === last)
    dock.dockView.change { $0.activate(GetStartedController.panelID) }
    let revealed = try #require(find(controller.view, GetStartedID.pageTitle) as? NSTextField)
    #expect(revealed !== finalTitle)
    #expect(revealed.textColor == style.tokens.text.color())
}
