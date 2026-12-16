import Foundation
import Observation
import BastionKit

#if os(iOS)
import UserNotifications
#endif

// Card A710. Local notifications on the phone (CONTRACTS-7.md 7.1, 7.2, 7.6):
// while the app holds its connections, the rule of 7.1 runs on each change of
// the `host` streams, a "needs you" learns its approval (`ApprovalWatch`), and
// the one delegate of the notification center handles every tap and every
// action, of a local notification and of a push alike. `UserNotifications`
// only inside `#if os(iOS)`, behind `PhoneNotificationCenter`, which the tests
// replace.

/// The permission of notifications for the app.
public enum PhoneNotificationPermission: Equatable, Sendable {
    /// iOS never asked the owner.
    case notAsked
    case allowed
    /// Refused: row 25 of 5.3 shows, and nothing asks again.
    case denied
}

/// A tap or an action of the owner on a notification.
public struct PhoneNotificationResponse: Equatable, Sendable {
    /// Nil: a tap on the notification itself.
    public var action: PhoneNotificationAction?
    public var payload: PushPayload

    public init(action: PhoneNotificationAction?, payload: PushPayload) {
        self.action = action
        self.payload = payload
    }
}

/// The notification center of iOS, as the notifier uses it. On the phone
/// `SystemPhoneNotificationCenter`; tests give their own. Made only in a
/// program with a bundle identifier.
@MainActor
public protocol PhoneNotificationCenter: AnyObject {
    /// Becomes the one delegate of the center and registers the categories
    /// of 7.6. Every tap and action goes to `respond`, which returns when it
    /// is handled (iOS keeps the app running until then).
    func begin(respond: @escaping @MainActor @Sendable (PhoneNotificationResponse) async -> Void)
    /// The permission now, without asking.
    func permission() async -> PhoneNotificationPermission
    /// Asks iOS (its dialog is the owner's). True when allowed.
    func askPermission() async -> Bool
    /// Shows one notification at once.
    func post(_ notification: PhoneLocalNotification) async throws
}

/// The text of the notification of an answer that did not reach the host (7.6).
public enum PhoneNotifyTexts {
    public static func answerDidNotReach(_ hostName: String) -> String {
        "Your answer did not reach \(hostName). Open Bastion to answer it."
    }
}

/// The notifications of the phone. `PhoneRoot` makes one with the model,
/// calls `begin()` at the start, `sceneChanged(active:)` at each phase, reads
/// `notificationsOff` (row 25) and `opening` (a tap: open that chat).
@MainActor
@Observable
public final class LocalNotifier {
    /// The permission is refused: row 25 shows. Read at `begin()` and at each
    /// return to active (the owner may change it in Settings).
    public private(set) var notificationsOff = false
    /// A tap asked to open this chat; `PhoneRoot` opens it when the host
    /// lists it, then calls `opened()`.
    public private(set) var opening: PushPayload?

    /// Card A719: the push of the build, when it has one (`PhoneRoot.launch`).
    /// It reads the permission through `permission()` and hears of a change
    /// through `permissionChanged`.
    @ObservationIgnored public var push: PushHandler?
    @ObservationIgnored let model: PhoneModel
    @ObservationIgnored let watch: ApprovalWatch
    let alerts: PhoneAlertPreferences
    let morning = PhoneMorningReminder()
    @ObservationIgnored var liveMorning = false
    @ObservationIgnored private let identifier: String?
    @ObservationIgnored private let makeCenter: @MainActor () -> (any PhoneNotificationCenter)?
    @ObservationIgnored let approvalWait: TimeInterval
    @ObservationIgnored let actionWait: TimeInterval
    @ObservationIgnored let now: @MainActor () -> Date
    @ObservationIgnored let sleep: @Sendable (TimeInterval) async throws -> Void
    @ObservationIgnored private var center: (any PhoneNotificationCenter)?
    @ObservationIgnored private var begun = false
    @ObservationIgnored private var asked = false
    /// A pairing of this run ended well and the workspaces did not show yet.
    @ObservationIgnored private var pairedNow = false
    /// The scene is active (7.1: `appActive`).
    @ObservationIgnored private(set) var sceneActive = false
    /// What the rule remembers, by record.
    @ObservationIgnored private(set) var memories: [String: PhoneNotifyMemory] = [:]
    /// The approvals that a notification with "Allow" showed, by record,
    /// chat and request: only these can be allowed from a notification.
    @ObservationIgnored private(set) var allowable: [PhoneApprovalRef: BNApprovalRequested] = [:]
    /// The approvals that an action answered (`done`) in this run: a later
    /// delivery of the same action does nothing. Forgotten as `allowable`.
    @ObservationIgnored private(set) var answered: Set<PhoneApprovalRef> = []
    /// The actions that run now: a second delivery of one does nothing.
    @ObservationIgnored private var acting: Set<PhoneApprovalRef> = []
    /// An action started a connection: when the last action ends and the
    /// app holds no connection, they stop again.
    @ObservationIgnored private var startedForAction = false
    @ObservationIgnored private var dueTimer: Task<Void, Never>?
    private struct Pending {
        let pair: PhoneAlertPreferences.Pair
        let ref: PhoneChatRef
        let kind: ChatNotification.Kind
        let at: Date
        let task: Task<Void, Never>
    }
    @ObservationIgnored private var pairs: [String: PhoneAlertPreferences.Pair] = [:]
    @ObservationIgnored private var pending: [UUID: Pending] = [:]
    @ObservationIgnored private var reviews = PhoneReviewNotifications()

