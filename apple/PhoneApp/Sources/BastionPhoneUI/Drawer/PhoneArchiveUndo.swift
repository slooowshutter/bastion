import BastionKit
import SwiftUI

/// The host stream may announce the archive before its command answers. Hold this
/// one path until the sheet closes so Needs You can return to Dashboard too.
extension PhoneArchiveTarget {
    /// The command reply and the host stream can arrive in either order.
    @MainActor func accepts(_ saved: Self, from source: PhoneArchiveConnection, actions: PhoneArchiveActions) -> Bool {
        guard saved.id == id, saved.hostID == hostID, saved.archivedMs > 0,
            let host = actions.hosts().first(where: { $0.id == id.recordID }),
            let space = host.work.workspaces.first(where: { $0.workspaceID == id.workspaceID }),
            let current = Self(space, on: host), actions.connection(saved)?.id == source.id else { return false }
        switch space.state {
        case .ready, .archiving: return current == self
        case .archived: return current == saved
        default: return false
        }
    }

    func matches(_ route: PhoneLiveRoute?) -> Bool {
        route?.recordID == id.recordID && route?.workspaceID == id.workspaceID
    }

    func returnsHome(tab: PhoneTab, path: [PhoneLiveRoute], needsPath: [PhoneLiveRoute]) -> Bool {
        switch tab {
        case .workspaces: matches(path.first) && needsPath.isEmpty
        case .needsYou: matches(needsPath.first) && path.isEmpty
        case .chief, .ideas: false
        }
    }

    @MainActor static func pruned(_ path: [PhoneLiveRoute], hosts: [PhoneHost], sheet: PhoneRootSheet?) -> [PhoneLiveRoute] {
        if case .archive(let target?) = sheet, target.matches(path.first),
            let host = hosts.first(where: { $0.id == target.id.recordID }), host.record.firstHostID == target.hostID,
            host.work.workspaces.contains(where: {
                $0.workspaceID == target.id.workspaceID && $0.createdMs == target.createdMs && $0.state == .archived
            }) {
            return path
        }
        return PhoneRoot.pruned(path, hosts: hosts)
    }
}

@MainActor @Observable
final class PhoneArchiveUndo {
    struct Offer: Identifiable {
        let id = UUID()
        let target: PhoneArchiveTarget
        // Retain the original connection until the choice expires. Its identity must not be reused.
        let source: PhoneArchiveConnection
        let deadline: ContinuousClock.Instant

        @MainActor func current(_ actions: PhoneArchiveActions) -> Bool {
            guard target.archivedMs > 0,
                let host = actions.hosts().first(where: { $0.id == target.id.recordID }),
                PhoneMachineRow.link(of: host) == .connected, !host.catchingUp,
                let space = host.work.workspaces.first(where: { $0.workspaceID == target.id.workspaceID }),
                space.state == .archived, PhoneArchiveTarget(space, on: host) == target
            else { return false }
            return actions.connection(target)?.id == source.id
        }
    }

    private(set) var offer: Offer?
    private(set) var confirmation: Offer?
    private(set) var restoring: PhoneArchiveTarget?
    var failure: String?
    var active = false {
        didSet { if !active { clear() } }
    }

    func clear() {
        offer = nil
        confirmation = nil
    }

    func show(_ saved: PhoneArchiveTarget, source: PhoneArchiveConnection, now: ContinuousClock.Instant = .now) {
        clear()
        guard active else { return }
        // testing-ui/app/phone/state.tsx clears the last archive after four seconds.
        offer = Offer(target: saved, source: source, deadline: now.advanced(by: .seconds(4)))
    }

    func expire(_ item: Offer, now: ContinuousClock.Instant = .now) {
        if offer?.id == item.id, now >= item.deadline { offer = nil }
    }

