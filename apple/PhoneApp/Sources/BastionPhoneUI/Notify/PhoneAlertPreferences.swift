import BastionKit
import Foundation
import Observation
import os

/// This lives with the notifier, not the settings sheet. A reply is useful
/// only on the same connection that supplied the displayed selection.
@MainActor @Observable
final class PhoneAlertPreferences {
    struct Selection: Equatable {
        let link: PhoneMachineLink.ID
        let settings: BNPhoneAlerts
        fileprivate let generation: Int
        private let id = UUID()

        fileprivate init(link: PhoneMachineLink.ID, settings: BNPhoneAlerts, generation: Int) {
            self.link = link
            self.settings = settings
            self.generation = generation
        }

        func enabled(_ kind: ChatNotification.Kind) -> Bool { Saved(settings).allows(kind) }
    }

    enum State: Equatable {
        case idle, loading, confirmed(Selection), updating(Selection), uncertain, unavailable
    }

    struct Pair: Hashable {
        let host: String
        let device: String

        init?(_ record: HostRecord) {
            guard let host = record.firstHostID, BastionID.isValid(host), BastionID.isValid(record.deviceID) else { return nil }
            self.host = host
            device = record.deviceID
        }

        var key: String { "agentAlerts.\(host).\(device)" }
        var reviewKey: String { "reviewAlerts.\(host).\(device)" }
    }

    private struct Saved: Codable, Equatable {
        let revision: String
        let muteNeedsYou: Bool
        let muteFinished: Bool
        let muteFailed: Bool

        init(_ value: BNPhoneAlerts) {
            revision = value.revision
            muteNeedsYou = value.muteNeedsYou
            muteFinished = value.muteFinished
            muteFailed = value.muteFailed
        }

        func allows(_ kind: ChatNotification.Kind) -> Bool {
            switch kind {
            case .needsYou: !muteNeedsYou
            case .finished: !muteFinished
            case .failed: !muteFailed
            }
        }
    }

    private struct Visit {
        let link: PhoneMachineLink.ID
        let pair: Pair
        let id = UUID()
        var state: State
        var sent = false
        var task: Task<Void, Never>?
    }

    private var visits: [String: Visit] = [:]
    @ObservationIgnored private let model: PhoneModel
    @ObservationIgnored private var saved: [Pair: Saved] = [:]
    @ObservationIgnored private var uncertain: Set<Pair> = []
    @ObservationIgnored private var changing: [Pair: ChatNotification.Kind] = [:]
    @ObservationIgnored var changed: (@MainActor () -> Void)?

    let reviews: PhoneReviewAlertPreferences

    init(model: PhoneModel) {
        self.model = model
        reviews = PhoneReviewAlertPreferences(model: model)
    }

    static func live(_ recordID: String, on model: PhoneModel) -> PhoneMachineLink? {
        guard let connection = model.connection(ofRecord: recordID),
              let link = PhoneMachineLink(recordID, hosts: model.hosts, connection: connection,
                                          generation: model.modelListsConnection[recordID, default: 0]),
              link.id.epoch != nil, Pair(link.host.record) != nil else { return nil }
        return link
    }

    private func live(_ recordID: String) -> PhoneMachineLink? { Self.live(recordID, on: model) }

    func target(_ recordID: String) -> PhoneMachineLink.ID? { live(recordID)?.id }

    func state(_ link: PhoneMachineLink.ID) -> State {
        let recordID = link.source.recordID
        guard target(recordID) == link else { return .uncertain }
        guard let visit = visits[recordID], visit.link == link else { return .idle }
        return visit.state
    }

    func refresh(_ link: PhoneMachineLink.ID) {
        switch state(link) {
        case .loading, .updating: return
        default: start(link)
        }
    }

    func change(_ kind: ChatNotification.Kind, enabled: Bool, from selection: Selection) {
        guard state(selection.link) == .confirmed(selection), enabled != selection.enabled(kind),
              let live = live(selection.link.source.recordID), live.id == selection.link,
              let pair = Pair(live.host.record) else { return }
        var update = BNChangePhoneAlerts()
        update.expectedRevision = selection.settings.revision
        update.muteNeedsYou = kind == .needsYou ? !enabled : selection.settings.muteNeedsYou
        update.muteFinished = kind == .finished ? !enabled : selection.settings.muteFinished
        update.muteFailed = kind == .failed ? !enabled : selection.settings.muteFailed
        changing[pair] = kind
        start(selection.link, state: .updating(selection), update: update)
        changed?()
    }

    func allows(_ kind: ChatNotification.Kind, for pair: Pair) -> Bool {
        !uncertain.contains(pair) && changing[pair] != kind && (saved[pair]?.allows(kind) ?? true)
    }

