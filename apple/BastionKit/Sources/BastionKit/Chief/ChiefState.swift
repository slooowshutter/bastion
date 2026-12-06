import Foundation

// Card A3000 (CONTRACTS-30.md 2.3 and 10.1 point 1). What an app holds of
// Chief on one host: its home, the actions that wait, the items that are
// open and the plans that are proposed or run. `WorkStore.reduce` folds the
// snapshot and the three events of part 30 into it (`WorkState.chief`).
// An entry that leaves its open set is published once more with its last
// state: the app keeps what is open and drops the rest. Pure values.

/// Chief on one host.
public struct ChiefState: Equatable, Sendable {
    /// Chief's project and its workspace. `nil` until the host made them
    /// (`open_chief`).
    public var home: BNChiefHome?
    /// The actions that are HELD or DRAFT, oldest first: in the order of
    /// `createdMs`, then of the ID.
    public var actions: [BNChiefAction] = []
    /// The actions that FAILED since the last snapshot, oldest first: in the
    /// order of `endedMs`, then of the ID. A snapshot does not hold them, so
    /// a new one empties the list. One that ended more than
    /// `Limits.chiefFailedShown` before the newest is dropped.
    public var failed: [BNChiefAction] = []
    /// The items with no answer yet, oldest first: in the order of
    /// `createdMs`, then of the ID.
    public var items: [BNChiefItem] = []
    /// The plans that are PROPOSED or RUNNING, newest first: `createdMs`
    /// from the highest, then the ID.
    public var plans: [BNPlan] = []

    public init() {}

    /// The fields of part 30 of a snapshot. What is not open is left out,
    /// also when the host sent it.
    public init(snapshot: BNHostSnapshot) {
        home = snapshot.hasChief ? snapshot.chief : nil
        actions = Self.sorted(snapshot.chiefActions.filter(Self.isOpen))
        items = Self.sorted(snapshot.chiefItems.filter(Self.isOpen))
        plans = Self.sorted(snapshot.plans.filter(Self.isOpen))
    }

    // MARK: The three events

    /// `chief_action_upserted`. HELD and DRAFT: the action takes the place
    /// of the one with its ID, or is added. Any other state: it leaves
    /// `actions`. FAILED: it is also kept in `failed`.
    public mutating func fold(_ action: BNChiefAction) {
        actions.removeAll { $0.actionID == action.actionID }
        failed.removeAll { $0.actionID == action.actionID }
        if Self.isOpen(action) {
            actions = Self.sorted(actions + [action])
        } else if action.state == .failed {
            failed = (failed + [action]).sorted { ($0.endedMs, $0.actionID) < ($1.endedMs, $1.actionID) }
            // On the host's own clock: the store has none.
            let newest = failed.last?.endedMs ?? 0
            failed.removeAll { newest > Self.failedShownMs && $0.endedMs < newest - Self.failedShownMs }
        }
    }

    /// `chief_item_upserted`. With no answer: the item takes the place of
    /// the one with its ID, or is added. Answered: it leaves `items`.
    public mutating func fold(_ item: BNChiefItem) {
        items.removeAll { $0.itemID == item.itemID }
        if Self.isOpen(item) { items = Self.sorted(items + [item]) }
    }

    /// `plan_upserted`. PROPOSED and RUNNING: the plan takes the place of
    /// the one with its ID, or is added. DONE and STOPPED: it leaves `plans`.
    public mutating func fold(_ plan: BNPlan) {
        plans.removeAll { $0.planID == plan.planID }
        if Self.isOpen(plan) { plans = Self.sorted(plans + [plan]) }
    }

    // MARK: The open sets

    /// HELD or DRAFT.
    public static func isOpen(_ action: BNChiefAction) -> Bool {
        action.state == .held || action.state == .draft
    }

    /// Not answered: `answered_ms` 0.
    public static func isOpen(_ item: BNChiefItem) -> Bool {
        item.answeredMs == 0
    }

    /// PROPOSED or RUNNING.
    public static func isOpen(_ plan: BNPlan) -> Bool {
        plan.state == .proposed || plan.state == .running
    }

    static let failedShownMs = UInt64(Limits.chiefFailedShown * 1000)

    private static func sorted(_ list: [BNChiefAction]) -> [BNChiefAction] {
        list.sorted { ($0.createdMs, $0.actionID) < ($1.createdMs, $1.actionID) }
    }

    private static func sorted(_ list: [BNChiefItem]) -> [BNChiefItem] {
        list.sorted { ($0.createdMs, $0.itemID) < ($1.createdMs, $1.itemID) }
    }