    func request(_ item: Offer, actions: PhoneArchiveActions, now: ContinuousClock.Instant = .now) {
        guard active, offer?.id == item.id, restoring == nil else { return }
        offer = nil
        guard now < item.deadline else { return }
        guard item.current(actions) else {
            failure = Self.changed
            return
        }
        confirmation = item
    }

    private static let changed = "The Mac or workspace changed. Check Archived before restoring."

    func restore(_ item: Offer, actions: PhoneArchiveActions) async {
        guard active, confirmation?.id == item.id, restoring == nil else { return }
        confirmation = nil
        guard !Task.isCancelled else { return }
        guard item.current(actions) else {
            failure = Self.changed
            return
        }
        restoring = item.target
        defer { restoring = nil }
        let flow = PhoneArchiveFlow()
        await flow.restore(item.target, actions: actions, connectionID: item.source.id)
        if let message = flow.message { failure = message }
    }
}

struct PhoneArchiveToast: View {
    let name: String
    let available: Bool
    let undo: () -> Void

    var body: some View {
        HStack(spacing: PhoneTheme.Home.gap) {
            Image(systemName: "archivebox")
                .phoneFont(PhoneTheme.Approval.icon)
                .foregroundStyle(.white.opacity(0.7))
                .accessibilityHidden(true)
            Text(verbatim: "Archived \(name)")
                .phoneFont(PhoneTheme.Approval.titleSize)
                .foregroundStyle(.white)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("archive.toast.message")
            Button(action: undo) {
                Text("Undo")
                    .phoneFont(PhoneTheme.Home.rowSize, .semibold)
                    .foregroundStyle(Color(hex: 0xF0A58A))
                    .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                    .fixedSize(horizontal: true, vertical: false)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .disabled(!available)
            .accessibilityHint("Review restoring this workspace on its Mac")
            .accessibilityIdentifier("archive.undo")
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.vertical, PhoneTheme.Approval.detailTop)
        .background(RoundedRectangle(cornerRadius: PhoneTheme.Approval.radius).fill(PhoneTheme.Color.toast))
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.bottom, PhoneTheme.Approval.titleGap)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("archive.toast")
    }
}

/// A sibling of the navigation stacks so a toast can never cover a composer or approval.
struct PhoneArchiveUndoBar: View {
    let undo: PhoneArchiveUndo
    let actions: PhoneArchiveActions
    let openArchived: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let item = undo.offer, undo.active {
                PhoneArchiveToast(name: item.target.name, available: item.current(actions) && undo.restoring == nil) {
                    undo.request(item, actions: actions)
                }
                .task(id: item.id) {
                    do {
                        try await Task.sleep(until: item.deadline, clock: .continuous)
                        undo.expire(item)
                    } catch is CancellationError {
                        // Another archive or an explicit action replaced this one.
                    } catch {
                        undo.failure = error.localizedDescription
                    }
                }
            } else if undo.restoring != nil, undo.active {
                ProgressView("Restoring workspace…").frame(minHeight: PhoneTheme.Metric.tap)
            }
        }
        .alert(
            restoreTitle, isPresented: .constant(undo.confirmation != nil), presenting: undo.confirmation
        ) { item in
            Button("Restore") { Task { await undo.restore(item, actions: actions) } }
            Button("Cancel", role: .cancel) { undo.clear() }
        } message: { item in
            Text(verbatim: "\(item.target.project) · \(item.target.branch)\nChanges return unstaged. Approved setup commands can run again.")
        }
        .alert(
            "Check Archived", isPresented: Binding(get: { undo.active && undo.failure != nil }, set: { if !$0 { undo.failure = nil } }),
            presenting: undo.failure
        ) { _ in
            Button("Open Archived", action: openArchived)
            Button("Cancel", role: .cancel) {}
        } message: { reason in Text(verbatim: reason) }
    }

    private var restoreTitle: String {
        guard let item = undo.confirmation?.target else { return "" }
        return "Restore “\(item.name)” on \(actions.machine(item.id.recordID, named: item.machine))?"
    }
}
