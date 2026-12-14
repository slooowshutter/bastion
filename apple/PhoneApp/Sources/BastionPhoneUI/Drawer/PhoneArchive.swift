import BastionKit
import Foundation
import Observation
import os

/// Keep the identity seen in the menu, including which archive a restore is for.
struct PhoneArchiveTarget: Hashable, Identifiable, Sendable {
    let id: PhoneGitKey
    let hostID: String?
    let machine: String
    let projectID: String
    let project: String
    let name: String
    let branch: String
    let createdMs: UInt64
    private(set) var archivedMs: UInt64

    init?(_ workspace: BNWorkspace, on host: PhoneHost) {
        guard !workspace.workspaceID.isEmpty, !host.work.isChiefWorkspace(workspace.workspaceID),
            let project = host.work.projects.first(where: { $0.projectID == workspace.projectID }),
            project.kind == .git, !project.chief
        else { return nil }
        id = PhoneGitKey(recordID: host.id, workspaceID: workspace.workspaceID)
        hostID = host.record.firstHostID
        machine = host.record.name
        projectID = workspace.projectID
        self.project = project.name
        name = workspace.label
        branch = workspace.branch
        createdMs = workspace.createdMs
        archivedMs = workspace.archivedMs
    }

    static func archived(on host: PhoneHost) -> [Self] {
        host.work.workspaces.filter { $0.state == .archived || $0.state == .restoring }
            .compactMap { Self($0, on: host) }
            .sorted { ($0.archivedMs, $0.id.workspaceID) > ($1.archivedMs, $1.id.workspaceID) }
    }

