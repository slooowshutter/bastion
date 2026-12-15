import BastionKit
import SwiftUI
import os

#if os(iOS)
import UIKit
#endif

// Card A721. The life of the app on iOS (CONTRACTS-7.md section 10) and the
// presence of the phone (7.4): `AppLife` drives `PhoneModel` (card A707)
// through `start`, `stop`, `probe` and `setActive(_:chatID:)`. Everything of
// UIKit is behind `#if os(iOS)`, behind the seam `PhoneLife`, which the tests
// on macOS fill with their own.

private let lifeLog = Logger(subsystem: "com.marclamy.bastion", category: "life")

/// The phase of the scene of the app, as SwiftUI tells it.
public enum PhoneScenePhase: Equatable, Sendable {
    case active
    /// The app switcher, a call: nothing changes (section 10).
    case inactive
    case background
}

/// What the system gives the app: the phases of its scene, and a background
/// task. On the phone `SystemPhoneLife`; tests give a fake.
@MainActor
public protocol PhoneLife: AnyObject {
    /// Every phase, in order, from the first one. One reader: `AppLife.run`.
    var phases: AsyncStream<PhoneScenePhase> { get }
    /// Starts a background task (`UIApplication.beginBackgroundTask`) and
    /// returns the call that ends it. `expired` runs when iOS ends the task
    /// sooner than the app did: section 10 then calls `stop()` at once.
    func beginBackground(_ expired: @escaping @MainActor @Sendable () -> Void) -> @MainActor @Sendable () -> Void
}

/// The life of the real app. `PhoneRoot` (card A708) passes each change of
/// its `scenePhase` to `send`. On macOS (the pictures, `swift run`) a
/// background task is nothing.
@MainActor
public final class SystemPhoneLife: PhoneLife {
    public let phases: AsyncStream<PhoneScenePhase>
    private let emit: AsyncStream<PhoneScenePhase>.Continuation

    public init() {
        (phases, emit) = AsyncStream.makeStream(of: PhoneScenePhase.self)
    }

    /// The scene of the app changed to `phase`.
    public func send(_ phase: ScenePhase) {
        switch phase {
        case .active: emit.yield(.active)
        case .inactive: emit.yield(.inactive)
        case .background: emit.yield(.background)
        @unknown default: break
        }
    }

    /// `UIApplication.beginBackgroundTask` on iOS, whose end handler calls
    /// `expired` and then ends the task. On macOS: no task.
    public func beginBackground(_ expired: @escaping @MainActor @Sendable () -> Void) -> @MainActor @Sendable () -> Void {
        let task = SystemBackgroundTask()
        #if os(iOS)
        task.begin(expired)
        #endif
        return { task.end() }
    }
}

/// One background task of the system. `end` may be called any number of
/// times, by the app and by the end handler of iOS: the task ends once.
@MainActor
private final class SystemBackgroundTask {
    private var ended = false
    #if os(iOS)
    private var identifier = UIBackgroundTaskIdentifier.invalid

    func begin(_ expired: @escaping @MainActor @Sendable () -> Void) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "bastion.keep") { [self] in
            expired()
            end()
        }
        // iOS gave no time: it will never call the handler, and the app is
        // suspended soon. The connections stop now.
        if identifier == .invalid {
            lifeLog.notice("iOS gave no background time: stopping the connections at once")
            expired()
            end()
        }
    }
    #endif

    func end() {
        guard !ended else { return }
        ended = true
        #if os(iOS)
        if identifier != .invalid { UIApplication.shared.endBackgroundTask(identifier) }
        #endif
    }
}

