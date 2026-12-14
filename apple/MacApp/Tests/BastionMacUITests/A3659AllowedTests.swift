import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

@MainActor private func withList59(
    _ commands: [(String, String)]?, _ test: @MainActor (AppModel, PaletteController, URL) throws -> Void
) async throws {
    try await withFixApp { app, dock in
        let file = app.config.hostsFile.deletingLastPathComponent().appendingPathComponent("device-allow.json")
        if let commands {
            var list = try DeviceAllowList(file: file)
            for (command, cwd) in commands {
                try list.add(hostRecord: "rec-box", command: command, cwd: cwd, now: Date(timeIntervalSince1970: 1))
            }
            app.startDeviceRequests()
        }
        let controller = dock.controller
        controller.dashboard?.model.registeredApp = { [weak app] in app }
        controller.openPalette(">Approvals: Forget", animated: false)
        let bar = controller.palette
        defer { bar.close() }
        let picker = try #require(bar.items.first { $0.key == "approvals.forget" })
        #expect(picker.label == "Approvals: Forget an always-allowed command")
        picker.run()
        #expect(!bar.step.isRoot)
        try test(app, bar, file)
    }
}

@MainActor @Test func a3659_filterAndForgetOnlyTheLocalEntryInThatFolder() async throws {
    try await withList59([("swift test", ""), ("swift test", "/work")]) { app, bar, file in
        #expect(bar.items.map(\.detail) == ["Box · Home folder", "Box · /work"])
        let old = try #require(bar.items.first)
        bar.setText("swift box /work")
        old.run()
        #expect(app.alwaysAllow?.first?.entries.count == 2)
        try #require(bar.items.count == 1)
        let chosen = try #require(bar.items.first)
        #expect(chosen.label == "swift test")
        #expect(chosen.key == "approvals.row.1")
        chosen.run()
        chosen.run()
        #expect(!bar.isOpen)
        #expect(bar.shownToast == "It asks again before swift test")
        let updated = try DeviceAllowList(file: file)
        #expect(updated.entries(hostRecord: "rec-box").map(\.cwd) == [""])
        #expect(app.alwaysAllow?.first?.entries == updated.entries(hostRecord: "rec-box"))
    }
}

@MainActor @Test func a3659_anEmptyListAndAnUnreadListAreDifferent() async throws {
    try await withList59(nil) { _, bar, _ in
        #expect(bar.items.map(\.label) == ["The allow list couldn’t be read on this Mac."])
    }
    try await withList59([]) { _, bar, _ in
        #expect(bar.items.map(\.label) == ["No command is always allowed"])
    }
}

@MainActor @Test func a3659_ambiguousAndSensitiveRowsAreNeverOffered() async throws {
    let list = [("cat .env", ""), ("ls", "/é"), ("ls", "/e\u{301}"), ("whoami", "/safe")]
    try await withList59(list) { app, bar, _ in
        #expect(bar.items.map(\.label) == ["whoami", "Review hidden or similar commands in Settings → Approvals."])
        bar.setText("env")
        let note = try #require(bar.items.first)
        #expect(note.contentAvailable?() == false)
        note.run()
        #expect(app.alwaysAllow?.first?.entries.count == list.count)
    }
}

@MainActor @Test func a3659_changedHostOrNewGrantCannotBeRemovedByAnOldRow() async throws {
    try await withList59([("swift test", "")]) { app, bar, file in
        let first = try #require(bar.items.first)
        app.hosts["rec-box"]?.record.name = "Renamed"
        first.run()
        #expect(app.alwaysAllow?.first?.entries.count == 1)
        let second = try #require(bar.items.first)
        let allowed = try #require(app.alwaysAllow?.first?.entries.first)
        #expect(app.removeAllowed(allowed) == nil)
        second.run()
        #expect(bar.shownToast != "It asks again before swift test")
        var saved = try DeviceAllowList(file: file)
        try saved.add(hostRecord: "rec-box", command: "swift test", cwd: "", now: Date())
        app.devices = nil
        app.startDeviceRequests()
        second.run()
        #expect(app.alwaysAllow?.first?.entries.count == 1)
        bar.update()
        let replacement = try #require(bar.items.first)
        bar.back()
        replacement.run()
        #expect(app.alwaysAllow?.first?.entries.count == 1)
    }
}

@MainActor @Test func a3659_failureToWriteNeverConfirmsOrRemovesTheGrant() async throws {
    try await withList59([("swift test", "")]) { app, bar, file in
        let row = try #require(bar.items.first)
        let manager = FileManager.default
        try manager.moveItem(at: file, to: file.appendingPathExtension("backup"))
        try manager.createDirectory(at: file, withIntermediateDirectories: false)
        row.run()
        #expect(bar.isOpen)
        #expect(bar.shownToast == "The command couldn’t be removed. Check Settings → Approvals.")
        #expect(app.alwaysAllow?.first?.entries.count == 1)
    }
}
