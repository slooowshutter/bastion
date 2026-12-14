import BastionKit
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The same first Mac as the Ideas tab. A search result can outlive that pairing.
@MainActor
struct PhoneDrawerSearchIdea {
    let store: IdeasStore
    let owner: PhoneDrawerGroups?
    let version: Int
    let live: @MainActor (PhoneDrawerGroups) -> Bool
    let confirm: @MainActor (PhoneIdea) -> Void

    struct Receipt: Equatable {
        let idea: PhoneIdea
        let recordID: String
        let hostID: String
        let version: Int
    }

    enum State: Equatable {
        case ready, queued, saved
        case failed(String)
    }

    static func offered(_ query: String) -> Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).count > 3
    }

    private var available: Bool {
        guard let owner, owner.hostID?.isEmpty == false, owner.current,
              store.hostReady, version == store.x.hostVersion else { return false }
        return live(owner)
    }

    func state(_ receipt: Receipt?) -> State {
        guard let receipt else {
            return available ? .ready : .failed("Connect to your Mac to save an idea.")
        }
        guard receipt.version == store.x.hostVersion, receipt.recordID == owner?.recordID, receipt.hostID == owner?.hostID
        else { return .failed(XStore.hostChanged.description) }
        let idea = receipt.idea
        if store.isPending(idea.ideaID) {
            if let cause = store.pendingWriteIssue {
                return .failed("Only in memory on this iPhone. The pending file could not be saved. \(cause)")
            }
            if let cause = store.refused[idea.ideaID] { return .failed("Queued on this iPhone. \(cause)") }
            return .queued
        }
        return store.saved.contains(idea) ? .saved : .failed("Couldn’t confirm this save. Check Ideas.")
    }

    func save(_ term: String, query: String, previous: Receipt?) throws -> Receipt {
        guard previous == nil, Self.offered(term), term == query.trimmingCharacters(in: .whitespacesAndNewlines), available
        else { throw XStore.hostChanged }
        return try saveTyped(term, excluding: [])
    }

    /// Search requires a live connection. The rail can also queue a short
    /// note offline, after validating the same pairing on the phone.
    func saveTyped(_ term: String, excluding earlier: Set<String>) throws -> Receipt {
        guard let owner, let hostID = owner.hostID, !hostID.isEmpty, version == store.x.hostVersion
        else { throw XStore.hostChanged }
        guard let idea = PhoneIdea.typed(term, id: BastionID.make(), now: Date()), idea == idea.cutToLimits else {
            throw IdeasError.refused("This idea is too long. Shorten it or add the details in Ideas.")
        }
        // Retyping the same note while its save waits must not enqueue another ID.
        let pending = store.pending.first {
            !earlier.contains($0.ideaID) && $0.source == idea.source && $0.title == idea.title && $0.body == idea.body
                && $0.editedMs == 0 && $0.photos.isEmpty && $0.url.isEmpty
        }
        if pending == nil { store.save(idea) }
        return Receipt(idea: pending ?? idea, recordID: owner.recordID, hostID: hostID, version: version)
    }
}

struct PhoneDrawerSearchIdeaRow: View {
    private typealias D = PhoneTheme.Drawer
    let source: PhoneDrawerSearchIdea
    let term: String
    @Binding var query: String
    @FocusState.Binding var searching: Bool
    let active: @MainActor () -> Bool

    @State private var receipt: PhoneDrawerSearchIdea.Receipt?
    @State private var error: String?
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let state = source.state(receipt)
        let title = "Save “\(term)” as an idea"
        VStack(alignment: .leading, spacing: D.rowInset) {
            Button {
                guard active(), receipt == nil else { return }
                do {
                    receipt = try source.save(term, query: query, previous: receipt)
                    searching = false
                } catch {
                    self.error = String(describing: error)
                }
            } label: {
                HStack(spacing: D.placeGap) {
                    Image(systemName: "plus").accessibilityHidden(true)
                    Text(verbatim: title)
                        .multilineTextAlignment(.leading)
                        .lineLimit(size.isAccessibilitySize ? nil : 2)
                    Spacer(minLength: 0)
                }
                .phoneFont(D.nameSize, .medium)
                .foregroundStyle(PhoneTheme.Color.accent)
                .frame(minHeight: D.placeHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .disabled(!active() || state != .ready || error != nil)
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityIdentifier("drawer.saveIdea")
            if let error { note(error) }
            else if case .failed(let reason) = state { note(reason) }
            else if state == .queued { note("Queued on this iPhone. Waiting for your Mac.") }
        }
        .padding(.horizontal, D.sectionSide)
        .onChange(of: state) {
            guard state == .saved, let receipt, active(), term == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            query = ""
            source.confirm(receipt.idea)
        }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text)
            .phoneFont(D.detailSize)
            .foregroundStyle(PhoneTheme.Color.soft)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("drawer.saveIdea.status")
    }
}

struct PhoneDrawerIdeaToast: View {
    let notices: PhoneIdeaNotices
    let owner: Int
    let undo: PhoneArchiveUndo

    var body: some View {
        if let notice = notices.visible(owner: owner, undo: undo) {
            let text = notice.text
            HStack(spacing: PhoneTheme.Home.gap) {
                Image(systemName: "checkmark.circle").accessibilityHidden(true)
                Text(verbatim: text).lineLimit(2)
            }
            .phoneFont(PhoneTheme.Drawer.nameSize)
            .foregroundStyle(.white)
            .padding(.horizontal, PhoneTheme.Metric.side)
            .frame(minHeight: PhoneTheme.Metric.tap)
            .background(RoundedRectangle(cornerRadius: PhoneTheme.Approval.radius).fill(PhoneTheme.Color.toast))
            .padding(.horizontal, PhoneTheme.Metric.side)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: text))
            .accessibilityIdentifier("drawer.savedIdea")
            .task(id: notice.id) {
                #if os(iOS)
                UIAccessibility.post(notification: .announcement, argument: text)
                #endif
                // The command drawer's confirmation in d5-command.tsx.
                do { try await Task.sleep(for: .milliseconds(2200)) }
                catch is CancellationError { return }
                catch { ideasLog.error("The confirmation could not expire: \(error.localizedDescription)") }
                notices.expire(notice.id)
            }
        }
    }
}