    /// - `bundleIdentifier`: `Bundle.main.bundleIdentifier`. Nil or empty:
    ///   `makeCenter` is never called, nothing is posted, nothing is asked.
    /// - `makeCenter`: the center; on iOS `SystemPhoneNotificationCenter()`.
    /// - `approvalWait`, `actionWait`: `NOTIFY_APPROVAL_WAIT` and
    ///   `NOTIFY_ACTION_WAIT`; tests give shorter ones.
    /// - `now`: the clock of the gap; `sleep`: how the notifier waits for the
    ///   end of a gap (a test gives a short one and moves `now`).
    public init(
        model: PhoneModel, bundleIdentifier: String?, makeCenter: @escaping @MainActor () -> (any PhoneNotificationCenter)?,
        approvalWait: TimeInterval = Limits.notifyApprovalWait, actionWait: TimeInterval = Limits.notifyActionWait,
        now: @escaping @MainActor () -> Date = { Date() },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.model = model
        self.watch = ApprovalWatch(model: model)
        self.alerts = PhoneAlertPreferences(model: model)
        self.identifier = bundleIdentifier
        self.makeCenter = makeCenter
        self.approvalWait = approvalWait
        self.actionWait = actionWait
        self.now = now
        self.sleep = sleep
    }

    /// False with no bundle identifier: no call to the notification center.
    public var isOn: Bool { !(identifier ?? "").isEmpty }
}

/// One approval of one chat of one host record.
public struct PhoneApprovalRef: Hashable, Sendable {
    public var recordID: String
    public var chatID: String
    public var requestID: String

    public init(recordID: String, chatID: String, requestID: String) {
        self.recordID = recordID
        self.chatID = chatID
        self.requestID = requestID
    }
}

// MARK: The rule on each change

extension LocalNotifier {
    /// Once, at the start of the app: follows the changes of the model
    /// (`notifyChanged`, `notifyChatEvent`), and when `isOn` makes the center,
    /// which becomes the one delegate and registers the categories (so the
    /// buttons of a push work too), and reads the permission for row 25.
    /// Nothing is asked here: the first post asks (7.2).
    public func begin() {
        guard !begun else { return }
        begun = true
        model.notifyChanged = { [weak self] in self?.update() }
        model.notifyReviewReset = { [weak self] in self?.reviews.reset($0, progress: $1) }
        model.notifyChatEvent = { [weak self] recordID, event in self?.watch.received(recordID: recordID, event) }
        watch.changed = { [weak self] in self?.update() }
        alerts.changed = { [weak self] in self?.update() }
        alerts.reviews.changed = { [weak self] in self?.update() }
        guard isOn, let made = makeCenter() else { return }
        center = made
        #if os(iOS)
        if liveMorning, let system = made as? SystemPhoneNotificationCenter {
            system.morning = morning
            morning.connect(system, hosts: model.hosts)
        }
        #endif
        made.begin { [weak self] response in await self?.respond(response) }
        Task { await self.readPermission() }
    }

    /// The scene became active or left it (`PhoneRoot`, each `scenePhase`).
    /// Active: the permission is read again.
    public func sceneChanged(active: Bool) {
        sceneActive = active
        if active {
            morning.refresh()
            Task { await self.readPermission() }
        }
        update()
    }

