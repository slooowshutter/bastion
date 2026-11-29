import Foundation
import Observation
import BastionKit
import os

// Part 20 (CONTRACTS-8.md 20.4). The Network sheet's tailnet of each paired
// Mac: read with `read_tailnet` when the sheet opens and when a Mac connects
// while it shows, and tested with `test_link`, one device at a time (the
// host runs one test at a time). The order is the kit's `TailnetSpeed`, the
// same as the Mac's Settings → Network.

private let networkLogger = Logger(subsystem: "com.marclamy.bastion", category: "network")

@MainActor
@Observable
final class PhoneNetwork {
    private(set) var entries: [String: TailnetSpeed] = [:]

    /// One command on the connection of a record, and its result (`Connection.run`).
    @ObservationIgnored let run: @MainActor (_ recordID: String, _ body: BNCommand.OneOf_Body) async throws -> BNCommandResult
    /// Whether each record was connected at the last look.
    @ObservationIgnored private var connected: [String: Bool] = [:]
    /// The sheet shows: a Mac that connects is read.
    @ObservationIgnored var shows = false

    init(run: @escaping @MainActor (_ recordID: String, _ body: BNCommand.OneOf_Body) async throws -> BNCommandResult) {
        self.run = run
    }

    /// The phone's: its model's connections.
    static func live(_ model: PhoneModel) -> PhoneNetwork {
        PhoneNetwork(run: { [weak model] recordID, body in
            guard let connection = model?.connection(ofRecord: recordID) else { throw IdeasError.noHost }
            return try await connection.run(body)
        })
    }

    /// The pictures': these entries, nothing sent.
    static func sample(_ entries: [String: TailnetSpeed]) -> PhoneNetwork {
        let store = PhoneNetwork(run: { _, _ in throw IdeasError.noHost })
        store.entries = entries
        return store
    }

    func entry(_ recordID: String) -> TailnetSpeed {
        entries[recordID] ?? TailnetSpeed()
    }

    /// The records as they are now: one that left is dropped; one that connects while the sheet shows is read.
    func follow(_ machines: [PhoneMachineRow]) {
        let ids = Set(machines.map(\.recordID))
        for recordID in entries.keys where !ids.contains(recordID) { entries[recordID] = nil }
        for recordID in connected.keys where !ids.contains(recordID) { connected[recordID] = nil }
        for mac in machines {
            let isConnected = mac.link == .connected
            let was = connected[mac.recordID]
            connected[mac.recordID] = isConnected
            if isConnected, was == false, shows { read(mac.recordID) }
        }
    }

    /// The sheet opened: each connected Mac is read now.
    func readAll(_ machines: [PhoneMachineRow]) {
        for mac in machines where mac.link == .connected { read(mac.recordID) }
    }

    func read(_ recordID: String) {
        guard !entry(recordID).reading else { return }
        change(recordID) { $0.reading = true }
        Task { @MainActor in
            do {
                let result = try await run(recordID, .readTailnet(BNReadTailnet()))
                switch result.result {
                case .tailnet(let tailnet)?:
                    change(recordID) {
                        $0.tailnet = tailnet
                        $0.error = nil
                    }
                case .error(let error)?: readFailed(recordID, error.message)
                default: readFailed(recordID, IdeasError.unexpected.description)
                }
            } catch {
                readFailed(recordID, String(describing: error))
            }
            change(recordID) { $0.reading = false }
        }
    }

    /// Tests one device now, or after the test that runs.
    func test(_ recordID: String, address: String) {
        change(recordID) { $0.ask(address) }
        next(recordID)
    }

    /// "Test all": every online device, one after the other.
    func testAll(_ recordID: String) {
        change(recordID) { $0.askAll() }
        next(recordID)
    }

    /// The tests that wait are dropped; the one that runs ends on the host.
    func stop(_ recordID: String) {
        change(recordID) { $0.stop() }
    }

    private func next(_ recordID: String) {
        var entry = self.entry(recordID)
        guard let address = entry.next() else { return }
        entries[recordID] = entry
        var ask = BNTestLink()
        ask.address = address
        Task { @MainActor in
            var test: BNLinkTest?
            var failure: String?
            do {
                let result = try await run(recordID, .testLink(ask))
                switch result.result {
                case .linkTest(let done)?: test = done
                case .error(let error)?: failure = error.message
                default: failure = IdeasError.unexpected.description
                }
            } catch {
                failure = String(describing: error)
            }
            if let failure { networkLogger.error("a link was not tested: \(failure, privacy: .public)") }
            // The Mac left the phone while its test ran: nothing to show it on.
            guard entries[recordID] != nil else { return }
            var over = false
            change(recordID) { over = $0.ended(address, test: test, failure: failure) }
            if over { read(recordID) } else { next(recordID) }
        }
    }

    private func readFailed(_ recordID: String, _ text: String) {
        networkLogger.error("the tailnet of a Mac was not read: \(text, privacy: .public)")
        change(recordID) { $0.error = text }
    }

    private func change(_ recordID: String, _ edit: (inout TailnetSpeed) -> Void) {
        var entry = self.entry(recordID)
        edit(&entry)
        if entries[recordID] != entry { entries[recordID] = entry }
    }
}
