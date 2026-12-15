import BastionKit
import Foundation

@MainActor protocol MacReviewPoster: NotificationPoster {
    func postReview(id: String, message: String, sound: NotificationSound)
}

/// Only a new progress event can advance a review. Rebuilding the previous
/// review from today's project could join unrelated branches or repositories.
struct MacReviewAlerts {
    struct Source: Equatable {
        let recordID: String
        let hostID: String
        let connection: ObjectIdentifier
        let generation: Int
        let epoch: UInt32
    }

    private struct Stream {
        let source: Source
        var rows: [String: ReviewTransition]
    }

    private struct Gap: Hashable {
        let hostID: String
        let workspaceID: String
        let ready: Bool
    }

    private var streams: [String: Stream] = [:]
    private var delivered: [Gap: Date] = [:]

    mutating func disconnect(_ recordID: String) {
        streams[recordID] = nil
    }

    mutating func snapshot(_ source: Source, work: WorkState, progress: [BNWorkspaceProgress]) {
        var unique = Set<String>()
        var rows = ReviewTransition.read(work)
        for row in progress where !unique.insert(row.workspaceID).inserted {
            rows[row.workspaceID] = nil
        }
        streams[source.recordID] = Stream(source: source, rows: rows)
    }

    mutating func update(
        _ source: Source, work: WorkState, progress: BNWorkspaceProgress, enabled: BNReviewAlerts, now: Date
    ) -> ReviewTransition? {
        let recordID = source.recordID
        guard streams[recordID]?.source == source else {
            disconnect(recordID)
            return nil
        }
        let id = progress.workspaceID
        let before = streams[recordID]?.rows[id]
        // Recheck the one changed progress row against the current projects.
        var scoped = work
        scoped.progress = work.progress[id] == progress ? [id: progress] : [:]
        let current = ReviewTransition.read(scoped)[id]
        streams[recordID]?.rows[id] = current
        guard let before, let current, current.follows(before, settings: enabled) else { return nil }
        delivered = delivered.filter { now.timeIntervalSince($0.value) < Limits.notifyMinGap }
        let gap = Gap(hostID: source.hostID, workspaceID: id, ready: current.ready)
        guard delivered[gap] == nil else { return nil }
        delivered[gap] = now
        return current
    }
}
