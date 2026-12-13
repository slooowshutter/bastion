import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor
private func a3147Archived(_ stamp: UInt64) -> PhoneHost {
    var host = NeedsYouChiefSample.host
    host.record.id = "host-a"
    host.work.chief = ChiefState()
    host.work.projects = [.with { $0.projectID = "project"; $0.name = "Example"; $0.kind = .git }]
    host.work.workspaces = [.with {
        $0.workspaceID = "shared"
        $0.projectID = "project"
        $0.name = "Archive"
        $0.state = .archived
        $0.archivedMs = stamp
    }]
    return host
}

@MainActor @Test func a3147_archiveAgeUsesHostTimeAndOmitsUnknownOrFutureDates() throws {
    let now = Date(timeIntervalSince1970: 86401)
    let host = a3147Archived(1000)
    let item = try #require(PhoneArchiveTarget.archived(on: host).first)
    #expect(item.subtitle(on: host, now: now) == "1d ago")
    #expect(item.subtitle(on: host, now: Date(timeIntervalSince1970: 1)) == "Just archived")
    #expect(item.subtitle(on: host, now: Date(timeIntervalSince1970: 0)) == nil)
    let unknown = a3147Archived(0)
    let missing = try #require(PhoneArchiveTarget.archived(on: unknown).first)
    #expect(missing.subtitle(on: unknown, now: now) == nil)
}

@MainActor @Test func a3147_archiveReferenceOnlyFromThisWorkspaceAndMac() throws {
    let now = Date(timeIntervalSince1970: 3601)
    var host = a3147Archived(1000)
    let item = try #require(PhoneArchiveTarget.archived(on: host).first)
    let address = "https://github.com/example/project/pull/42"
    host.work.progress["shared"] = .with {
        $0.workspaceID = "shared"
        $0.left = [
            .with { $0.id = "ci"; $0.url = address },
            .with { $0.id = "pr_open"; $0.url = "file:///example/project/pull/42" },
        ]
    }
    #expect(item.subtitle(on: host, now: now) == "1h ago")
    host.work.progress["shared"]?.left.append(.with { $0.id = "merge"; $0.url = address })
    #expect(item.subtitle(on: host, now: now) == "PR #42 · 1h ago")
    host.work.progress["shared"]?.workspaceID = "other"
    #expect(item.subtitle(on: host, now: now) == "1h ago")
    host.record.id = "host-b"
    #expect(item.subtitle(on: host, now: now) == nil)
}
