import Foundation
import BastionKit

// Card A1502 (CONTRACTS-15.md 5.3). The extension sends what it kept: it
// dials the first host record as the app does, sends each photo then the
// idea, and closes. When no answer comes within `Limits.shareSendTimeout`,
// the item waits in the shared inbox and the app sends it (4.7).

/// How a send ended.
enum ShareSendOutcome: Equatable, Sendable {
    /// The host answered `save_idea` with the idea as it stores it.
    case sent(BNIdea)
    /// No answer in time, or the host refused (an older host): the item
    /// waits for the app. The reason is for the log.
    case kept(String)
}

/// Sends one shared item to one host record, on a connection of its own.
struct ShareSender: Sendable {
    var keys: any DeviceKeys
    /// The build of this app, sent in `hello`.
    var build: String
    var makeDialer: @Sendable (URL) -> any TransportDialer
    var hasTailnet: @Sendable () -> Bool
    var timing: ConnectionTiming = .standard
    /// From the dial to the answer of `save_idea`.
    var timeout: TimeInterval = Limits.shareSendTimeout

    /// The one of the extension: the device keys of the app in the Keychain
    /// group that both share (5.1), the WebSocket, the tailnet check. The
    /// fixture record of a debug build goes to the fixture host, as in the app.
    @MainActor static func live(for record: HostRecord) -> ShareSender {
        #if DEBUG || targetEnvironment(simulator)
        if record.id == FixtureHost.recordID {
            do {
                return ShareSender(
                    keys: try FixtureHost.keys(), build: PhoneRoot.appBuild, makeDialer: { _ in FixtureDialer() }, hasTailnet: { true })
            } catch {
                shareLog.error("no key for the fixture host: \(String(describing: error), privacy: .public)")
            }
        }
        #endif
        return ShareSender(
            keys: KeychainDeviceKeys(service: PhoneFolder.keychainService), build: PhoneRoot.appBuild, makeDialer: { WebSocketDialer(url: $0) },
            hasTailnet: TailnetCheck.hasTailnetAddress)
    }

    /// Sends `item` with the bytes of its photos (by photo ID) to `record`:
    /// `put_idea_photo` for each photo in order, then `save_idea` (`source`
    /// `shared`, `edited_ms` 0). A `FAILED_PRECONDITION` on the save sends
    /// the photos once more, then the save (4.2). A dial that cannot start
    /// (no tailnet, an address that is no IP: `KeyedHandshake.beforeDial`)
    /// ends at once. The whole send is kept alive with
    /// `performExpiringActivity`, ends after `timeout`, and the connection
    /// is stopped after it in every case.
    func send(_ item: SharedItem, photos: [String: Data], to record: HostRecord) async -> ShareSendOutcome {
        guard let hostID = record.firstHostID, let hex = record.hostKey, let hostKey = KeyProofs.bytes(hex: hex),
            case .webSocket(let url) = record.endpoint
        else { return .kept("the record \(record.id) has no host key") }
        do {
            // The connection would only wait and dial again until the time is over.
            try KeyedHandshake.beforeDial(url, hasTailnet: hasTailnet)
        } catch {
            return .kept("the host cannot be dialed: \(String(describing: error))")
        }
        let credentials = KeyedCredentials(
            deviceID: record.deviceID, build: build, hostRecordID: record.id, account: record.id, hostID: hostID, hostKey: hostKey, keys: keys,
            hasTailnet: hasTailnet)
        let connection = Connection(dialer: makeDialer(url), keyed: credentials, timing: timing)
        await connection.start()
        let outcome = await Self.race(timeout: timeout) { await Self.deliver(item, photos: photos, on: connection) }
        await connection.stop()
        return outcome
    }

    /// The first of `work`, the end of `timeout`, and the end of the time
    /// that iOS gives (`ShareKeepAlive`). `work` is never awaited after
    /// that: a command made after `Connection.stop` never returns, even
    /// cancelled, so the caller stops the connection and goes on.
    static func race(timeout: TimeInterval, _ work: @escaping @Sendable () async -> ShareSendOutcome) async -> ShareSendOutcome {
        let (results, result) = AsyncStream<ShareSendOutcome>.makeStream()
        let worker = Task { result.yield(await work()) }
        let timer = Task {
            do {
                try await Task.sleep(for: .seconds(timeout))
            } catch {
                return
            }
            result.yield(.kept("no answer within \(timeout) seconds"))
        }
        defer {
            worker.cancel()
            timer.cancel()
            result.finish()
        }
        return await ShareKeepAlive.run(expired: { result.yield(.kept("iOS ended the time of the extension")) }) {
            for await first in results { return first }
            return .kept("the send was cancelled")
        }
    }

    /// The commands of one send, in order.
    private static func deliver(_ item: SharedItem, photos: [String: Data], on connection: Connection) async -> ShareSendOutcome {
        do {
            if let refused = try await put(item, photos: photos, on: connection) { return refused }
            var save = BNSaveIdea()
            save.ideaID = item.ideaID
            save.title = item.title
            save.body = item.body
            save.source = "shared"
            save.createdMs = item.createdMs
            save.editedMs = 0
            save.url = item.url
            save.photoIds = item.photos.map(\.photoID)
            var answer = try await connection.run(.saveIdea(save))
            if case .error(let error)? = answer.result, error.code == .failedPrecondition {
                // A photo that the host lost or never got: once more, then the save.
                if let refused = try await put(item, photos: photos, on: connection) { return refused }
                answer = try await connection.run(.saveIdea(save))
            }
            switch answer.result {
            case .idea(let stored)?: return .sent(stored)
            case .error(let error)?: return .kept("save_idea refused: \(error.message)")
            default: return .kept("save_idea answered something else")
            }
        } catch {
            return .kept("the send ended: \(String(describing: error))")
        }
    }

    /// `put_idea_photo` of each photo of `item`; the refusal, or nil when every one was taken.
    private static func put(_ item: SharedItem, photos: [String: Data], on connection: Connection) async throws -> ShareSendOutcome? {
        for photo in item.photos {
            guard let data = photos[photo.photoID] else { return .kept("no bytes for the photo \(photo.photoID)") }
            var put = BNPutIdeaPhoto()
            put.photoID = photo.photoID
            put.ideaID = item.ideaID
            put.mediaType = "image/jpeg"
            put.width = UInt32(clamping: photo.width)
            put.height = UInt32(clamping: photo.height)
            put.data = data
            let answer = try await connection.run(.putIdeaPhoto(put))
            switch answer.result {
            case .ideaPhoto?: continue
            case .error(let error)?: return .kept("put_idea_photo refused: \(error.message)")
            default: return .kept("put_idea_photo answered something else")
            }
        }
        return nil
    }
}

/// Keeps the extension running while it sends: iOS may suspend it as soon
/// as its card closes or the phone locks.
enum ShareKeepAlive {
    /// Runs `work` inside `performExpiringActivity`. When iOS takes the time
    /// back, `expired` is called, and `work` must end soon after.
    static func run<T: Sendable>(expired: @escaping @Sendable () -> Void, _ work: () async -> T) async -> T {
        #if os(iOS)
        let ended = DispatchSemaphore(value: 0)
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Bastion sends a shared idea to your Mac") { isExpired in
            if isExpired {
                expired()
                return
            }
            // The activity lasts as long as this block: it waits, on a queue of
            // the system, until the work is over.
            ended.wait()
        }
        defer { ended.signal() }
        #endif
        return await work()
    }
}