    /// A tap was handled: the chat is open.
    public func opened() {
        opening = nil
    }

    /// The permission now, without asking (card A719 reads it for push).
    /// `notAsked` with no center: nothing is registered for a program that
    /// has no notifications.
    public func permission() async -> PhoneNotificationPermission {
        guard let center else { return .notAsked }
        return await center.permission()
    }

    /// Reads the permission into `notificationsOff`.
    private func readPermission() async {
        guard let center else { return }
        notificationsOff = await center.permission() == .denied
        push?.permissionChanged()
    }

    /// The rule of 7.1 over every host, by `PhoneNotifyRule.step`. A host
    /// counts while the app holds its connections (`presence.active`: from
    /// "becomes active" until the stop after the keep, section 10), its
    /// connection is `ready` and its `host` stream current; else its "before"
    /// is forgotten and nothing waits for it, so nothing comes after the
    /// connections stopped, and the first state after a reconnect gives
    /// nothing. Each notification goes to `deliver`.
    func update() {
        morning.follow(model.hosts)
        alerts.follow()
        let old = pairs
        pairs.removeAll(keepingCapacity: true)
        for host in model.hosts {
            if let pair = PhoneAlertPreferences.Pair(host.record),
               model.hosts.count(where: { $0.record.firstHostID == pair.host }) == 1,
               model.hosts.count(where: { $0.id == host.id }) == 1 {
                pairs[host.id] = pair
            }
        }
        for (id, item) in pending where !wanted(item) {
            item.task.cancel()
            pending[id] = nil
            if var memory = memories[item.ref.recordID] {
                PhoneNotifyRule.notShown(&memory, chatID: item.ref.chatID, at: item.at)
                memories[item.ref.recordID] = memory
            }
        }
        let at = now()
        let holding = model.presence.active
        var kept: [String: PhoneNotifyMemory] = [:]
        for host in model.hosts {
            guard let pair = pairs[host.id] else { continue }
            var memory = old[host.id] == pair ? memories[host.id] ?? PhoneNotifyMemory() : PhoneNotifyMemory()
            guard holding, host.state == .ready, !host.catchingUp, let hostID = host.record.firstHostID else {
                memory.forgetBefore()
                kept[host.id] = memory
                continue
            }
            let onScreen = model.chatRecordID == host.id ? model.chat?.chatID : nil
            let chats = host.work.chats.map { input($0, on: host) }
            let notes = PhoneNotifyRule.step(&memory, chats: chats, onScreenChatID: onScreen, appActive: sceneActive, now: at) {
                alerts.allows($0, for: pair)
            }
            kept[host.id] = memory
            for note in notes { deliver(note, recordID: host.id, hostID: hostID, at: at) }
        }
        memories = kept
        forgetGone()
        armTimer()
        if center != nil {
            for event in reviews.step(model, alerts: alerts, at: at) {
                Task { [weak self] in
                    guard let self, self.reviews.current(event, model: self.model, alerts: self.alerts) else { return }
                    let shown = await self.post(event.notification) {
                        self.reviews.current(event, model: self.model, alerts: self.alerts)
                            && self.reviews.reserve(event, at: self.now())
                    }
                    self.reviews.finish(event, shown: shown)
                }
            }
        }
    }

    /// One chat for the rule (7.1, the phone): its dot as the host has it,
    /// what its stream told when it is followed now.
    func input(_ chat: BNChat, on host: PhoneHost) -> PhoneNotifyChat {
        let follow = watch.follow(of: PhoneChatRef(recordID: host.id, chatID: chat.chatID))
        let space = host.work.workspaces.first { $0.workspaceID == chat.workspaceID }
        let info = ChatDotInfo(
            id: chat.chatID, workspaceID: chat.workspaceID, workspaceName: space?.label ?? "", chatTitle: chat.title,
            dot: AgentDot.of(chat: chat, seenSeq: 0, lastTurnFailed: follow?.lastTurnFailed ?? false),
            approvalTool: follow?.approvals.first?.toolName ?? "")
        return PhoneNotifyChat(
            info: info, followed: follow != nil, held: follow.map { chat.lastSeq > $0.seq } ?? false,
            endedBeforeFirstTurn: follow?.endedBeforeFirstTurn ?? false,
            archived: space.map { $0.state == .archiving || $0.state == .archived } ?? false)
    }

