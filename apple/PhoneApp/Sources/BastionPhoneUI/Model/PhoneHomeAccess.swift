import BastionKit
import Foundation
import Observation
import os

/// A first connection belongs to Home. An explicit link or recovery always owns its own screen.
@MainActor @Observable
final class PhoneHomeAccess {
    private static let requestKey = "phone.homeRequest"
    private static let log = Logger(subsystem: "com.marclamy.bastion", category: "homeAccess")
    private let defaults: UserDefaults
    private let issuer: PhoneHomeIssuer?
    private(set) var status = PhoneHomeStatus.connecting

    init(issuer: PhoneHomeIssuer? = .configured, defaults: UserDefaults = .standard) {
        self.issuer = issuer
        self.defaults = defaults
    }

    struct Attempt: Equatable {
        let retry: Int
        let state: PairingState?
    }

    func attempt(_ model: PhoneModel, flow: PairingFlow, active: Bool) -> Attempt? {
        guard active, !flow.isOpen, model.hosts.isEmpty else { return nil }
        return Attempt(retry: model.homeRetry, state: PhoneRoot.pairingState(of: model))
    }

    func ownsRequest(_ model: PhoneModel) -> Bool {
        guard let request = model.pairingRequest, !request.pairAgain else { return false }
        return defaults.string(forKey: Self.requestKey) == request.deviceID
    }

    func follow(_ progress: PairingProgress?, model: PhoneModel, flow: PairingFlow) {
        guard let progress else { return }
        guard ownsRequest(model) else {
            flow.follow(progress)
            return
        }
        switch progress.state {
        case .paired:
            flow.follow(progress)
            defaults.removeObject(forKey: Self.requestKey)
        case .row(let row):
            switch row {
            case .noTailnet: status = .offline
            case .unreachable, .lastRoundUnanswered: status = .unreachable
            case .secureStorage: status = .storage
            case .notTheMac: status = .unverified
            default: status = .refused
            }
        case .canceled: status = .unavailable
        case .otherHost: flow.follow(progress)
        default: status = .connecting
        }
    }

    func connection(_ model: PhoneModel, flow: PairingFlow) -> PhoneHomeConnection? {
        if model.hosts.isEmpty {
            var card = PhoneHomeConnection(status: status, retry: {
                if case .row(let row) = model.pairingState, row.keeps {
                    model.tryAgainPairing()
                } else {
                    model.endPairing()
                    model.homeRetry += 1
                }
            })
            if model.pairingRequest == nil { card.manual = { flow.openManualSetup() } }
            return card
        }
        guard let issue = PhoneHomeStatus.saved(model.hosts) else { return nil }
        return PhoneHomeConnection(status: issue, retry: {
            for host in model.hosts where host.row == .noTailnet || host.row == .unreachable || host.row == .forbidden {
                model.start(recordID: host.id)
            }
        })
    }

    private func eligible(_ model: PhoneModel, _ flow: PairingFlow) throws -> Bool {
        guard !Task.isCancelled, !flow.isOpen, model.hosts.isEmpty, model.pairingRequest == nil,
              let folder = model.firstLaunchFolder else { return false }
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.url.path)
        return !files.contains("hosts.json") && !files.contains("pairing.json") && !files.contains("pairing.json.broken")
    }

    func connect(_ model: PhoneModel, flow: PairingFlow) async {
        guard !Task.isCancelled, !flow.isOpen, model.hosts.isEmpty else { return }
        guard model.hasTailnet() else { status = .offline; return }
        guard let issuer else { status = .unavailable; return }
        do {
            if let request = model.pairingRequest {
                guard ownsRequest(model) else { return }
                switch model.pairingState {
                case .waiting:
                    status = .connecting
                    try await issuer.confirm(request.host, request.deviceID)
                case .row(.noTailnet):
                    model.tryAgainPairing()
                default: break
                }
                return
            }
            guard try eligible(model, flow) else { status = .unavailable; return }
            status = .connecting
            let link = try await issuer.invite()
            guard try eligible(model, flow) else { return }
            guard model.hasTailnet() else { status = .offline; return }
            // Save the request and its owner before the first dial. A relaunch takes up the same key.
            let request = try PairingSession.makeRequest(
                code: link.code, phoneName: "iPhone", shownName: link.name, host: link.host, port: link.port,
                pairAgainRecordID: nil, keys: model.keys, file: model.pairingFile, now: Date())
            defaults.set(request.deviceID, forKey: Self.requestKey)
            model.takeUpPairing()
        } catch {
            guard !Task.isCancelled, !flow.isOpen, model.hosts.isEmpty else { return }
            // Never print a URL, a link, or a request body.
            let cause = error as NSError
            Self.log.error("Home connection failed (\(cause.domain, privacy: .public) \(cause.code))")
            if let failure = error as? PhoneHomeIssuer.Failure {
                status = failure == .refused ? .refused : .unverified
            } else if let network = error as? URLError {
                status = network.code == .serverCertificateUntrusted ? .unverified : .unreachable
            } else {
                status = .storage
            }
        }
    }
}
