import PitwallKit
import SwiftUI

#if os(iOS)
import UIKit
#endif

// Card A721. The life of the app on iOS (CONTRACTS-7.md section 10) and the
// presence of the phone (7.4): `AppLife` drives `PhoneModel` (card A707)
// through `start`, `stop`, `probe` and `setActive(_:chatID:)`. Everything of
// UIKit is behind `#if os(iOS)`, behind the seam `PhoneLife`, which the tests
// on macOS fill with their own.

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
        notBuilt("A721")
    }

    /// `UIApplication.beginBackgroundTask` on iOS, whose end handler calls
    /// `expired` and then ends the task. On macOS: no task.
    public func beginBackground(_ expired: @escaping @MainActor @Sendable () -> Void) -> @MainActor @Sendable () -> Void {
        notBuilt("A721")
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
@MainActor
public final class AppLife {
    let model: PhoneModel
    let keep: TimeInterval

    /// The life is the one that `model` was made with (`PhoneModel.life`).
    /// `keep` is `Limits.phoneBackgroundKeep` in the app; tests pass a short one.
    public init(model: PhoneModel, keep: TimeInterval = Limits.phoneBackgroundKeep) {
        self.model = model
        self.keep = keep
    }

    /// Follows `model.life.phases` until the stream ends, by the rows above.
    /// `PhoneRoot` runs it in the `task` of its view.
    public func run() async {
        notBuilt("A721")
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
        notBuilt("A721")
    }
}
