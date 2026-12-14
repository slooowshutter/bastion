import AppKit
import BastionKit

/// The stream is authoritative. A restore is an upsert, an optional reorder,
/// then one move per original member as specified by CONTRACTS-2 §6.8.
struct SidebarGroupUndo {
    let host: String
    let connection: Connection
    let generation: Int
    let group: BNWorkspaceGroup
    let order: [String]
    private let others: [BNWorkspaceGroup]
    let members: [BNWorkspace]

    init?(removing id: String, on host: String, work: WorkState, connection: Connection, generation: Int) {
        let groups = work.workspaceGroups
        let order = groups.map(\.groupID)
        guard !host.isEmpty, BastionID.isValid(id), Set(order).count == order.count,
              let group = groups.first(where: { $0.groupID == id }) else { return nil }
        self.host = host
        self.connection = connection
        self.generation = generation
        self.group = group
        self.order = order
        others = groups.filter { $0.groupID != id }
        members = work.workspaces.filter { $0.groupID == id }
        guard Set(members.map(\.workspaceID)).count == members.count else { return nil }
    }

    /// The reply may lead or follow the stream. Never infer a removal from
    /// individual workspace updates while the old group is still present.
    func ready(_ state: WorkState) -> Bool {
        guard state.workspaceGroups == others, !state.workspaces.contains(where: { $0.groupID == group.groupID }) else { return false }
        let rows = Dictionary(grouping: state.workspaces, by: \.workspaceID)
        return members.allSatisfy {
            guard let matches = rows[$0.workspaceID], matches.count == 1, let row = matches.first else { return false }
            return matchesIdentity($0, row) && row.groupID.isEmpty
        }
    }

    private func matchesIdentity(_ original: BNWorkspace, _ now: BNWorkspace) -> Bool {
        original.workspaceID == now.workspaceID && original.projectID == now.projectID
            && original.createdMs == now.createdMs && original.state == now.state
    }

    private func unchanged(_ current: [BNWorkspaceGroup], created: BNWorkspaceGroup, reordered: Bool) -> Bool {
        // A single reorder can be several upserts on the stream. Positions
        // change one at a time. Names, looks and creation times must not.
        if current == others { return true }
        guard current.count == order.count else { return false }
        let all = others + [created]
        guard reordered || current == all else { return false }
        let expected = Dictionary(uniqueKeysWithValues: all.map { ($0.groupID, $0) })
        let places = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, UInt32($0.offset)) })
        guard Set(current.map(\.groupID)).count == current.count else { return false }
        return current.allSatisfy { g in
            guard var original = expected[g.groupID] else { return false }
            if reordered, g.position == places[g.groupID] { original.position = g.position }
            return original == g
        }
    }

    @MainActor
    func restore(current: () -> WorkState?) async throws {
        let changed = CommandError(code: .failedPrecondition, message: "Groups or workspaces changed. Review My groups.")
        let invalid = CommandError(code: .internal, message: "The host sent an unexpected reply. Review My groups.")
        guard let before = current(), ready(before) else { throw changed }
        var insert = BNUpsertWorkspaceGroup()
        insert.group = group
        let made = try await connection.runWorkspaceGroup(.upsertWorkspaceGroup(insert), generation: generation)
        guard case .workspaceGroup(let created) = made, created.groupID == group.groupID, created.name == group.name,
              created.glyph == group.glyph, created.color == group.color else { throw invalid }

        let reorder = order.last != group.groupID
        var sawNewGroup = false
        @MainActor func latest(_ reordered: Bool) throws -> WorkState {
            guard let work = current(), unchanged(work.workspaceGroups, created: created, reordered: reordered) else { throw changed }
            let present = work.workspaceGroups.contains { $0.groupID == group.groupID }
            guard !sawNewGroup || present else { throw changed }
            sawNewGroup = present
            return work
        }
        if reorder {
            _ = try latest(false)
            var request = BNReorderWorkspaceGroups()
            request.groupIds = order
            let result = try await connection.runWorkspaceGroup(.reorderWorkspaceGroups(request), generation: generation)
            guard case .done = result else { throw invalid }
        }
        for previous in members {
            let matching = try latest(reorder).workspaces.filter { $0.workspaceID == previous.workspaceID }
            guard matching.count == 1, let row = matching.first, matchesIdentity(previous, row), row.groupID.isEmpty else { throw changed }
            var move = BNSetWorkspaceGroup()
            move.workspaceID = row.workspaceID
            move.groupID = group.groupID
            let moved = try await connection.runWorkspaceGroup(.setWorkspaceGroup(move), generation: generation)
            guard case .workspace(let saved) = moved, matchesIdentity(previous, saved), saved.groupID == group.groupID else { throw invalid }
        }
    }
}