    private func retire(_ recordID: String) {
        guard let old = visits.removeValue(forKey: recordID) else { return }
        old.task?.cancel()
        // Until dispatch we know this change never reached the old pairing.
        if case .updating = old.state, !old.sent { changing[old.pair] = nil }
    }

    /// The model's existing notification hook is also called for disconnects
    /// and replacements. A saved record is never enough to enable a switch.
    func follow() {
        reviews.follow()
        for (recordID, visit) in visits where target(recordID) != visit.link {
            retire(recordID)
        }
        for host in model.hosts where visits[host.id] == nil {
            guard let pair = Pair(host.record), let link = target(host.id) else { continue }
            if saved[pair] == nil, let cached = model.modelPreferences?.object(forKey: pair.key) {
                do {
                    guard let data = cached as? Data else { throw CocoaError(.coderReadCorrupt) }
                    let value = try JSONDecoder().decode(Saved.self, from: data)
                    guard BastionID.isValid(value.revision) || value == Saved(BNPhoneAlerts()) else {
                        throw CocoaError(.coderReadCorrupt)
                    }
                    saved[pair] = value
                } catch {
                    notifyLog.error("Invalid local agent alert preferences. Checking with the paired Mac.")
                    uncertain.insert(pair)
                }
            }
            // No passive requests to a Mac whose owner has never opened alert
            // settings. On a new connection reconcile even a clean cache, as
            // the app may have exited before a previous save was confirmed.
            if saved[pair] != nil || uncertain.contains(pair) {
                uncertain.insert(pair)
                start(link)
            }
        }
    }

    private func start(_ link: PhoneMachineLink.ID, state: State = .loading, update: BNChangePhoneAlerts? = nil) {
        let recordID = link.source.recordID
        guard let live = live(recordID), live.id == link, let pair = Pair(live.host.record) else { return }
        retire(recordID)
        let visit = Visit(link: link, pair: pair, state: state)
        visits[recordID] = visit
        visits[recordID]?.task = Task { [weak self, connection = live.connection] in
            guard let self else { return }
            @MainActor func current() -> Bool {
                !Task.isCancelled && self.visits[recordID]?.id == visit.id && self.target(recordID) == link
            }
            guard current() else { return }
            let source = link.source
            // The UI's generation counts reconnects across replacement
            // connections. The command generation belongs to one connection.
            // Never recapture it for a write or for its confirming read.
            let generation: Int?
            if case .updating(let selection) = state {
                generation = selection.generation
            } else {
                generation = await connection.chatActionGeneration
            }
            guard current() else { return }
            var done = false
            if let update, let generation {
                visits[recordID]?.sent = true
                do {
                    try await connection.changePhoneAlerts(update, generation: generation, expectedHostID: source.hostID)
                    done = true
                } catch {
                    guard current() else { return }
                    notifyLog.error("Unconfirmed change of agent alerts. Reading the Mac’s current preferences.")
                    uncertain.insert(pair)
                    changed?()
                }
            }
            guard current() else { return }
            do {
                guard let generation else { throw ConnectionError.stopped }
                let actual = try await connection.phoneAlerts(generation: generation, expectedHostID: source.hostID)
                guard current() else { return }
                let verified = Saved(actual)
                // Empty is valid only for a never-saved record. A given
                // revision cannot stand for two different sets of choices.
                if done && actual.revision.isEmpty && update?.expectedRevision.isEmpty == false ||
                    (saved[pair]?.revision == actual.revision && saved[pair] != verified) {
                    throw CommandError(code: .internal, message: "Invalid alert settings revision.")
                }
                saved[pair] = verified
                uncertain.remove(pair)
                changing[pair] = nil
                if let defaults = model.modelPreferences {
                    do {
                        defaults.set(try JSONEncoder().encode(verified), forKey: pair.key)
                    } catch {
                        notifyLog.error("Couldn’t encode confirmed agent alert settings.")
                    }
                }
                let matches = update.map {
                    done && !actual.revision.isEmpty && actual.revision != $0.expectedRevision && actual.muteNeedsYou == $0.muteNeedsYou &&
                    actual.muteFinished == $0.muteFinished && actual.muteFailed == $0.muteFailed
                } ?? true
                visits[recordID]?.state = matches ? .confirmed(Selection(link: link, settings: actual, generation: generation)) : .uncertain
            } catch {
                guard current() else { return }
                if (error as? CommandError)?.code == .invalidArgument {
                    visits[recordID]?.state = .unavailable
                    saved[pair] = nil
                    changing[pair] = nil
                    uncertain.remove(pair)
                } else {
                    visits[recordID]?.state = .uncertain
                    // Keep the last confirmed choices on a failed refresh. An
                    // unresolved write still blocks that one kind until read.
                    if saved[pair] != nil { uncertain.remove(pair) }
                    notifyLog.error("The Mac’s alert settings could not be confirmed.")
                }
            }
            visits[recordID]?.task = nil
            changed?()
        }
    }
}
