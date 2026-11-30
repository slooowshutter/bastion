import Foundation
import BastionKit
import os

#if os(iOS)
import UIKit
#endif

// Card A719. Push on the phone (CONTRACTS-7.md 7.3): when the build allows push
// (the key `BastionPush` of `Info.plist` is `YES`) and the owner allowed
// notifications, the phone gives its push token to each paired host
// (`register_push`) at each connection of version 2, and takes it back
// (`remove_push`) when the owner turned notifications off. A push that arrives
// is handled by `LocalNotifier` (card A710): this file adds no second path to
// answer an approval, and no delegate.
//
// The token is a secret of the phone: it lives in memory only, and no line of
// the log holds more of it than `PushHandler.inLog` (its first 8 characters).

private let pushLog = Logger(subsystem: "com.marclamy.bastion", category: "push")

/// Asks iOS for a push token. On the phone `SystemPhoneRemoteRegistration`;
/// tests give their own, so `UIApplication` is never called outside iOS.
@MainActor
public protocol PhoneRemoteRegistration: AnyObject {
    /// `registerForRemoteNotifications`. iOS answers later, in the app
    /// delegate of the app target, which calls `PhoneRoot.pushTokenArrived`.
    func register()
}

#if os(iOS)
/// The registration of iOS. Made only when the build allows push.
@MainActor
public final class SystemPhoneRemoteRegistration: PhoneRemoteRegistration {
    public init() {}

    public func register() {
        UIApplication.shared.registerForRemoteNotifications()
    }
}
#endif

/// What this phone told one connection of a host, so it tells it once.
enum PushSent: Equatable {
    case registered(String)
    case removed
}

/// The push token of the phone, and what each host knows of it.
///
/// - Nothing at all while `enabled` is false: no call to iOS, no command, no log.
/// - A token is sent only when the owner allowed notifications (read through
///   `permission`, never asked here: card A710 owns that moment), to a host
///   whose connection is `ready` and speaks version 2.
/// - Each connection is told when it becomes ready (the hook
///   `PhoneModel.connectionReady`), and again when the token changes. A host
///   that refuses is logged and left: no retry on that connection, and the
///   other hosts are not touched.
/// - The owner turned notifications off: `remove_push` to each such host.
///   "Not asked yet" sends nothing.
@MainActor
public final class PushHandler {
    /// The handler that began last: where `PhoneRoot.pushTokenArrived` goes,
    /// whichever launch made it.
    static weak var active: PushHandler?

    let model: PhoneModel
    let enabled: Bool
    let environment: BNPushEnvironment
    let topic: String
    let permission: @MainActor () async -> PhoneNotificationPermission
    let remote: (any PhoneRemoteRegistration)?
    let lines: (@MainActor (String) -> Void)?
    /// The token as lower-case hex. Memory only.
    var token: String?
    var asked = false
    var begun = false
    var settling = false
    var again = false
    /// By record: what its current connection was told. Cleared at each new
    /// connection, and for a record that is not `ready`.
    var sent: [String: PushSent] = [:]

    /// - `enabled`: the flag of the build (`isEnabled`). False: this object
    ///   does nothing.
    /// - `environment`: `signedEnvironment` on the phone.
    /// - `topic`: the bundle identifier of the running app (7.3).
    /// - `permission`: the permission of notifications now, without asking.
    /// - `remote`: how to ask iOS for a token; nil when there is no iOS.
    /// - `lines`: each log line of this card, for a test.
    public init(
        model: PhoneModel, enabled: Bool, environment: BNPushEnvironment, topic: String,
        permission: @escaping @MainActor () async -> PhoneNotificationPermission, remote: (any PhoneRemoteRegistration)?,
        lines: (@MainActor (String) -> Void)? = nil
    ) {
        self.model = model
        self.enabled = enabled
        self.environment = environment
        self.topic = topic
        self.permission = permission
        self.remote = remote
        self.lines = lines
    }

    /// True when the value of the `Info.plist` key `BastionPush` is `YES`
    /// (as text or as a boolean). Anything else, or no key: false.
    public nonisolated static func isEnabled(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        return (value as? String) == "YES"
    }

    /// A token for a log line: its first 8 characters when it has 32 or
    /// more, else only its length, as the host logs it (7.3).
    nonisolated static func inLog(_ token: String) -> String {
        token.count >= 32 ? "\(token.prefix(8))…" : "(\(token.count) characters)"
    }

    /// The device token that iOS gave, as lower-case hex.
    nonisolated static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    /// One log line of this card: to the log, and to `lines` for a test.
    func log(_ text: String, error: Bool = false) {
        if error { pushLog.error("\(text, privacy: .private)") } else { pushLog.info("\(text, privacy: .public)") }
        lines?(text)
    }
}

// MARK: How the app is signed (7.3: the environment)

