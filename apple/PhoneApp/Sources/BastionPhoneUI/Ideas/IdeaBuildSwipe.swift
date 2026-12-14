import SwiftUI

private typealias C = PhoneTheme.Color
private typealias X = PhoneTheme.X

struct IdeaBuildPresentation: Identifiable {
    let source: BuildItSource
    var target: IdeaBuildTarget?
    var id: String { source.id }
}

/// Bind the gesture to the exact snapshot and place the reader swiped.
struct IdeaBuildTarget: Equatable, Sendable {
    let idea: PhoneIdea
    let version: Int
    private let filter: IdeasFilter
    private let query: String
    private let request: IdeasFilterRequest

    init?(_ row: IdeaRow, values: IdeasValues, filter: IdeasFilter, query: String) {
        guard let idea = row.buildIdea, !idea.id.isEmpty, idea.id == row.id, !row.pending,
            let version = values.ideaBuildVersion, values.note == nil, !values.hostMuted, !values.stale, !values.asksOlderHost,
            !values.postFilter.isOn, filter != .x, row.matches(query.trimmingCharacters(in: .whitespacesAndNewlines)),
            BuildItSheet.canStart(values.build, project: values.build.project, agent: values.build.agent) else { return nil }
        self.idea = idea
        self.version = version
        self.filter = filter
        self.query = query
        self.request = values.filterRequest
    }

    var source: BuildItSource { .idea(id: idea.id, title: idea.title) }

    func matches(_ filter: IdeasFilter, query: String, request: IdeasFilterRequest) -> Bool {
        self.filter == filter && self.query == query && self.request == request
    }
}

/// Even a full swipe only reveals the button. The sheet owns confirmation.
struct IdeaBuildDrag {
    private(set) var offset: CGFloat = 0
    private(set) var start: CGFloat?
    private var invalidated = false

    mutating func move(_ distance: CGFloat, build: Bool = true, delete: Bool = false) {
        guard !invalidated else { return }
        if start == nil { start = offset }
        offset = min(build ? X.swipeButton : 0, max(delete ? -X.swipeButton : 0, (start ?? 0) + distance))
    }

    /// Keep the original finger down until lift, even if a different idea now occupies this row.
    mutating func invalidate() {
        invalidated = start != nil
        offset = 0
    }

    func reveals(speed: CGFloat) -> Bool {
        let projected = offset + speed * X.swipeFlick
        return !invalidated && start != nil && offset != 0
            && (offset < 0 ? -projected : projected) > X.swipeButton / 2
    }

    mutating func settle(_ open: Bool) {
        start = nil
        offset = open && !invalidated ? (offset < 0 ? -X.swipeButton : X.swipeButton) : 0
        invalidated = false
    }
}

struct IdeaBuildSwipe<Face: View>: View {
    let target: IdeaBuildTarget?
    let removal: PhoneIdeaDelete.Action?
    let first: Bool
    let last: Bool
    let inset: CGFloat
    @Binding var open: String?
    var build: @MainActor () -> Void
    @ViewBuilder var face: Face

    @State private var drag = IdeaBuildDrag()
    private struct Selection: Equatable {
        let build: IdeaBuildTarget?
        let remove: PhoneIdeaDelete.Target?
        var id: String { "idea." + (build?.idea.id ?? remove?.saved.id ?? "") }
    }
    private var selection: Selection { Selection(build: target, remove: removal?.target) }
    @State private var owner: Selection?
    @Environment(\.phoneDrawerHold) private var holdDrawer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shape: UnevenRoundedRectangle {
        let radius = PhoneTheme.Metric.cardRadius
        return UnevenRoundedRectangle(
            topLeadingRadius: first ? radius : 0, bottomLeadingRadius: last ? radius : 0,
            bottomTrailingRadius: last ? radius : 0, topTrailingRadius: first ? radius : 0, style: .continuous)
    }

    var body: some View {
        face
            .accessibilityActions {
                if target != nil { Button("Build it", action: build) }
                if let removal { Button("Delete…", role: .destructive, action: removal.ask) }
            }
            .offset(x: drag.offset)
            .overlay {
                if drag.offset != 0 {
                    Color.clear.contentShape(Rectangle()).offset(x: drag.offset).onTapGesture { settle(false) }
                }
            }
            .background(alignment: .leading) {
                if drag.offset > 0 { button(deleting: false) }
            }
            .background(alignment: .trailing) {
                if drag.offset < 0 { button(deleting: true) }
            }
            .clipShape(shape)
            .modifier(XSwipeGesture(changed: dragged, ended: lifted, cancelled: { settle(false) }))
            .onChange(of: open) { _, now in
                if owner != nil, now != owner?.id { invalidate() }
            }
            .onChange(of: selection) { _, _ in invalidate() }
            .onDisappear { settle(false) }
            .overlay(alignment: .top) {
                if !first { PhoneHairline().padding(.leading, PhoneTheme.Metric.cardInside + inset) }
            }
            .padding(.horizontal, PhoneTheme.Metric.side)
    }

    private func button(deleting: Bool) -> some View {
        Button {
            guard owner == selection, open == selection.id, drag.start == nil, deleting == (drag.offset < 0) else { return }
            settle(false)
            if deleting { removal?.ask() } else { build() }
        } label: {
            VStack(spacing: X.swipeLabelGap) {
                Image(systemName: deleting ? "trash" : "hammer").phoneFont(X.swipeIcon, .semibold)
                Text(deleting ? "Delete…" : "Build it").phoneFont(X.swipeSize, .semibold).lineLimit(1)
            }
            .foregroundStyle(C.bg)
            .frame(width: X.swipeButton)
            .frame(maxHeight: .infinity)
            .background(deleting ? C.del : C.accent)
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(deleting ? "Delete idea…" : "Build it")
        .accessibilityIdentifier((deleting ? "idea.delete." : "idea.build.") + (target?.idea.id ?? removal?.target.saved.id ?? ""))
    }

    private func dragged(_ distance: CGFloat) {
        if drag.start == nil {
            holdDrawer?(true)
            owner = selection
            open = selection.id
        }
        drag.move(distance, build: target != nil, delete: removal != nil)
    }

    private func lifted(_ distance: CGFloat, _ speed: CGFloat) {
        settle(owner == selection && open == selection.id && drag.reveals(speed: speed))
    }

    private func invalidate() {
        if drag.start == nil { settle(false) } else { drag.invalidate() }
    }

    private func settle(_ reveal: Bool) {
        guard let owner else { return }
        if drag.start != nil {
            // Let the drawer finish processing the same lift before enabling it.
            Task { @MainActor in holdDrawer?(false) }
        }
        withAnimation(reduceMotion ? nil : .spring) { drag.settle(reveal) }
        if !reveal {
            if open == owner.id { open = nil }
            self.owner = nil
        }
    }
}
