import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private final class Poster71: MacReviewPoster {
    var onOpen: (@MainActor (String, String) -> Void)?
    var requests = 0
    var posted: [(id: String, message: String, sound: NotificationSound)] = []

    func requestPermission() { requests += 1 }
    func post(id: String, notification: ChatNotification) { Issue.record("Unexpected chat notice") }
    func postReview(id: String, message: String, sound: NotificationSound) {
        posted.append((id, message, sound))
    }
}

@MainActor private struct Fixture71 {
    let poster = Poster71()
    let record = BastionID.make()
    let host = BastionID.make()
    let id = BastionID.make()
    let project = BastionID.make()
    let suite = "a3771-" + UUID().uuidString
    let preferences: UserDefaults
    let notifier: Notifier
    var settings: NotificationSettings { notifier.settings }

    init(bundle: String? = "fixture") throws {
        preferences = try #require(UserDefaults(suiteName: suite))
        notifier = Notifier(bundleIdentifier: bundle, makePoster: { [poster] in poster })
        notifier.settings = NotificationSettings(defaults: preferences)
        notifier.showBadge = { _ in Issue.record("A review cannot change the badge") }
    }

    func finish() { preferences.removePersistentDomain(forName: suite) }

    func source(epoch: UInt32 = 1, generation: Int = 1) -> MacReviewAlerts.Source {
        .init(recordID: record, hostID: host, connection: ObjectIdentifier(poster), generation: generation, epoch: epoch)
    }

    func progress(_ stage: BNWorkspaceStage, _ time: UInt64) -> BNWorkspaceProgress {
        var item = BNWorkspaceProgress()
        item.workspaceID = id
        item.updatedMs = time
        item.stage = stage
        item.left = ["agent_done", "questions", "committed", "pr_open", "merge"].map { key in
            var row = BNLeftRow()
            row.id = key
            row.state = key == "merge" && stage != .merged ? .notDone : .done
            if key == "merge" || key == "pr_open" { row.url = "https://github.com/team/private-repo/pull/42" }
            return row
        }
        return item
    }

    func work(_ progress: BNWorkspaceProgress) -> WorkState {
        var work = WorkState()
        work.projects = [.with {
            $0.projectID = project
            $0.createdMs = 1
            $0.kind = .git
            $0.originURL = "https://github.com/team/private-repo"
        }]
        work.workspaces = [.with {
            $0.workspaceID = id
            $0.projectID = project
            $0.branch = "private-name"
            $0.createdMs = 2
            $0.state = .ready
        }]
        work.progress[id] = progress
        return work
    }

    func start(_ duplicates: Bool = false) {
        let first = progress(.inReview, 3)
        notifier.reviewSnapshot(source(), work: work(first), progress: duplicates ? [first, first] : [first])
    }

    func update(_ stage: BNWorkspaceStage, _ time: UInt64, active: Bool = false, offset: TimeInterval = 0) {
        let item = progress(stage, time)
        notifier.reviewChanged(source(), work: work(item), progress: item, appActive: active,
                               now: Date(timeIntervalSinceReferenceDate: offset))
    }
}

@MainActor @Test func a3771_bothChoicesPersistOnThisMacAndRestoreWithTheOriginalSettings() throws {
    let f = try Fixture71()
    defer { f.finish() }
    let menu = ReviewAlertMenu(settings: f.settings)
    let root = NSHostingView(rootView: menu)
    let window = host(root, size: NSSize(width: 260, height: 80))
    defer { window.close() }
    root.layoutSubtreeIfNeeded()
    #expect(root.fittingSize.width > 0)
    #expect(!f.settings.isChanged && !menu.choice(.merged).wrappedValue && !menu.choice(.readyToMerge).wrappedValue)
    menu.choice(.merged).wrappedValue = true
    let again = NotificationSettings(defaults: f.preferences)
    #expect(again.reviewAlerts.merged && !again.reviewAlerts.readyToMerge && again.isChanged)
    menu.choice(.readyToMerge).wrappedValue = true
    #expect(again.reviewAlerts.readyToMerge && again.reviewAlerts.merged)
    again.restore()
    #expect(!f.settings.isChanged && !f.settings.reviewAlerts.merged && !f.settings.reviewAlerts.readyToMerge)
    #expect(f.poster.requests == 0)
}

@MainActor @Test func a3771_liveStagesMustBeEnabledAndEachObeysTheSoundBackgroundAndGap() throws {
    let f = try Fixture71()
    defer { f.finish() }
    f.start()
    f.update(.readyToMerge, 4)
    f.update(.merged, 5)
    #expect(f.poster.requests == 0)
    f.settings.setReview(.readyToMerge, enabled: true)
    f.settings.setReview(.merged, enabled: true)
    f.settings.set(.background, to: true)
    f.settings.sound = .none
    f.start()
    f.update(.readyToMerge, 4, active: true)
    f.update(.readyToMerge, 4)
    #expect(f.poster.posted.isEmpty)
    f.update(.merged, 5)
    f.start()
    f.settings.sound = .glass
    f.update(.readyToMerge, 4)
    f.update(.readyToMerge, 6)
    f.update(.merged, 7)
    try #require(f.poster.posted.count == 2)
    #expect(f.poster.requests == 1)
    #expect(f.poster.posted.map(\.sound) == [.none, .glass])
    #expect(f.poster.posted.map(\.message) == ["A pull request was merged.", "A pull request is ready to merge."])
    #expect(f.poster.posted.allSatisfy { !$0.id.contains(f.id) && !$0.id.contains(f.host) })
    f.start()
    f.update(.merged, 8, offset: Limits.notifyMinGap)
    #expect(f.poster.posted.count == 3)
}

@MainActor @Test func a3771_snapshotsDuplicatesMissingHostsAndReplacedConnectionsAreQuiet() throws {
    let f = try Fixture71()
    let silent = try Fixture71(bundle: nil)
    defer { f.finish(); silent.finish() }
    silent.settings.setReview(.merged, enabled: true)
    silent.start()
    silent.update(.merged, 4)
    #expect(silent.poster.requests == 0)
    f.settings.setReview(.merged, enabled: true)
    f.start(true)
    f.update(.merged, 4)
    for source in [f.source(epoch: 2), f.source(generation: 2)] {
        f.start()
        let current = f.progress(.merged, 4)
        f.notifier.reviewChanged(source, work: f.work(current), progress: current, appActive: false, now: Date())
        f.update(.merged, 4)
    }
    f.start()
    f.notifier.reviewDisconnected(f.record)
    f.update(.merged, 4)
    #expect(f.poster.posted.isEmpty && f.poster.requests == 0)
}