    /// Nothing is kept for a host, a chat or a request that is gone: the
    /// follows of chats that are not followed, and the approvals that a
    /// notification offered to allow whose host is gone or, current, no
    /// longer lists the chat with an approval that waits.
    private func forgetGone() {
        watch.prune()
        let waits: (PhoneApprovalRef) -> Bool = { [model] ref in
            guard let host = model.hosts.first(where: { $0.id == ref.recordID }) else { return false }
            if host.catchingUp || host.state != .ready { return true }
            return host.work.chats.contains { $0.chatID == ref.chatID && $0.pendingApprovals > 0 }
        }
        allowable = allowable.filter { waits($0.key) }
        answered = answered.filter(waits)
    }

    /// Wakes `update` when a "needs you" that waits for the end of a gap is due.
    private func armTimer() {
        dueTimer?.cancel()
        dueTimer = nil
        // A time already past belongs to a held chat: the event that ends the hold looks again.
        let at = now()
        guard let due = memories.values.flatMap({ $0.due.values }).filter({ $0 > at }).min() else { return }
        let wait = due.timeIntervalSince(at)
        let sleep = self.sleep
        dueTimer = Task { [weak self] in
            do { try await sleep(wait) } catch { return }
            self?.update()
        }
    }
}

// MARK: Posting (7.2)

extension LocalNotifier {
    private func wanted(_ item: Pending) -> Bool {
        guard pairs[item.ref.recordID] == item.pair,
              let host = model.hosts.first(where: { $0.id == item.ref.recordID }),
              PhoneAlertPreferences.Pair(host.record) == item.pair else { return false }
        return alerts.allows(item.kind, for: item.pair)
    }

    /// One notification of the rule. A "needs you" first learns the oldest
    /// approval that waits (`ApprovalWatch`, at most `approvalWait`); the
    /// others show at once. What is not shown starts no gap (`notShown`).
    func deliver(_ note: ChatNotification, recordID: String, hostID: String, at: Date) {
        guard let pair = pairs[recordID], pair.host == hostID, alerts.allows(note.kind, for: pair) else { return }
        let ref = PhoneChatRef(recordID: recordID, chatID: note.chatID)
        let id = UUID()
        let task = Task {
            defer { pending[id] = nil }
            guard !Task.isCancelled else { return }
            var approval: BNApprovalRequested?
            if note.kind == .needsYou {
                approval = await self.watch.approvals(of: ref, wait: self.approvalWait)?.first
            }
            guard !Task.isCancelled else { return }
            await self.show(note, ref: ref, hostID: hostID, approval: approval, at: at, id: id)
        }
        pending[id] = Pending(pair: pair, ref: ref, kind: note.kind, at: at, task: task)
    }

    /// Posts `note` when it is still wanted, as `local` makes it. When the
    /// connections stopped meanwhile (the keep ended during the look), the
    /// host will not push this change (the presence was active when it came,
    /// 7.3 rule 3): it is posted at once, plain, with no command and no
    /// button, when the last state seen still needs the owner.
    private func show(_ note: ChatNotification, ref: PhoneChatRef, hostID: String, approval: BNApprovalRequested?, at: Date, id: UUID) async {
        guard let item = pending[id], wanted(item) else { return notShown(ref, at: at) }
        let stopped = connectionsStopped(ref)
        guard stopped ? lastSeenWants(note, ref) : stillWanted(note, ref) else { return notShown(ref, at: at) }
        let local = Self.local(note, hostID: hostID, approval: stopped ? nil : approval)
        var offered: PhoneApprovalRef?
        let posted = await post(local) {
            // Permission may have suspended us. A muted alert can never be
            // revived by a later unmute, even when its approval is unchanged.
            guard let pendingNote = pending.removeValue(forKey: id), wanted(pendingNote) else { return false }
            if local.category == .approval, let approval {
                let key = PhoneApprovalRef(recordID: ref.recordID, chatID: ref.chatID, requestID: approval.requestID)
                allowable[key] = approval
                offered = key
            }
            return true
        }
        guard posted else {
            if let offered { allowable[offered] = nil }
            if Task.isCancelled { return }
            return notShown(ref, at: at)
        }
    }