    private static func sorted(_ list: [BNPlan]) -> [BNPlan] {
        list.sorted { $0.createdMs != $1.createdMs ? $0.createdMs > $1.createdMs : $0.planID < $1.planID }
    }
}

// MARK: - What the screens read

extension ChiefState {
    /// The drafts, in the order of `actions`.
    public var drafts: [BNChiefAction] { actions.filter { $0.state == .draft } }

    /// The number on Chief's row of the Sidebar: the open items and the
    /// drafts (CONTRACTS-30.md 10.2 rule 1).
    public var count: Int { items.count + drafts.count }

    /// The held actions of a thread, for its strip (10.3 rule 1).
    public func held(ofThread threadID: String) -> [BNChiefAction] {
        actions.filter { $0.threadID == threadID && $0.state == .held }
    }

    /// The drafts of a thread, for its strip.
    public func drafts(ofThread threadID: String) -> [BNChiefAction] {
        actions.filter { $0.threadID == threadID && $0.state == .draft }
    }

    /// The failed actions of a thread that its strip still shows at `nowMs`
    /// on the host's clock: those that ended in the last
    /// `Limits.chiefFailedShown`.
    public func failed(ofThread threadID: String, nowMs: UInt64) -> [BNChiefAction] {
        failed.filter {
            $0.threadID == threadID && (nowMs < Self.failedShownMs || $0.endedMs > nowMs - Self.failedShownMs)
        }
    }

    /// The proposed and running plans of a thread, for its strip.
    public func plans(ofThread threadID: String) -> [BNPlan] {
        plans.filter { $0.threadID == threadID }
    }

    /// The open plan with that ID. `nil`: it is not open, or not known.
    public func plan(_ planID: String) -> BNPlan? {
        plans.first { $0.planID == planID }
    }

    /// The open item with that ID.
    public func item(_ itemID: String) -> BNChiefItem? {
        items.first { $0.itemID == itemID }
    }

    /// The open action with that ID.
    public func action(_ actionID: String) -> BNChiefAction? {
        actions.first { $0.actionID == actionID }
    }
}

extension WorkState {
    /// Chief's project: the one of `chief.home`, else the first with
    /// `chief` true. `nil` on a host that has none yet, or knows no Chief.
    public var chiefProject: BNProject? {
        if let home = chief.home, let project = projects.first(where: { $0.projectID == home.projectID }) { return project }
        return projects.first { $0.chief }
    }

    /// True for the one workspace of Chief's project.
    public func isChiefWorkspace(_ workspaceID: String) -> Bool {
        if let home = chief.home { return home.workspaceID == workspaceID }
        guard let workspace = workspaces.first(where: { $0.workspaceID == workspaceID }) else { return false }
        return projects.contains { $0.chief && $0.projectID == workspace.projectID }
    }

    /// The threads: the chats of Chief's workspace, in the order of `chats`
    /// (newest first).
    public var chiefThreads: [BNChat] {
        chats.filter { isChiefWorkspace($0.workspaceID) }
    }

    /// True for a chat that is a thread of Chief.
    public func isChiefThread(_ chatID: String) -> Bool {
        chats.contains { $0.chatID == chatID && isChiefWorkspace($0.workspaceID) }
    }

    /// The level of a workspace, as `WorkspaceLevels.level` reads it. A
    /// workspace that the state does not have: `youSteer`.
    public func level(ofWorkspace workspaceID: String) -> BNWorkspaceLevel {
        WorkspaceLevels.level(workspaces.first { $0.workspaceID == workspaceID }?.level ?? .unspecified)
    }

    /// The drafts that wait above the message box of a chat that is no
    /// thread: the drafts for that chat, while its workspace is at "Chief
    /// drafts" (CONTRACTS-30.md 10.3 rule 1 and section 3).
    public func chiefDrafts(forChat chatID: String) -> [BNChiefAction] {
        guard let chat = chats.first(where: { $0.chatID == chatID }), level(ofWorkspace: chat.workspaceID) == .chiefDrafts else { return [] }
        return chief.actions.filter { $0.state == .draft && $0.chatID == chatID }
    }

    /// The home, when the snapshot gave none: Chief's project of the lists
    /// and its one workspace. No event carries the home, so the project and
    /// the workspace that `open_chief` made tell it.
    func chiefHomeOfLists() -> BNChiefHome? {
        guard let project = projects.first(where: { $0.chief }),
            let workspace = workspaces.first(where: { $0.projectID == project.projectID })
        else { return nil }
        var home = BNChiefHome()
        home.projectID = project.projectID
        home.workspaceID = workspace.workspaceID
        return home
    }
}
