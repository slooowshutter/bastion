import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func withHabits64(
    _ test: @MainActor (PhoneModel, PhoneMachineRow, FixtureWorld) async throws -> Void
) async throws {
    let temp = try PhoneTempFolder().make()
    let folder = try FixtureHost.folder(in: temp.url)
    let world = FixtureWorld(habits: true)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer(world: world) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); temp.remove() } }
    await phoneEventually("current Mac") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let record = try #require(model.hosts.first?.record)
    let row = PhoneMachineRow(recordID: record.id, machine: PhoneRoot.machine(of: record),
                              address: PairingAddress.text(of: record.endpoint), link: .connected)
    try await test(model, row, world)
}

@MainActor @Test
func a4064_selectionRequiresOneLiveMacAndExactProjectIdentities() async throws {
    try await withHabits64 { model, row, world in
        let live = try #require(PhoneHabitSelection(model, machines: [row], selectedID: row.id))
        #expect(live.projects == model.hosts.first?.work.projects)
        #expect(live.source.target.expectedHostID == FixtureHost.hostID)
        #expect(PhoneHabitSelection(model, machines: [row], selectedID: nil) == nil)
        #expect(PhoneHabitSelection(model, machines: [row], selectedID: "missing") == nil)
        #expect(PhoneHabitSelection(model, machines: [row, row], selectedID: row.id) == nil)
        var stale = row
        stale.link = .connecting
        #expect(PhoneHabitSelection(model, machines: [stale], selectedID: row.id) == nil)
        stale = row
        stale.address += "-replaced"
        #expect(PhoneHabitSelection(model, machines: [stale], selectedID: row.id) == nil)
        #expect(await world.habitReads == 0)

        let target = live.source.target
        let book = HabitBook()
        let current: @MainActor () -> HabitBook.Target? = {
            guard let found = PhoneHabitSelection(model, machines: [row], selectedID: row.id),
                  found.link == live.link else { return nil }
            return found.source.target
        }
        await book.load(target, current: current)
        let empty = try #require(book.snapshot)
        #expect(empty.habits.isEmpty)
        let project = try #require(live.projects.first { BastionID.isValid($0.projectID) && !$0.chief })
        var draft = BNHabitDraft()
        draft.habitID = BastionID.make()
        draft.name = "Weekly activity"
        draft.note = "Review these counts"
        draft.projectID = project.projectID
        draft.projectCreatedMs = project.createdMs
        draft.projectName = project.name
        #expect(await book.change(.create(draft), revision: empty.revision, on: target, current: current))
        let created = try #require(book.snapshot)
        #expect(created.habits.first?.task == draft)
        #expect(await book.change(.pause(draft.habitID), revision: created.revision, on: target, current: current))
        let paused = try #require(book.snapshot)
        #expect(paused.habits.first?.nextMs == 0)
        #expect(await book.change(.runNow(draft.habitID), revision: paused.revision, on: target, current: current))
        let saved = try #require(book.snapshot)
        let run = try #require(saved.habits.first?.history.first)
        #expect(run.manual && run.toMs == run.ranMs && run.fromMs + Limits.habitWeekMs == run.toMs)
        #expect(run.workspaces > 0 && saved.habits.first?.nextMs == 0)
        model.modelListsConnection[row.id, default: 0] += 1
        #expect(current() == nil)
        #expect(await book.change(.runNow(draft.habitID), revision: saved.revision, on: target, current: current) == false)
        #expect(book.snapshot == nil)
        #expect(await world.habitReads == 4)
        #expect(await world.listHabits()?.revision == saved.revision)
        #expect(await FixtureWorld(habits: false).listHabits() == nil)
    }
}

#if os(macOS)
@Observable @MainActor private final class HabitVisit64 {
    var visible = true
}

@MainActor @Test
func a4064_mountedHomeReadsOnlyOnRevealAndRetiresTheOldBoard() async throws {
    try await withHabits64 { model, row, world in
        let home = PhoneHomeValues.of(rows: [], needsYou: 0, machines: [row])
        let screen = PhoneHomeScreen(values: home, shown: true, memoryModel: model)
        let (window, root) = PhoneSnapshot.laidOutView(of: screen.frame(width: 284), dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        let buttons = a3012Nodes(root).map(\.id)
        #expect(buttons.contains("home.habits") && buttons.contains("home.memory"))
        #expect(await world.habitReads == 0)

        let visit = HabitVisit64()
        let page = PhoneHabitSheet(model: model, machines: [row], selectedID: nil) { visit.visible }
        let (sheet, view) = PhoneSnapshot.laidOutView(of: page.environment(\.scenePhase, .active), dynamicTypeSize: .large)
        defer { sheet.orderOut(nil) }
        @MainActor func has(_ id: String) -> Bool {
            view.layoutSubtreeIfNeeded()
            return a3012Nodes(view).contains { $0.id == id }
        }
        await phoneEventually("loaded the selected Mac") { has("habits.new") }
        #expect(has("habits.machine") && has("habits.done"))
        #expect(await world.habitReads == 1)
        visit.visible = false
        await phoneEventually("cleared the old board") { has("habits.unavailable") && !has("habits.new") }
        visit.visible = true
        await phoneEventually("read again on reveal") { has("habits.new") }
        #expect(await world.habitReads == 2)
        #expect(await world.memoryReads == 0)
    }
}
#endif
