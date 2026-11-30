import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Part 21 (CONTRACTS-8.md 21.3): "What Bastion can reach", read through a host
// that holds each answer until the test gives it, and the row of Files and
// logs that the window's search finds. Nothing reaches a real host.

@MainActor
private final class A2101Host {
    var sent: [(hostID: String, command: BNCommand.OneOf_Body, done: @MainActor (DashboardCommands.Answer) -> Void)] = []

    var send: FilesSource.Send {
        { [self] hostID, command, done in sent.append((hostID, command, done)) }
    }

    func answer(_ answer: DashboardCommands.Answer) {
        sent.removeFirst().done(answer)
    }
}

private let charlot = FilesHost(id: "charlot", name: "charlot", isLocal: false, isReady: true)

@MainActor
@Test func a2101_the_list_comes_from_read_access_and_a_refresh_keeps_it_until_the_answer() {
    let host = A2101Host()
    let reading = AccessReading(host: charlot, send: host.send)
    reading.read()
    #expect(reading.phase == .reading && reading.busy)
    guard case .readAccess = host.sent.first?.command, host.sent.first?.hostID == "charlot" else {
        Issue.record("no read_access to charlot")
        return
    }
    let list = AccessPictures.access(.charlot)
    host.answer(.success(.access(list)))
    #expect(reading.phase == .shown(list) && !reading.busy)
    // Refresh: the list stays while the answer is on its way.
    reading.read()
    #expect(reading.phase == .shown(list) && reading.busy)
    host.answer(.failure(DashboardCommandFailure("the command has no body")))
    #expect(reading.phase == .outdated)
}

@MainActor
@Test func a2101_only_the_newest_answer_is_shown_and_a_failure_says_why() {
    let host = A2101Host()
    let reading = AccessReading(host: charlot, send: host.send)
    reading.read()
    reading.read()
    // The first read answers last: it is dropped.
    let late = host.sent.removeFirst()
    host.answer(.failure(DashboardCommandFailure("TCC.db is busy")))
    late.done(.success(.access(AccessPictures.access(.charlot))))
    #expect(reading.phase == .failed("TCC.db is busy"))
    reading.read()
    host.answer(.success(.logFiles(BNLogFiles())))
    #expect(reading.phase == .failed(DashboardCommandFailure.unexpected.text))
}

@MainActor
@Test func a2101_the_search_finds_the_button_by_permissions_and_folders() {
    let row = FilesPageRows.rows.first { $0.id == FilesPageRows.access }
    #expect(row?.label == "What Bastion can reach")
    for word in ["permissions", "full disk", "folders", "accessibility", "login items"] {
        #expect(row?.keywords.contains(word) == true, "\(word)")
    }
}

/// The pictures of the sheet and of the page with its button, kept in /tmp/a2101-shots/ for a look.
@MainActor
@Test func a2101_pictures_draw_each_case() throws {
    _ = NSApplication.shared
    let suite = "bastion.test.a2101.\(UUID().uuidString)"
    let style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let folder = URL(fileURLWithPath: "/tmp/a2101-shots")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for kind in AccessPictures.Case.allCases {
        let png = try #require(try SettingsWindowController.accessPicture(style: style, sample: kind.rawValue))
        #expect(png.count > 10_000, "\(kind.rawValue)")
        try png.write(to: folder.appendingPathComponent("\(kind.rawValue).png"))
    }
    #expect(try SettingsWindowController.accessPicture(style: style, sample: "nope") == nil)
}