extension PushHandler {
    /// `SANDBOX` for the Simulator and for a profile whose `aps-environment` is
    /// `development`; else `PRODUCTION` (an App Store or TestFlight build has no
    /// profile, or one with `production`). `profile` is the file
    /// `embedded.mobileprovision`: a signed container that holds an XML plist.
    /// Bytes that hold no such plist read as no profile.
    nonisolated static func environment(profile: Data?, simulator: Bool) -> BNPushEnvironment {
        if simulator { return .sandbox }
        guard let profile, let text = String(data: profile, encoding: .isoLatin1), let start = text.range(of: "<?xml"),
            let end = text.range(of: "</plist>", range: start.lowerBound..<text.endIndex),
            let xml = String(text[start.lowerBound..<end.upperBound]).data(using: .isoLatin1),
            let plist = try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any],
            let entitlements = plist["Entitlements"] as? [String: Any]
        else { return .production }
        return entitlements["aps-environment"] as? String == "development" ? .sandbox : .production
    }

    /// The environment of this app as it is signed. Reads the profile only on iOS.
    static func signedEnvironment() -> BNPushEnvironment {
        #if os(iOS)
        #if targetEnvironment(simulator)
        return environment(profile: nil, simulator: true)
        #else
        let profile = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision").flatMap { FileManager.default.contents(atPath: $0) }
        return environment(profile: profile, simulator: false)
        #endif
        #else
        return environment(profile: nil, simulator: false)
        #endif
    }
}

// MARK: Following the model

extension PushHandler {
    /// Once, at the start of the app: takes the hook of the model, so each
    /// connection that becomes ready is told, and settles. Nothing when push
    /// is off in this build.
    public func begin() {
        guard enabled, !begun else { return }
        begun = true
        Self.active = self
        model.connectionReady = { [weak self] recordID in self?.connectionReady(recordID) }
        settle()
    }

    /// A new connection of `recordID`: it is told whatever the one before was.
    private func connectionReady(_ recordID: String) {
        sent[recordID] = nil
        settle()
    }

    /// The device token that iOS gave (the app delegate of the app target
    /// calls it through `PhoneRoot.pushTokenArrived`). Empty data is no
    /// token. A new token is told to each host that is ready.
    public func tokenArrived(_ data: Data) {
        guard enabled, !data.isEmpty else { return }
        let value = Self.hex(data)
        guard value != token else { return }
        token = value
        log("a push token arrived: \(Self.inLog(value))")
        settle()
    }

    /// iOS could not give a token. Logged with a short text, and asked again
    /// the next time the permission is read (the app becoming active).
    public func registrationFailed(_ error: any Error) {
        guard enabled else { return }
        asked = false
        log("iOS gave no push token: \(Self.shortText(String(describing: error)))", error: true)
    }

    /// The permission of notifications may have changed, or the app became
    /// active (`LocalNotifier` read it again): settles.
    public func permissionChanged() {
        guard enabled, begun else { return }
        settle()
    }

    /// One pass at a time; a change that comes during a pass makes one more.
    private func settle() {
        guard enabled else { return }
        if settling {
            again = true
            return
        }
        settling = true
        Task {
            repeat {
                again = false
                await pass()
            } while again
            settling = false
        }
    }

    /// Text of an error for a log line: at most 60 characters, with every run
    /// of 9 or more hex characters taken out, so no token is ever in it.
    nonisolated static func shortText(_ text: String) -> String {
        String(text.replacingOccurrences(of: "[0-9a-fA-F]{9,}", with: "…", options: .regularExpression).prefix(60))
    }
}

// MARK: One pass

extension PushHandler {
    /// What a host should be told now: its token, its removal, or nothing.
    private func wanted(_ permission: PhoneNotificationPermission) -> PushSent? {
        switch permission {
        case .allowed: token.map(PushSent.registered)
        case .denied: PushSent.removed
        case .notAsked: nil
        }
    }

    private func pass() async {
        let now = await permission()
        switch now {
        case .allowed:
            // Asks iOS for the token once; the app delegate hands it back.
            if token == nil, !asked, let remote {
                asked = true
                remote.register()
            }
        case .denied:
            // Push is off: the token is forgotten, and asked for again if the owner allows it later.
            token = nil
            asked = false
        case .notAsked:
            break
        }
        let hosts = model.hosts
        let ready = Set(hosts.filter { $0.state == .ready }.map(\.id))
        sent = sent.filter { ready.contains($0.key) }
        guard let want = wanted(now) else { return }
        for host in hosts where ready.contains(host.id) && sent[host.id] != want {
            // Marked before the send, so a second pass does not send it twice.
            sent[host.id] = want
            guard let connection = model.connection(ofRecord: host.id) else { continue }
            send(want, on: connection)
        }
    }

    /// One command on one connection, beside the others: a host that is slow
    /// or refuses holds nothing back. A host of version 1 is told nothing.
    private func send(_ what: PushSent, on connection: Connection) {
        let environment = environment
        let topic = topic
        Task {
            guard await connection.connectionVersion == 2 else { return }
            do {
                switch what {
                case .registered(let token):
                    try await connection.registerPush(token: token, environment: environment, topic: topic)
                case .removed:
                    try await connection.removePush()
                }
            } catch let error as CommandError {
                // The text of a host is cut short and kept private (7.3: it never holds the token).
                log("a host refused the push command: \(error.code) \(Self.shortText(error.message))", error: true)
            } catch ConnectionError.stopped {
                log("a push command was stopped with its connection")
            } catch {
                log("a push command failed: \(Self.shortText(String(describing: error)))", error: true)
            }
        }
    }
}
