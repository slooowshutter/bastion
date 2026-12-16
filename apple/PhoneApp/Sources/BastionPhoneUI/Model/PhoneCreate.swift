import Foundation
import BastionKit
import os

// The two things the phone makes (owner, 21 Nov 2026, lifting decision D9 of
// CONTRACTS-7.md for these two): a chat in a workspace and a workspace in a
// project. Both are commands any device may send (`create_chat`,
// `create_workspace`; only a move needs an approver, CONTRACTS-8.md 3.2). The
// host makes them and tells every client through its `host` stream, so the
// Mac shows them at once.

private let createLog = Logger(subsystem: "com.marclamy.bastion", category: "create")

/// Why the phone could not make a chat or a workspace, in words for the owner.
struct PhoneCreateError: Error, Equatable, Sendable {
    var message: String

    static let notConnected = notConnected("")

    /// The host `host` (its record's name) is not connected; "your Mac" with no name.
    static func notConnected(_ host: String) -> PhoneCreateError {
        PhoneCreateError(message: "\(hostName(host)) is not connected")
    }

    /// The host's own words for a refusal (`CommandError.message`, written for
    /// people); a lost connection or an answer of another kind gets one line,
    /// which names the host (`host`, its record's name; "your Mac" with none).
    static func of(_ error: any Error, host: String = "") -> PhoneCreateError {
        if let made = error as? PhoneCreateError { return made }
        if let refused = error as? CommandError, !refused.message.isEmpty { return PhoneCreateError(message: refused.message) }
        return PhoneCreateError(message: "\(hostName(host)) did not answer")
    }

    /// The host as a line names it: its record's name. A host can be Linux,
    /// so only a host with no name reads "your Mac".
    static func hostName(_ name: String) -> String { name.isEmpty ? "your Mac" : name }
}

extension PhoneModel {
    /// The record `recordID` is not connected: the error names its host.
    func notConnected(_ recordID: String) -> PhoneCreateError {
        .notConnected(hosts.first { $0.id == recordID }?.record.name ?? "")
    }

    /// `PhoneCreateError.of(error)`, naming the host of the record `recordID`.
    func failure(_ error: any Error, on recordID: String) -> PhoneCreateError {
        .of(error, host: hosts.first { $0.id == recordID }?.record.name ?? "")
    }

    /// "+" of the chat tabs: `create_chat` in `workspaceID` on `recordID`, then
    /// that chat is watched (on screen). Uses an explicit model, then the saved
    /// default, then the workspace's latest agent (CONTRACTS-5.md 18.1).
    /// No history is copied. Throws a `PhoneCreateError`.
    func newChat(inWorkspace workspaceID: String, on recordID: String, choosing choice: NewChatModel? = nil) async throws {
        guard let connection = connection(ofRecord: recordID) else { throw notConnected(recordID) }
        let chats = hosts.first { $0.id == recordID }?.work.chats(ofWorkspace: workspaceID) ?? []
        let selected = choice ?? defaultNewChatModel
        let agent = selected?.agent ?? chats.max { $0.createdMs < $1.createdMs }?.agent ?? ""
        var effort = ""
        if choice == nil, let source = newChatEfforts?.source,
           source.route.recordID.utf8.elementsEqual(recordID.utf8), source.route.workspaceID.utf8.elementsEqual(workspaceID.utf8) {
            effort = defaultNewChatEffort
        }
        do {
            let chat = try await connection.createChat(workspaceID: workspaceID, model: selected?.model ?? "", effort: effort, agent: agent)
            watchChat(chat.chatID, on: recordID)
        } catch {
            createLog.error("create_chat failed: \(String(describing: error), privacy: .public)")
            throw failure(error, on: recordID)
        }
    }

    /// "New workspace": `create_workspace` in `projectID` on `recordID`. The
    /// host names it and sets it up in steps; it is `CREATING` until `READY`.
    /// Returns its ID. Throws a `PhoneCreateError`.
    func newWorkspace(projectID: String, on recordID: String) async throws -> String {
        guard let connection = connection(ofRecord: recordID) else { throw notConnected(recordID) }
        var create = BNCreateWorkspace()
        create.projectID = projectID
        do {
            switch try await connection.run(.createWorkspace(create)).result {
            case .workspace(let workspace)?:
                await waitUntilListed(workspace.workspaceID, on: recordID)
                return workspace.workspaceID
            case .error(let refused)?: throw CommandError(code: refused.code, message: refused.message)
            default: throw PhoneCreateError(message: "your Mac answered with no workspace")
            }
        } catch {
            createLog.error("create_workspace failed: \(String(describing: error), privacy: .public)")
            throw failure(error, on: recordID)
        }
    }

    /// The answer of `create_workspace` may come before the `host` event that
    /// lists the workspace; a screen opened before it would be closed as gone
    /// (`PhoneRoot.pruned`). Waits for the event, for 5 seconds at most.
    // ponytail: a poll every 50 ms; an observation of `hosts` if it ever shows.
    private func waitUntilListed(_ workspaceID: String, on recordID: String) async {
        for _ in 0..<100 {
            if hosts.first(where: { $0.id == recordID })?.work.workspaces.contains(where: { $0.workspaceID == workspaceID }) == true { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
        createLog.notice("the host did not list a new workspace within 5 seconds")
    }
}