/// Section 10, row by row, on a `PhoneModel`:
///
/// - Becomes active, the first time: `model.start()` (the pairing first,
///   then each record, 4.6 and 10). Each later time: `model.takeUpPairing()`
///   first; then for each host of `model.hosts`: a host whose state is
///   `rejected` or `keyMissing` waits for the owner's button (section 10),
///   and so does the record of a "Pair again" whose `pairing.json` waits; a
///   host that is `disconnected` (stopped) gets `model.start(recordID:)`,
///   also one that shows row 2 (no tailnet) or row 13 (secure storage): its
///   connection stopped, and section 10 lists only `rejected` and
///   `keyMissing` as waiting, so the check of the tailnet and the use of the
///   key run again when the owner comes back; any other host gets
///   `model.probe(recordID:)` (CONTRACTS.md 4.3; an `unverified` host keeps
///   dialing by itself). Then `model.setActive(true, chatID:)` with the chat
///   on screen.
/// - Inactive: nothing.
/// - Goes to the background: no `set_presence`. A background task of
///   `model.life.beginBackground`; after `keep` seconds `model.stop()` (which
///   ends the presence with the socket, and closes the socket of a pairing
///   that keeps its `pairing.json`), then the task ends. When iOS ends the
///   task sooner, its handler calls `model.stop()` at once and ends the
///   task. A return to active before `keep` cancels the wait: no stop, and
///   the task ends.
///
/// Card A1101 (CONTRACTS-11.md 7.4): a talk keeps the app and its
/// connections alive. While a talk runs, a trip to the background starts no
/// task and no wait; both start when the talk ends, so the connections stop
/// `keep` seconds after its end. The audio of the talk keeps the app running
/// meanwhile, and the presence and the notifications go on as in the keep.
///
/// Card A2803 (CONTRACTS-28.md 4.3): a dictation holds the app the same way.
/// `talk` is then the talk and the dictation as one (`PhoneMicUses`).
@MainActor
public final class AppLife {
    let model: PhoneModel
    private var started = false
    private var inBackground = true
    private var trip: BackgroundTrip?
    let keep: TimeInterval
    let wait: @MainActor @Sendable (TimeInterval) async throws -> Void
    /// The talk of the Ideas tab, with the dictation of the chats, or nil.
    let talk: (any PhoneMicUse)?

    /// The life is the one that `model` was made with (`PhoneModel.life`).
    /// `keep` is `Limits.phoneBackgroundKeep` in the app. `wait` is the clock
    /// of the keep: the app sleeps, a test gives one that it ends by hand.
    /// It throws when the wait is cancelled.
    public convenience init(
        model: PhoneModel, keep: TimeInterval = Limits.phoneBackgroundKeep,
        wait: @escaping @MainActor @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.init(model: model, keep: keep, wait: wait, talk: nil)
    }

    /// As the public one, with the talk (and the dictation) that holds the
    /// app awake.
    init(
        model: PhoneModel, keep: TimeInterval = Limits.phoneBackgroundKeep,
        wait: @escaping @MainActor @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        talk: (any PhoneMicUse)?
    ) {
        self.model = model
        self.keep = keep
        self.wait = wait
        self.talk = talk
    }

    /// Follows `model.life.phases` until the stream ends, by the rows above.
    /// `PhoneRoot` runs it in the `task` of its view.
    public func run() async {
        for await phase in model.life.phases {
            switch phase {
            case .inactive:
                break
            case .background:
                inBackground = true
                // Two background phases with no active one between them: one trip.
                beginTrip()
            case .active:
                inBackground = false
                await cancelTrip()
                becomeActive(first: !started)
                started = true
            }
        }
        // The scene is gone: a task that is still open ends, with no stop.
        inBackground = true
        await cancelTrip()
    }

    private func beginTrip() {
        if trip == nil { trip = BackgroundTrip(model: model, life: model.life, keep: keep, wait: wait, talk: talk) }
    }

    private func cancelTrip() async {
        guard let back = trip else { return }
        // A stop that already began finishes before the app starts again.
        await back.cancel()
        if trip === back { trip = nil }
    }

    /// A button press after lock can arrive while the keep is counting down,
    /// while sockets are closing, or before the first scene exists.
    func startForVoice() async {
        await cancelTrip()
        if inBackground { beginTrip() }
        guard talk?.isRunning == true else { return }
        if !started {
            model.start()
            started = true
        } else if let host = model.hosts.first, host.state == .disconnected || host.row == .noTailnet || host.row == .secureStorage {
            model.start(recordID: host.id)
        }
    }

    /// The row "Becomes active" of section 10.
    private func becomeActive(first: Bool) {
        if first {
            model.start()
        } else {
            model.takeUpPairing()
            for host in model.hosts {
                switch host.state {
                case .rejected, .keyMissing:
                    continue
                case .disconnected:
                    model.start(recordID: host.id)
                default:
                    // Rows 2 and 13 stopped the connection with a state of their own.
                    if host.row == .noTailnet || host.row == .secureStorage {
                        model.start(recordID: host.id)
                    } else {
                        model.probe(recordID: host.id)
                    }
                }
            }
        }
        model.setActive(true, chatID: model.chat?.chatID)
    }
}

