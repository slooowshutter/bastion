import BastionKit
import Foundation
import Observation
import os

// Card A3011 (CONTRACTS-30.md 11.1). What the phone asks a host about Chief:
// `open_chief` when the Chief tab first shows a host with no home, a new
// thread (`create_chat` in Chief's workspace), the owner's decision on a
// held action or a draft (`decide_chief_action`), and the level of a
// workspace (`set_workspace_level`). Each throws a `PhoneCreateError` in the
// host's own words, as the other commands of the phone do.

private let chiefLog = Logger(subsystem: "com.marclamy.bastion", category: "chief")

extension PhoneModel {
    /// The host of `recordID` is older than part 30: it does not know the
    /// command (`IdeasStore.olderHostAnswers`), in words for the owner.
    nonisolated static func olderThanChief(_ host: String) -> String {
        "Bastion on \(PhoneCreateError.hostName(host)) is older than Chief. Update it to talk to Chief from this phone"
    }

    /// The host's words inside a sentence of the app: without their own
    /// last period, which the sentence puts back.
    nonisolated static func clause(_ words: String) -> String {
        let trimmed = words.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix(".") && !trimmed.hasSuffix("..") ? String(trimmed.dropLast()) : trimmed
    }

    /// True when `error` is the answer of a host that does not know the command.
    nonisolated static func isOlderHost(_ error: any Error) -> Bool {
        guard let refused = error as? CommandError else { return false }
        var said = BNError()
        said.code = refused.code
        said.message = refused.message
        return IdeasStore.isOlderHost(said)
    }

    /// The failure of a command of Chief on `recordID`, with the line of an
    /// older host in place of its raw answer.
    func chiefFailure(_ error: any Error, on recordID: String) -> PhoneCreateError {
        let host = hosts.first { $0.id == recordID }?.record.name ?? ""
        if Self.isOlderHost(error) { return PhoneCreateError(message: Self.olderThanChief(host)) }
        return failure(error, on: recordID)
    }

    /// `open_chief` on `recordID`: Chief's project and its workspace, made
    /// when they are not there. The home comes to the lists through the
    /// `host` stream. A host older than part 30 throws `ChiefOlderHost`.
    func openChief(on recordID: String) async throws {
        guard let connection = connection(ofRecord: recordID) else { throw notConnected(recordID) }
        do {
            _ = try await connection.openChief()
        } catch {
            chiefLog.error("open_chief failed: \(String(describing: error), privacy: .public)")
            if Self.isOlderHost(error) { throw ChiefOlderHost() }
            throw failure(error, on: recordID)
        }
    }

    /// "New thread": a chat in Chief's workspace on `recordID`, which is then
    /// watched (on screen). Returns its ID.
    func newThread(on recordID: String) async throws -> String {
        guard let work = hosts.first(where: { $0.id == recordID })?.work, let workspaceID = PhoneRoot.chiefWorkspaceID(of: work) else {
            throw PhoneCreateError(message: "Chief is not open on \(PhoneCreateError.hostName(hosts.first { $0.id == recordID }?.record.name ?? "")) yet")
        }
        try await newChat(inWorkspace: workspaceID, on: recordID)
        guard let chatID = chat?.chatID, chatRecordID == recordID else { throw notConnected(recordID) }
        return chatID
    }

    /// Undo of a held action, or Send or Drop of a draft. `text`, for Send:
    /// the owner's text in place of Chief's; nil sends it as Chief wrote it.
    func decideChiefAction(_ actionID: String, _ decision: BNChiefDecisionKind, text: String?, on recordID: String) async throws {
        guard let connection = connection(ofRecord: recordID) else { throw notConnected(recordID) }
        let action: BNChiefAction
        do {
            action = try await connection.decideChiefAction(actionID, decision, text: text)
        } catch {
            chiefLog.error("decide_chief_action failed: \(String(describing: error), privacy: .public)")
            throw chiefFailure(error, on: recordID)
        }
        // The host ran it, and it failed (5.2 step 4): for the strip, a failure as a refusal is.
        if action.state == .failed {
            throw ChiefActionFailed(
                message: action.problem.isEmpty ? "it failed on \(PhoneCreateError.hostName(hosts.first { $0.id == recordID }?.record.name ?? ""))" : action.problem)
        }
    }

    /// The level of a workspace, which only the owner sets (section 3 rule 2).
    func setLevel(_ level: BNWorkspaceLevel, ofWorkspace workspaceID: String, on recordID: String) async throws {
        guard let connection = connection(ofRecord: recordID) else { throw notConnected(recordID) }
        do {
            _ = try await connection.setWorkspaceLevel(level, of: workspaceID)
        } catch {
            chiefLog.error("set_workspace_level failed: \(String(describing: error), privacy: .public)")
            throw chiefFailure(error, on: recordID)
        }
    }
}

/// `open_chief` reached a host older than part 30.
struct ChiefOlderHost: Error, Equatable, Sendable {}

/// `decide_chief_action` ran the action, and it failed: unlike a refusal,
/// the action is over, and its row leaves a strip of drafts.
struct ChiefActionFailed: Error, Equatable, Sendable {
    var message: String
}

/// Where `open_chief` is on one host.
enum ChiefOpenPhase: Equatable, Sendable {
    /// On its way.
    case opening
    /// The host answered: its home comes with the `host` stream.
    case opened
    /// The host refused it, or did not answer: its words.
    case failed(String)
    /// The host is older than part 30.
    case older
}

/// Sends `open_chief` once to each host that the Chief tab shows with no
/// home, and keeps how it went. "Try again" sends it again.
@MainActor
@Observable
final class PhoneChiefOpener {
    private(set) var phases: [String: ChiefOpenPhase] = [:]

    /// `open_chief` on `recordID`, unless it was sent already.
    func open(_ recordID: String, on model: PhoneModel) {
        guard phases[recordID] == nil else { return }
        phases[recordID] = .opening
        Task {
            do {
                try await model.openChief(on: recordID)
                phases[recordID] = .opened
            } catch is ChiefOlderHost {
                phases[recordID] = .older
            } catch {
                phases[recordID] = .failed(PhoneCreateError.of(error).message)
            }
        }
    }

    /// "Try again" after a failure: the command goes once more.
    func retry(_ recordID: String, on model: PhoneModel) {
        phases[recordID] = nil
        open(recordID, on: model)
    }

    /// Clears stored open phases for hosts that are not currently ready and caught up,
    /// so disconnects, re-pairings, and host upgrades re-probe `open_chief`.
    func sync(readyIDs: Set<String>) {
        for recordID in Array(phases.keys) where !readyIDs.contains(recordID) {
            phases[recordID] = nil
        }
    }
}