@MainActor
final class SidebarGroupUndoView: FlippedView {
    private typealias M = SidebarMetrics
    private let title = shellLabel("", font: SidebarColors.font(M.headingSize, .medium), color: SidebarColors.soft)
    private let detail = shellLabel("", font: SidebarColors.font(M.headingSize), color: SidebarColors.mute)
    private let action = SidebarQuietButton(title: "Undo", id: "sidebar.group.undo")
    private var offer: SidebarGroupUndo?
    private var expiry: Task<Void, Never>?
    private var deadline: ContinuousClock.Instant?
    var height: CGFloat { M.headingHeight * 2 }

    init() {
        super.init(frame: .zero)
        isHidden = true
        title.identifier = NSUserInterfaceItemIdentifier("sidebar.group.removed")
        detail.identifier = NSUserInterfaceItemIdentifier("sidebar.group.ungrouped")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func clear() {
        expiry?.cancel()
        expiry = nil
        offer = nil
        deadline = nil
        action.onClick = nil
        isHidden = true
        [title, detail, action].forEach { $0.removeFromSuperview() }
        superview?.needsLayout = true
    }

    func begin(_ undo: SidebarGroupUndo, perform: @escaping @MainActor (SidebarGroupUndo) -> Void) {
        clear()
        [title, detail, action].forEach(addSubview)
        offer = undo
        title.stringValue = "Removed “\(undo.group.name)”"
        title.toolTip = title.stringValue
        detail.stringValue = "\(undo.members.count) now in No group"
        action.setAccessibilityLabel("Undo removal of “\(undo.group.name)”")
        // The Sidebar's Undo window in testing-ui/app/variants/v11-sidebar.tsx.
        let end = ContinuousClock.now.advanced(by: .seconds(7))
        deadline = end
        expiry = Task { [weak self] in
            do { try await Task.sleep(until: end, clock: .continuous) }
            catch is CancellationError { return }
            catch { NSLog("Group Undo timer failed: %@", String(describing: error)) }
            guard self?.deadline == end else { return }
            self?.clear()
        }
        action.onClick = { [weak self] in
            guard let self, self.deadline == end, !self.isHiddenOrHasHiddenAncestor, .now < end else { return }
            self.clear()
            perform(undo)
        }
    }

    func refresh(host: String?, connection: Connection?, work: WorkState) {
        guard let offer else { return }
        guard host == offer.host, connection === offer.connection else { clear(); return }
        if offer.ready(work) {
            if isHidden { isHidden = false; superview?.needsLayout = true }
        } else if !isHidden || !work.workspaceGroups.contains(offer.group) {
            clear()
        }
    }

    override func layout() {
        super.layout()
        let x = max(0, bounds.width - M.headingPaddingX - action.measuredWidth)
        action.frame = NSRect(x: x, y: (bounds.height - Theme.List.buttonHeight) / 2,
                              width: action.measuredWidth, height: Theme.List.buttonHeight)
        let width = max(0, x - M.headingGap - M.headingPaddingX)
        for (index, label) in [title, detail].enumerated() {
            let h = fittedSize(label).height
            label.frame = NSRect(x: M.headingPaddingX, y: CGFloat(index) * M.headingHeight + (M.headingHeight - h) / 2,
                                 width: width, height: h)
        }
    }
}
