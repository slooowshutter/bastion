import BastionKit
import Foundation

/// Only the proof of an observed state is retained. No repository, branch or
/// other workspace text is part of the notification.
struct PhoneReviewNotification: Equatable {
    private struct Target: Equatable {
        let projectID: String
        let projectCreated: UInt64
        let created: UInt64
        let branch: Data
        let repository: String
        let number: UInt64
    }

    let workspaceID: String
    private let target: Target
    private let stage: BNWorkspaceStage
    fileprivate let updated: UInt64

    static func read(_ work: WorkState) -> [String: Self] {
        let projects = Dictionary(grouping: work.projects, by: \.projectID)
        let spaces = Dictionary(grouping: work.workspaces, by: \.workspaceID)
        var values: [String: Self] = [:]
        for (id, progress) in work.progress {
            guard id == progress.workspaceID, BastionID.isValid(id),
                  spaces[id]?.count == 1, let space = spaces[id]?.first,
                  BastionID.isValid(space.projectID), projects[space.projectID]?.count == 1,
                  let project = projects[space.projectID]?.first else { continue }
            values[id] = Self(progress, space, project)
        }
        return values
    }

    private init?(_ progress: BNWorkspaceProgress, _ space: BNWorkspace, _ project: BNProject) {
        let origin = project.originURL
        guard progress.updatedMs > 0,
              [.inReview, .readyToMerge, .merged].contains(progress.stage),
              project.kind == .git, !project.chief, project.createdMs > 0,
              space.state == .ready, space.createdMs > 0, space.level != .chiefSteers,
              !space.branch.isEmpty, space.archivedMs == 0, space.movedMs == 0,
              space.moveID.isEmpty, space.movedToHostID.isEmpty,
              let repo = GitHubOrigin.repository(origin.hasSuffix("/") ? String(origin.dropLast()) : origin),
              let first = repo.first, first.isLetter || first.isNumber else { return nil }

        let steps = Dictionary(grouping: progress.left, by: \.id)
        func step(_ id: String) -> BNLeftRow? { steps[id]?.count == 1 ? steps[id]?.first : nil }
        guard let opened = step("pr_open"), opened.state == .done,
              let merge = step("merge"), merge.url.utf8.elementsEqual(opened.url.utf8),
              merge.state == (progress.stage == .merged ? .done : .notDone),
              let suffix = opened.url.split(separator: "/").last, let number = UInt64(suffix), number > 0,
              opened.url.utf8.allSatisfy({ $0 < 128 }),
              opened.url.lowercased() == "https://github.com/\(repo)/pull/\(number)".lowercased()
        else { return nil }
        if progress.stage == .readyToMerge {
            guard ["agent_done", "committed", "questions"].allSatisfy({ step($0)?.state == .done }),
                  progress.left.allSatisfy({ $0.id == "merge" || $0.state == .done }) else { return nil }
        }
        workspaceID = space.workspaceID
        target = Target(projectID: project.projectID, projectCreated: project.createdMs, created: space.createdMs,
                        branch: Data(space.branch.utf8), repository: repo, number: number)
        stage = progress.stage
        updated = progress.updatedMs
    }

    func follows(_ previous: Self, settings: BNReviewAlerts) -> Bool {
        guard workspaceID == previous.workspaceID, target == previous.target,
              updated > previous.updated else { return false }
        switch (previous.stage, stage) {
        case (.inReview, .readyToMerge): return settings.readyToMerge
        case (.inReview, .merged), (.readyToMerge, .merged): return settings.merged
        default: return false
        }
    }

    fileprivate var notification: PhoneLocalNotification {
        let ready = stage == .readyToMerge
        let id = "review:\(ready ? "ready" : "merged"):\(workspaceID)"
        return PhoneLocalNotification(identifier: id, threadID: id, title: "Bastion",
                                      body: ready ? "A pull request is ready to merge." : "A pull request was merged.",
                                      category: nil, userInfo: [:])
    }
}

/// A permission prompt can outlive a review, a preference or a connection.
/// Forget the pending ID at the first mismatch, even if the same state returns.
@MainActor
struct PhoneReviewNotifications {
    private struct Stream {
        let link: PhoneMachineLink.ID
        let settings: BNReviewAlerts
        let seq: UInt64
        let rows: [String: PhoneReviewNotification]
        var pending: [String: UUID] = [:]
    }