    /// Archived workspaces stop receiving Git updates. Keep only the reference
    /// in this Mac's last reported progress, when it still has one.
    func subtitle(on host: PhoneHost, now: Date) -> String? {
        guard host.id == id.recordID, host.record.firstHostID == hostID else { return nil }
        var parts: [String] = []
        if let progress = host.work.progress[id.workspaceID], progress.workspaceID == id.workspaceID,
            let number = PhoneShip.reference(in: progress) {
            parts.append("PR #\(number)")
        }
        if let age = archiveAge(now) { parts.append(age) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    func archiveAge(_ now: Date) -> String? {
        let seconds = now.timeIntervalSince1970 - Double(archivedMs) / 1000
        guard archivedMs > 0, seconds >= 0, seconds < Double(Int.max) else { return nil }
        let age = PhoneFormat.age(seconds: Int(seconds))
        return age == "now" ? "Just archived" : "\(age) ago"
    }

    var restoreMessage: String {
        "\(project) · \(branch)\nChanges return unstaged. Approved setup commands can run again."
    }

    func confirmed(_ reply: BNWorkspace, state: BNWorkspaceState) throws -> Self {
        guard reply.workspaceID == id.workspaceID, reply.projectID == projectID, reply.createdMs == createdMs,
            reply.branch == branch, reply.label == name, reply.state == state
        else { throw PhoneCreateError(message: "The Mac did not confirm the requested workspace. Check Archived on the Mac.") }
        var target = self
        target.archivedMs = reply.archivedMs
        return target
    }
}

struct PhoneArchiveConnection {
    let id: ObjectIdentifier
    let preview: @Sendable () async throws -> BNArchivePreview
    let archive: @Sendable ([ChosenEntry]) async throws -> BNWorkspace
    let restore: @Sendable () async throws -> BNWorkspace
}

@MainActor
struct PhoneArchiveActions {
    var hostNow: (String) -> Date = { _ in Date() }
    let hosts: () -> [PhoneHost]
    let connection: (PhoneArchiveTarget) -> PhoneArchiveConnection?

    static func live(_ model: PhoneModel) -> Self {
        Self(hostNow: { model.hostNow(of: $0) }, hosts: { model.hosts }) { target in
            guard let connection = model.connection(ofRecord: target.id.recordID) else { return nil }
            let id = target.id.workspaceID
            return PhoneArchiveConnection(
                id: ObjectIdentifier(connection),
                preview: { try await connection.previewArchive(workspaceID: id) },
                archive: { try await connection.archiveWorkspace(workspaceID: id, choices: $0) },
                restore: { try await connection.restoreWorkspace(workspaceID: id) })
        }
    }

    func machine(_ recordID: String, named name: String) -> String {
        let peers = hosts().filter { $0.record.name == name }
        guard peers.count > 1, let index = peers.firstIndex(where: { $0.id == recordID }) else { return name }
        let addresses = peers.map { PairingAddress.text(of: $0.record.endpoint) }
        let address = addresses[index]
        if !address.isEmpty, addresses.firstIndex(of: address) == addresses.lastIndex(of: address) {
            return "\(name) (\(address))"
        }
        return "\(name) (\(index + 1))"
    }

    func current(_ target: PhoneArchiveTarget, restoring: Bool = false) throws -> PhoneArchiveConnection {
        guard let host = hosts().first(where: { $0.id == target.id.recordID }), host.record.firstHostID == target.hostID,
            let workspace = host.work.workspaces.first(where: { $0.workspaceID == target.id.workspaceID }),
            PhoneArchiveTarget(workspace, on: host) == target
        else { throw PhoneCreateError(message: "The workspace changed or moved. Open it again from the drawer.") }
        guard PhoneMachineRow.link(of: host) == .connected, !host.catchingUp, let connection = connection(target) else {
            throw PhoneCreateError(message: "Wait for \(target.machine) to connect and finish syncing.")
        }
        if restoring {
            guard workspace.state == .archived || (workspace.state == .restoring && !workspace.error.message.isEmpty) else {
                throw PhoneCreateError(message: "This workspace is no longer waiting to be restored.")
            }
        } else if workspace.state != .ready {
            throw PhoneCreateError(message: "This workspace is no longer ready to archive.")
        }
        return connection
    }
}

struct PhoneArchiveReview: Equatable, Sendable {
    let revision = UUID()
    let target: PhoneArchiveTarget
    let connectionID: ObjectIdentifier
    let preview: BNArchivePreview
    private(set) var plan: ArchivePlan

    init(_ preview: BNArchivePreview, target: PhoneArchiveTarget, connectionID: ObjectIdentifier) throws {
        let unsafe = PhoneCreateError(message: "This preview can’t be shown safely on iPhone. Finish on your Mac.")
        for ids in [preview.runningChats, preview.liveTerminals] {
            guard Set(ids).count == ids.count, !ids.contains(where: \.isEmpty) else { throw unsafe }
        }
        var seen = Set<String>()
        for (index, file) in preview.lost.enumerated() {
            guard seen.insert(file.path).inserted, file.bytes <= UInt64(Int64.max) else { throw unsafe }
            if file.path == ArchivePlan.restPath {
                guard file.count > 0, index == preview.lost.count - 1 else { throw unsafe }
                continue
            }
            switch file.why {
            case .tooLarge, .ignored, .changedCopy, .nestedRepo, .changedBytes: break
            default: throw unsafe
            }
            let path = file.path.hasSuffix("/") ? String(file.path.dropLast()) : file.path
            guard file.count == 0, PhoneChangesSource.valid(path),
                !path.unicodeScalars.contains(where: { $0.properties.generalCategory == .format })
            else { throw unsafe }
        }
        self.target = target
        self.connectionID = connectionID
        self.preview = preview
        plan = ArchivePlan(entries: preview.lost.map(LostEntry.init))
    }

    /// A shared folder moves as a whole. Never offer to move a folder
    /// that might contain one of the unnamed entries.
    func canMove(_ path: String) -> Bool {
        plan.entries.last?.path != ArchivePlan.restPath && plan.allowed(for: path).contains(.moveToShared)
    }

    mutating func choose(_ choice: LostChoice, for path: String) {
        guard choice == .keep || (choice == .moveToShared && canMove(path)) else { return }
        plan.choose(choice, for: path)
    }

    func matches(_ next: BNArchivePreview) -> Bool {
        preview == next && zip(preview.lost, next.lost).allSatisfy { $0.path.utf8.elementsEqual($1.path.utf8) }
    }
}

@MainActor @Observable
final class PhoneArchiveFlow {
    enum Step: Equatable {
        case idle, reading, review(PhoneArchiveReview), checking, archiving
        case archived(PhoneArchiveTarget), restoring(PhoneArchiveTarget), restored(PhoneArchiveTarget), cancelled
    }

    private(set) var step = Step.idle
    private(set) var message: String?
    private static let log = Logger(subsystem: "com.marclamy.bastion", category: "phone-archive")

    var busy: Bool {
        switch step {
        case .archiving, .restoring: true
        default: false
        }
    }

    func cancel() {
        switch step {
        case .archiving, .restoring: return
        default: step = .cancelled
        }
    }

    func choose(_ choice: LostChoice, for path: String) {
        guard case .review(var review) = step else { return }
        review.choose(choice, for: path)
        step = .review(review)
    }

    func preview(_ target: PhoneArchiveTarget, actions: PhoneArchiveActions) async {
        guard step == .idle, !Task.isCancelled else { return }
        message = nil
        step = .reading
        do {
            let source = try actions.current(target)
            let preview = try await source.preview()
            guard step == .reading, !Task.isCancelled else { return }
            try checkConnection(source.id, target, actions)
            step = .review(try PhoneArchiveReview(preview, target: target, connectionID: source.id))
        } catch {
            guard step == .reading else { return }
            failed(error, on: target)
        }
    }

    func confirm(
        _ review: PhoneArchiveReview, actions: PhoneArchiveActions,
        completed: (@MainActor (PhoneArchiveTarget, PhoneArchiveConnection) -> Void)? = nil
    ) async {
        guard step == .review(review), !Task.isCancelled else { return }
        let target = review.target
        message = nil
        step = .checking
        do {
            let source = try actions.current(target)
            guard source.id == review.connectionID else { throw Self.connectionChanged }
            let latest = try await source.preview()
            try Task.checkCancellation()
            guard step == .checking else { return }
            try checkConnection(source.id, target, actions)
            guard review.matches(latest) else {
                step = .review(try PhoneArchiveReview(latest, target: target, connectionID: source.id))
                message = "The preview changed. Check the new list before confirming again."
                return
            }
            step = .archiving
            let reply = try await source.archive(review.plan.choices)
            let saved = try target.confirmed(reply, state: .archived)
            step = .archived(saved)
            completed?(saved, source)
        } catch {
            guard step != .cancelled else { return }
            failed(error, on: target)
            if let refusal = error as? CommandError, refusal.message == "files changed since the preview" {
                await preview(target, actions: actions)
                message = "Files changed since the preview. " + (message ?? "Review the new list.")
            }
        }
    }

    func restore(_ target: PhoneArchiveTarget, actions: PhoneArchiveActions, connectionID: ObjectIdentifier? = nil,
                 checked: (@MainActor () async throws -> BNWorkspace)? = nil) async {
        switch step {
        case .idle: break
        case .archived(let last) where last == target: break
        case .restored(let last) where last != target: break
        default: return
        }
        guard !Task.isCancelled else { return }
        let previous = step
        message = nil
        step = .restoring(target)
        do {
            let source = try actions.current(target, restoring: true)
            if let connectionID, source.id != connectionID {
                throw PhoneCreateError(message: "The connection changed. Check Archived before restoring.")
            }
            let reply: BNWorkspace
            if let checked { reply = try await checked() }
            else { reply = try await source.restore() }
            _ = try target.confirmed(reply, state: .ready)
            step = .restored(target)
        } catch {
            failed(error, on: target)
            step = previous
        }
    }

    private static let connectionChanged = PhoneCreateError(message: "The connection changed. Read the preview again.")

    private func checkConnection(_ id: ObjectIdentifier, _ target: PhoneArchiveTarget, _ actions: PhoneArchiveActions) throws {
        guard try actions.current(target).id == id else { throw Self.connectionChanged }
    }

    private func failed(_ error: any Error, on target: PhoneArchiveTarget) {
        Self.log.error("Workspace archive or restore failed: \(String(describing: error), privacy: .private)")
        message = PhoneCreateError.of(error, host: target.machine).message
        step = .idle
    }
}