    /// The app holds no connection any more, or the one of `ref` is not ready.
    private func connectionsStopped(_ ref: PhoneChatRef) -> Bool {
        !model.presence.active || model.hosts.first(where: { $0.id == ref.recordID })?.state != .ready
    }

    /// After a stop: the last state seen lists the chat, the owner does not
    /// look at it, and a "needs you" still needed him.
    private func lastSeenWants(_ note: ChatNotification, _ ref: PhoneChatRef) -> Bool {
        guard let chat = model.hosts.first(where: { $0.id == ref.recordID })?.work.chats.first(where: { $0.chatID == ref.chatID }) else {
            return false
        }
        if sceneActive && model.chatRecordID == ref.recordID && model.chat?.chatID == ref.chatID { return false }
        return note.kind != .needsYou || AgentDot.of(chat: chat, seenSeq: 0, lastTurnFailed: false) == .needsYou
    }

    /// True while the notification still has a reason: the app holds its
    /// connections, the host is ready and current and lists the chat, the
    /// owner does not look at it, and a "needs you" still needs him.
    private func stillWanted(_ note: ChatNotification, _ ref: PhoneChatRef) -> Bool {
        guard model.presence.active, let host = model.hosts.first(where: { $0.id == ref.recordID }), host.state == .ready, !host.catchingUp,
            let chat = host.work.chats.first(where: { $0.chatID == ref.chatID })
        else { return false }
        if sceneActive && model.chatRecordID == ref.recordID && model.chat?.chatID == ref.chatID { return false }
        return note.kind != .needsYou || AgentDot.of(chat: chat, seenSeq: 0, lastTurnFailed: false) == .needsYou
    }

    /// The local notification of `note` (7.2): the title and body of
    /// `ChatNotification`, cleaned and cut; identifier `<chat_id>:<kind>`,
    /// thread `<chat_id>`, `userInfo` `h` and `c`. A "needs you" whose
    /// approval is known and has a category of the table of 7.2: that
    /// category, the body "<tool_name>: <text>" and `r`. With no button, the
    /// command never shows: the body of `ChatNotification`.
    static func local(_ note: ChatNotification, hostID: String, approval: BNApprovalRequested?) -> PhoneLocalNotification {
        var body = PhoneNotificationText.shown(note.body)
        var category: PhoneNotificationCategory?
        var requestID: String?
        if note.kind == .needsYou, let approval, !approval.requestID.isEmpty, let buttons = PhoneNotificationText.category(of: approval) {
            body = PhoneNotificationText.approvalBody(approval).body
            category = buttons
            requestID = approval.requestID
        }
        let payload = PushPayload(hostID: hostID, chatID: note.chatID, kind: nil, requestID: requestID, isPush: false)
        return PhoneLocalNotification(
            identifier: "\(note.chatID):\(note.kind.rawValue)", threadID: note.chatID, title: PhoneNotificationText.shown(note.title),
            body: body, category: category, userInfo: payload.localUserInfo)
    }

    /// A pairing ended well (`PairingActions.paired`, card A718 round two).
    public func paired() {
        pairedNow = true
    }

    /// The workspaces show (`PhoneRoot`). The first time after a pairing of
    /// this run that ended well, iOS is asked for the permission when it was
    /// never asked, so that a push can show before any local notification
    /// (card A718 round two). Never before a pairing; a phone that was
    /// paired before still asks at its first post.
    public func workspacesShown() async {
        guard pairedNow, isOn, let center else { return }
        pairedNow = false
        _ = await askOnce(center)
    }

    /// Asks iOS once in a run when it was never asked, then reads the
    /// permission into row 25 and tells push.
    private func askOnce(_ center: any PhoneNotificationCenter) async -> PhoneNotificationPermission {
        if !asked {
            asked = true
            if await center.permission() == .notAsked {
                _ = await center.askPermission()
                morning.refresh()
            }
        }
        let permission = await center.permission()
        notificationsOff = permission == .denied
        push?.permissionChanged()
        return permission
    }

    /// Shows `notification`; true when it was shown. Nothing with no center
    /// (no bundle identifier). The first post of the run asks iOS for the
    /// permission when it was never asked (7.2); refused or not allowed: not
    /// shown, row 25, and nothing asks again. An error of the center is logged.
    func post(_ notification: PhoneLocalNotification) async -> Bool {
        await post(notification) { true }
    }