    fileprivate struct Gap: Hashable {
        let pair: PhoneAlertPreferences.Pair
        let identifier: String
    }

    struct Event {
        fileprivate let id = UUID()
        fileprivate let recordID: String
        fileprivate let row: PhoneReviewNotification
        fileprivate let gap: Gap
        let notification: PhoneLocalNotification
    }

    private var streams: [String: Stream] = [:]
    private var last: [Gap: (id: UUID, at: Date)] = [:]
    private var catchingUp: Set<String> = []
    private var ambiguous: [String: [String: UInt64]] = [:]

    mutating func reset(_ recordID: String, progress: [BNWorkspaceProgress]?) {
        streams[recordID] = nil
        ambiguous[recordID] = nil
        guard let progress else {
            catchingUp.insert(recordID)
            return
        }
        catchingUp.remove(recordID)
        // WorkStore keeps the last row for a duplicate ID. It cannot prove a transition.
        let duplicates = Dictionary(grouping: progress, by: \.workspaceID).compactMapValues {
            $0.count > 1 ? $0.last?.updatedMs : nil
        }
        if !duplicates.isEmpty { ambiguous[recordID] = duplicates }
    }

    mutating func step(_ model: PhoneModel, alerts: PhoneAlertPreferences, at: Date) -> [Event] {
        last = last.filter { at.timeIntervalSince($0.value.at) < Limits.notifyMinGap }
        var events: [Event] = []
        var next: [String: Stream] = [:]
        if model.presence.active {
            for host in model.hosts where !catchingUp.contains(host.id) {
                guard let link = alerts.target(host.id), let pair = PhoneAlertPreferences.Pair(host.record),
                      let settings = alerts.reviews.confirmed(link), settings.readyToMerge || settings.merged else { continue }
                let old = streams[host.id]
                let continuous = old?.link == link && old?.settings == settings
                let seq = host.host.seq
                if continuous, old?.seq == seq {
                    next[host.id] = old
                    continue
                }
                var rows = PhoneReviewNotification.read(host.work)
                if let blocked = ambiguous[host.id] {
                    for (id, updated) in blocked where rows[id]?.updated == updated { rows[id] = nil }
                }
                var stream = Stream(link: link, settings: settings, seq: seq, rows: rows)
                if continuous, let old, seq > old.seq, seq - old.seq == 1 {
                    for (id, row) in stream.rows {
                        guard let before = old.rows[id] else { continue }
                        if row == before {
                            stream.pending[id] = old.pending[id]
                        } else if row.follows(before, settings: settings) {
                            let notification = row.notification
                            let gap = Gap(pair: pair, identifier: notification.identifier)
                            guard last[gap] == nil else { continue }
                            let event = Event(recordID: host.id, row: row, gap: gap, notification: notification)
                            stream.pending[id] = event.id
                            events.append(event)
                        }
                    }
                }
                next[host.id] = stream
            }
        }
        streams = next
        return events
    }

    func current(_ event: Event, model: PhoneModel, alerts: PhoneAlertPreferences) -> Bool {
        guard model.presence.active, let stream = streams[event.recordID],
              stream.pending[event.row.workspaceID] == event.id,
              alerts.target(event.recordID) == stream.link, alerts.reviews.confirmed(stream.link) == stream.settings,
              let host = model.hosts.first(where: { $0.id == event.recordID }), host.host.seq == stream.seq,
              PhoneAlertPreferences.Pair(host.record) == event.gap.pair else { return false }
        return PhoneReviewNotification.read(host.work)[event.row.workspaceID] == event.row
    }

    mutating func reserve(_ event: Event, at: Date) -> Bool {
        if let prior = last[event.gap], at.timeIntervalSince(prior.at) < Limits.notifyMinGap { return false }
        last[event.gap] = (event.id, at)
        return true
    }

    mutating func finish(_ event: Event, shown: Bool) {
        if streams[event.recordID]?.pending[event.row.workspaceID] == event.id {
            streams[event.recordID]?.pending[event.row.workspaceID] = nil
        }
        if !shown, last[event.gap]?.id == event.id { last[event.gap] = nil }
    }
}