/// One trip of the app to the background: the task of the system, and the
/// wait of `keep`. It ends in one of three ways, and only one happens: the
/// time runs out, iOS ends the task, or the app comes back (`cancel`). The
/// task ends exactly once, and `stop()` runs at most once.
///
/// Card A1101: with a talk that runs, the wait begins when the talk ends. iOS
/// ending the task during the talk ends only the task: the sound of the talk
/// holds the app. The keep then takes a new task for its wait. Card A2803:
/// the same with a dictation that runs.
@MainActor
private final class BackgroundTrip {
    private let model: PhoneModel
    private let life: any PhoneLife
    private let keep: TimeInterval
    private let wait: @MainActor @Sendable (TimeInterval) async throws -> Void
    private let talk: (any PhoneMicUse)?
    private var end: (@MainActor @Sendable () -> Void)?
    private var timer: Task<Void, Never>?
    private var stopping: Task<Void, Never>?
    /// True when the way of this trip is chosen.
    private var decided = false
    /// iOS ended the task during a talk, maybe before `beginBackground`
    /// returned: the task that it returned is over.
    private var taskOver = false

    init(
        model: PhoneModel, life: any PhoneLife, keep: TimeInterval, wait: @escaping @MainActor @Sendable (TimeInterval) async throws -> Void,
        talk: (any PhoneMicUse)?
    ) {
        self.model = model
        self.life = life
        self.keep = keep
        self.wait = wait
        self.talk = talk
        takeTask()
        // iOS ended the task before `beginBackground` returned, with no talk.
        if decided {
            endTask()
            return
        }
        if let talk {
            // At once when no talk runs. A trip that ended meanwhile begins nothing.
            talk.onIdle { [weak self] in self?.startKeep() }
        } else {
            startKeep()
        }
    }

    /// A task of the system for this trip. One that iOS ends before
    /// `beginBackground` returns is ended at once and not kept.
    private func takeTask() {
        taskOver = false
        let ending = life.beginBackground { [weak self] in self?.expired() }
        if taskOver {
            ending()
        } else {
            end = ending
        }
    }

    /// iOS ends the task sooner than the app did.
    private func expired() {
        if talk?.isRunning == true {
            taskOver = true
            endTask()
            return
        }
        stopNow()
    }

    /// The wait of `keep`, from now, held by a task of the system.
    private func startKeep() {
        guard !decided else { return }
        if end == nil { takeTask() }
        let (wait, keep) = (wait, keep)
        timer = Task { [weak self] in
            do { try await wait(keep) } catch { return }
            self?.stopNow()
        }
        if decided {
            timer?.cancel()
            endTask()
        }
    }

    /// Ends the task of the system, once.
    private func endTask() {
        guard let end else { return }
        self.end = nil
        end()
    }

    /// The time ran out, or iOS ended the task: `stop()`, then the task ends.
    private func stopNow() {
        guard !decided else { return }
        decided = true
        timer?.cancel()
        stopping = Task { [model] in
            await model.stop()
            // The presence ended with the sockets. Only stored: nothing false is sent.
            model.setActive(false, chatID: nil)
            self.endTask()
        }
    }

    /// The app came back (or its scene ended). Before the way is chosen: the
    /// wait is cancelled and the task ends. After it: waits for the stop that
    /// began, so that the start of the app comes after it.
    func cancel() async {
        if decided {
            await stopping?.value
            return
        }
        decided = true
        timer?.cancel()
        endTask()
    }
}

/// The presence of this phone (7.4): whether the owner uses the app, and
/// the chat on screen.
public struct PhonePresence: Equatable, Sendable {
    public var active: Bool
    public var chatID: String?

    public init(active: Bool, chatID: String?) {
        self.active = active
        self.chatID = chatID
    }
}

extension PhoneModel {
    /// The presence of this phone (7.4): keeps it in `model.presence`, and
    /// calls `sendPresence(on:)` (card A707) for every connection that is
    /// `ready`; a connection that becomes ready later gets it from the event
    /// reader of card A707. Called
    /// when the app becomes active, and by `PhoneRoot` (card A708) when the
    /// chat on screen changes while it is active; never when the app goes to
    /// the background (the end of the socket ends the presence).
    public func setActive(_ active: Bool, chatID: String?) {
        presence = PhonePresence(active: active, chatID: chatID)
        for host in hosts where host.state == .ready {
            guard let connection = connection(ofRecord: host.id) else { continue }
            Task { await self.sendPresence(on: connection) }
        }
    }
}
