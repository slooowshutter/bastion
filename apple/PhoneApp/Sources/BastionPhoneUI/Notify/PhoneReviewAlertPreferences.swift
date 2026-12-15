import BastionKit
import Foundation
import Observation
import os

/// Cache only which pairings to recheck. Delivery always needs the current Mac's response.
@MainActor @Observable
final class PhoneReviewAlertPreferences {
    enum Kind: String { case readyToMerge, merged }

    struct Selection: Equatable {
        let link: PhoneMachineLink.ID
        let settings: BNReviewAlerts
        private let id = UUID()

        fileprivate init(_ link: PhoneMachineLink.ID, _ settings: BNReviewAlerts) {
            self.link = link
            self.settings = settings
        }

        func enabled(_ kind: Kind) -> Bool { kind == .readyToMerge ? settings.readyToMerge : settings.merged }
    }

    enum State: Equatable {
        case idle, loading, confirmed(Selection), updating(Selection), uncertain, unavailable
    }

    private typealias Pair = PhoneAlertPreferences.Pair

    private struct Saved: Codable, Equatable {
        let revision: String
        let readyToMerge: Bool
        let merged: Bool

        init(_ value: BNReviewAlerts) {
            revision = value.revision
            readyToMerge = value.readyToMerge
            merged = value.merged
        }
    }

    private struct Visit {
        let id = UUID()
        let link: PhoneMachineLink.ID
        var state: State
        var task: Task<Void, Never>?
    }

    private let model: PhoneModel
    private var visits: [String: Visit] = [:]
    @ObservationIgnored private var saved: [Pair: Saved] = [:]
    /// Called only when a live confirmation becomes available or is withdrawn.
    /// The caller already reconciles disconnects in follow().
    @ObservationIgnored var changed: (@MainActor () -> Void)?

    init(model: PhoneModel) { self.model = model }

    private func live(_ recordID: String) -> PhoneMachineLink? {
        PhoneAlertPreferences.live(recordID, on: model)
    }

    func matches(_ machine: PhoneMachineRow, link: PhoneMachineLink.ID) -> Bool {
        guard let current = live(machine.id), current.id == link else { return false }
        return current.matches(machine)
    }

    func state(_ link: PhoneMachineLink.ID) -> State {
        let recordID = link.source.recordID
        guard live(recordID)?.id == link else { return .uncertain }
        guard let visit = visits[recordID], visit.link == link else { return .idle }
        return visit.state
    }

    func confirmed(_ link: PhoneMachineLink.ID) -> BNReviewAlerts? {
        guard case .confirmed(let selection) = state(link) else { return nil }
        return selection.settings
    }

    func refresh(_ link: PhoneMachineLink.ID) {
        switch state(link) {
        case .loading, .updating: return
        default: start(link)
        }
    }

    func change(_ kind: Kind, enabled: Bool, from selection: Selection) {
        guard state(selection.link) == .confirmed(selection), enabled != selection.enabled(kind) else { return }
        var update = BNChangeReviewAlerts()
        update.expectedRevision = selection.settings.revision
        update.readyToMerge = kind == .readyToMerge ? enabled : selection.settings.readyToMerge
        update.merged = kind == .merged ? enabled : selection.settings.merged
        start(selection.link, state: .updating(selection), update: update)
    }

    func follow() {
        for (recordID, visit) in visits where live(recordID)?.id != visit.link {
            visits.removeValue(forKey: recordID)?.task?.cancel()
        }
        for host in model.hosts where visits[host.id] == nil {
            guard let pair = Pair(host.record), let link = live(host.id)?.id else { continue }
            if saved[pair] == nil, let defaults = model.modelPreferences {
                var value = Saved(BNReviewAlerts())
                if let cached = defaults.object(forKey: pair.reviewKey) {
                    do {
                        guard let data = cached as? Data else { throw CocoaError(.coderReadCorrupt) }
                        let prior = try JSONDecoder().decode(Saved.self, from: data)
                        guard BastionID.isValid(prior.revision) else { throw CocoaError(.coderReadCorrupt) }
                        value = prior
                    } catch {
                        notifyLog.error("Invalid local pull request alert settings. Reopen Agent alerts to check them.")
                    }
                }
                saved[pair] = value
            }
            if let value = saved[pair], value.readyToMerge || value.merged { start(link) }
        }
    }

    private func start(_ link: PhoneMachineLink.ID, state: State = .loading, update: BNChangeReviewAlerts? = nil) {
        let recordID = link.source.recordID
        guard let current = live(recordID), current.id == link, let pair = Pair(current.host.record) else { return }
        let withdrawing = confirmed(link) != nil
        let visit = Visit(link: link, state: state)
        visits[recordID]?.task?.cancel()
        visits[recordID] = visit
        visits[recordID]?.task = Task { [weak self, connection = current.connection] in
            guard let self else { return }
            @MainActor func valid() -> Bool {
                !Task.isCancelled && self.visits[recordID]?.id == visit.id && self.live(recordID)?.id == link
            }
            guard valid() else { return }
            let generation = link.commandGeneration
            do {
                if let update {
                    try await connection.changeReviewAlerts(update, generation: generation, expectedHostID: pair.host)
                    guard valid() else { return }
                }
                let actual = try await connection.reviewAlerts(generation: generation, expectedHostID: pair.host)
                guard valid() else { return }
                let value = Saved(actual)
                if let update {
                    guard !actual.revision.isEmpty, actual.revision != update.expectedRevision,
                          actual.readyToMerge == update.readyToMerge, actual.merged == update.merged else {
                        throw CommandError(code: .internal, message: "Pull request alerts did not match the confirmed change.")
                    }
                }
                if let old = saved[pair], old.revision == value.revision, old != value {
                    throw CommandError(code: .internal, message: "Pull request alerts reused a revision.")
                }
                saved[pair] = value
                if let defaults = model.modelPreferences {
                    if value.revision.isEmpty {
                        defaults.removeObject(forKey: pair.reviewKey)
                    } else {
                        do { defaults.set(try JSONEncoder().encode(value), forKey: pair.reviewKey) }
                        catch { notifyLog.error("Couldn’t encode confirmed pull request alert settings.") }
                    }
                }
                visits[recordID]?.state = .confirmed(Selection(link, actual))
            } catch {
                guard valid() else { return }
                visits[recordID]?.state = (error as? CommandError)?.code == .invalidArgument ? .unavailable : .uncertain
                notifyLog.error("The Mac did not confirm pull request alerts.")
            }
            visits[recordID]?.task = nil
            if confirmed(link) != nil { changed?() }
        }
        if withdrawing { changed?() }
    }
}