    private func post(_ notification: PhoneLocalNotification, permitting: () -> Bool) async -> Bool {
        guard isOn, let center else { return false }
        guard await askOnce(center) == .allowed, permitting() else { return false }
        do {
            try await center.post(notification)
            return true
        } catch {
            notifyLog.error("a notification was not posted: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// Rule 3 of 7.1 for the notification of `ref` made at `at`.
    private func notShown(_ ref: PhoneChatRef, at: Date) {
        guard var memory = memories[ref.recordID] else { return }
        PhoneNotifyRule.notShown(&memory, chatID: ref.chatID, at: at)
        memories[ref.recordID] = memory
        armTimer()
    }
}

// MARK: Taps and buttons (7.6)

extension LocalNotifier {
    /// A tap or an action of the owner (the one delegate calls it). A tap
    /// opens the app on that chat (`opening`). An action answers by `act`.
    func respond(_ response: PhoneNotificationResponse) async {
        guard let action = response.action else {
            opening = response.payload
            return
        }
        await act(action, payload: response.payload)
    }

    /// "Allow" or "Deny" of a notification (7.6), within `actionWait` of the
    /// tap. The records are read first when the app was started for this
    /// action. Nothing is answered unless all of this holds:
    ///
    /// - the payload names a request, and a host record whose `firstHostID`
    ///   is `h` (an unknown host or chat changes nothing, 13);
    /// - "Allow" only for an approval that a local notification of this run
    ///   showed with "Allow" (`allowable`, in memory only): never from a push
    ///   (7.3), and not after the app was started again;
    /// - the phone sees the request in full, waiting, on the `session:` stream
    ///   of the chat, through its open connection or one that it starts with
    ///   the key of the record; for "Allow", the same request whose command
    ///   the notification showed;
    /// - no action of the same approval runs now (a second tap or a second
    ///   delivery), and `PhoneModel.answer` has none on its way.
    ///
    /// Then `PhoneModel.answer(_:chatID:requestID:onRecord:)` with the answer
    /// of the button (`PhoneNotificationText.answer`). The owner pressed a
    /// button: every refusal and every loss (no `done` within the time, an
    /// error) posts "Your answer did not reach <host name>. Open Bastion to
    /// answer it.", whose tap opens the chat. Only a request that does not
    /// wait any more, or an answer already on its way, ends with no word.
    /// When the time runs out, the connection of the record starts again,
    /// which drops the command (`Connection.stop` fails what waits), so it is
    /// never sent after the owner was told it did not reach. Connections that
    /// an action started stop again when the app holds none.
    func act(_ action: PhoneNotificationAction, payload: PushPayload) async {
        if model.hosts.isEmpty { model.loadRecords() }
        guard let host = model.hosts.first(where: { $0.record.firstHostID == payload.hostID }) else {
            notifyLog.notice("an action names no host of this phone: nothing answered")
            return await answerDidNotReach(chatID: payload.chatID, hostName: "your Mac", hostID: payload.hostID)
        }
        guard let requestID = payload.requestID else {
            notifyLog.notice("an action names no request: nothing answered")
            return await answerDidNotReach(chatID: payload.chatID, hostName: host.record.name, hostID: payload.hostID)
        }
        let key = PhoneApprovalRef(recordID: host.id, chatID: payload.chatID, requestID: requestID)
        // Answered already: a second delivery answers nothing twice, with no word.
        if answered.contains(key) { return }
        if action == .allow && (payload.isPush || allowable[key] == nil) {
            notifyLog.notice("an Allow for an approval that no notification of this run showed: nothing answered")
            return await answerDidNotReach(chatID: key.chatID, hostName: host.record.name, hostID: payload.hostID)
        }
        guard acting.insert(key).inserted else { return }
        let deadline = Date().addingTimeInterval(actionWait)
        let reached = await answer(action, key: key, deadline: deadline)
        acting.remove(key)
        if reached == false { await answerDidNotReach(chatID: key.chatID, hostName: host.record.name, hostID: payload.hostID) }
        if acting.isEmpty && startedForAction {
            startedForAction = false
            if !model.presence.active { await model.stop() }
        }
    }

    /// The answer of `act`: true when the host answered `done`; false when
    /// it was refused, or did not reach the host within the time; nil when
    /// there was nothing to answer (the request does not wait any more, or
    /// an answer is on its way).
    private func answer(_ action: PhoneNotificationAction, key: PhoneApprovalRef, deadline: Date) async -> Bool? {
        guard await connected(key.recordID, by: deadline) else { return false }
        guard let host = model.hosts.first(where: { $0.id == key.recordID }), host.work.chats.contains(where: { $0.chatID == key.chatID }) else {
            notifyLog.notice("an action names a chat that its host does not list: nothing answered")
            return false
        }
        let ref = PhoneChatRef(recordID: key.recordID, chatID: key.chatID)
        guard let waiting = await watch.approvals(of: ref, wait: deadline.timeIntervalSince(Date())) else { return false }
        guard let request = waiting.first(where: { $0.requestID == key.requestID }) else {
            notifyLog.notice("the request of an action does not wait any more: nothing answered")
            allowable[key] = nil
            return nil
        }
        if action == .allow && (allowable[key] != request || PhoneNotificationText.category(of: request) != .approval) {
            notifyLog.notice("an Allow for a request that differs from what the notification showed: nothing answered")
            return false
        }
        guard let answer = PhoneNotificationText.answer(for: action, of: request) else { return false }
        let model = self.model
        let end = await Self.within(deadline.timeIntervalSince(Date())) {
            await model.answer(answer, chatID: key.chatID, requestID: key.requestID, onRecord: key.recordID)
        }
        switch end {
        case .done?:
            allowable[key] = nil
            answered.insert(key)
            return true
        case .onItsWay?:
            return nil
        case .failed?, .noConnection?:
            return false
        case nil:
            // The limit passed: the command must not be sent after a reconnect.
            notifyLog.notice("no answer of the host within the limit: the command is dropped")
            model.start(recordID: key.recordID)
            return false
        }
    }

    /// Waits until the connection of `recordID` is ready and its `host`
    /// stream current, starting it when it was stopped or never made
    /// (`PhoneModel.connectForAction`); false at `deadline`.
    private func connected(_ recordID: String, by deadline: Date) async -> Bool {
        var started = false
        while Date() < deadline {
            guard let host = model.hosts.first(where: { $0.id == recordID }) else { return false }
            if host.state == .ready && !host.catchingUp { return true }
            // Stopped: started once; it then dials by itself, with its waits.
            if host.state == .disconnected && !started {
                started = true
                if model.connectForAction(recordID) { startedForAction = true }
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    /// The value of `work`, or nil when `seconds` pass first. The work goes
    /// on after that; only its value is not waited for.
    static func within<T: Sendable>(_ seconds: TimeInterval, _ work: @escaping @MainActor @Sendable () async -> T) async -> T? {
        let once = PhoneOnce<T>()
        return await withCheckedContinuation { continuation in
            once.continuation = continuation
            Task { @MainActor in once.finish(await work()) }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(max(0, seconds)))
                once.finish(nil)
            }
        }
    }

    /// The notification of an answer that did not reach the host (7.6). Its
    /// tap opens the chat.
    private func answerDidNotReach(chatID: String, hostName: String, hostID: String) async {
        let payload = PushPayload(hostID: hostID, chatID: chatID, kind: nil, requestID: nil, isPush: false)
        let note = PhoneLocalNotification(
            identifier: "\(chatID):answer", threadID: chatID, title: "",
            body: PhoneNotificationText.shown(PhoneNotifyTexts.answerDidNotReach(hostName)), category: nil, userInfo: payload.localUserInfo)
        if await !post(note) { notifyLog.error("the notification of an answer that did not reach the host was not shown") }
    }

    /// The response of the one delegate for a tap (`isTap`) or the action
    /// `actionIdentifier` on a notification with `userInfo`; `isPush` from
    /// its trigger (a push from Apple), never from the shape of its body.
    /// Nil: a payload that does not parse, or another action (a dismissal).
    nonisolated static func response(actionIdentifier: String, isTap: Bool, userInfo: [AnyHashable: Any], isPush: Bool) -> PhoneNotificationResponse? {
        guard var payload = PushPayload.parse(userInfo) else { return nil }
        payload.isPush = isPush
        if isTap { return PhoneNotificationResponse(action: nil, payload: payload) }
        guard let action = PhoneNotificationAction(rawValue: actionIdentifier) else { return nil }
        return PhoneNotificationResponse(action: action, payload: payload)
    }
}

/// Resumes a continuation once, with the first value given.
@MainActor
private final class PhoneOnce<T: Sendable> {
    var continuation: CheckedContinuation<T?, Never>?

    func finish(_ value: T?) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}

#if os(iOS)
/// The notification center of iOS. The only `UNUserNotificationCenterDelegate`
/// of the app and the only call of `setNotificationCategories` (7.6). Made
/// only in a program with a bundle identifier (`LocalNotifier.isOn`).
@MainActor
public final class SystemPhoneNotificationCenter: NSObject, PhoneNotificationCenter {
    private var respond: (@MainActor @Sendable (PhoneNotificationResponse) async -> Void)?
    weak var morning: PhoneMorningReminder?

    public override init() {
        super.init()
    }

    /// The delegate, and the two categories of 7.6: "Allow" with
    /// `.authenticationRequired`, "Deny" with no option; neither has
    /// `.foreground`, so each runs in the background.
    public func begin(respond: @escaping @MainActor @Sendable (PhoneNotificationResponse) async -> Void) {
        self.respond = respond
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories(
            Set(PhoneNotificationCategory.allCases.map { category in
                UNNotificationCategory(identifier: category.rawValue, actions: category.actions.map(Self.action), intentIdentifiers: [])
            }))
    }

    /// One button of 7.6, from its values.
    private static func action(_ action: PhoneNotificationAction) -> UNNotificationAction {
        var options: UNNotificationActionOptions = []
        if action.needsUnlock { options.insert(.authenticationRequired) }
        if action.opensApp { options.insert(.foreground) }
        return UNNotificationAction(identifier: action.rawValue, title: action.title, options: options)
    }

    public func permission() async -> PhoneNotificationPermission {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: .notAsked
        case .denied: .denied
        default: .allowed
        }
    }

    public func askPermission() async -> Bool {
        do {
            return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        } catch {
            notifyLog.error("the permission of notifications: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    public func post(_ notification: PhoneLocalNotification) async throws {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        if !notification.body.isEmpty { content.body = notification.body }
        content.sound = .default
        content.threadIdentifier = notification.threadID
        if let category = notification.category { content.categoryIdentifier = category.rawValue }
        content.userInfo = notification.userInfo
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: notification.identifier, content: content, trigger: nil))
    }

    /// Hands a response to `respond`, on the main actor, and returns when it is handled.
    private func handle(_ response: PhoneNotificationResponse) async {
        await respond?(response)
    }
}

extension SystemPhoneNotificationCenter: UNUserNotificationCenterDelegate {
    /// Every tap and every action, of a local notification and of a push.
    /// Only the payload crosses to the main actor; a payload that does not
    /// parse, and a dismissal, do nothing.
    ///
    /// The form with a completion handler, which runs on the main thread:
    /// the `async` form returned to UIKit from a thread of the concurrency
    /// pool, and UIKit stopped the app ("Call must be made on main thread")
    /// after an action that woke it in the background (card A718, in the
    /// Simulator, the "Deny" of a push).
    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let request = response.notification.request
        if PhoneMorningNotice.local(request.identifier, isPush: request.trigger is UNPushNotificationTrigger) {
            let tap = response.actionIdentifier == UNNotificationDefaultActionIdentifier
            let matches = PhoneMorningNotice.matches(request)
            Task { @MainActor in
                self.morning?.tapped(isTap: tap, matches: matches)
                completionHandler()
            }
            return
        }
        let answer = LocalNotifier.response(
            actionIdentifier: response.actionIdentifier, isTap: response.actionIdentifier == UNNotificationDefaultActionIdentifier,
            userInfo: request.content.userInfo, isPush: request.trigger is UNPushNotificationTrigger)
        Task { @MainActor in
            if let answer { await self.handle(answer) }
            completionHandler()
        }
    }

    /// In front, a notification still shows: the rule already left out the
    /// chat that the owner looks at.
    /// The completion-handler form, called on the main thread, as for
    /// `didReceive` (card A718 round three).
    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        let request = notification.request
        if PhoneMorningNotice.local(request.identifier, isPush: request.trigger is UNPushNotificationTrigger) {
            let valid = PhoneMorningNotice.matches(request)
            Task { @MainActor in
                completionHandler(valid && self.morning?.canPresent == true ? [.banner, .list] : [])
            }
            return
        }
        Task { @MainActor in completionHandler([.banner, .list, .sound]) }
    }
}
#endif
