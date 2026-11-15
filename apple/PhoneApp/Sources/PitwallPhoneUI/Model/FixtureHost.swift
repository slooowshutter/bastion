import Foundation
import PitwallKit

// Card A715. Fixture mode (CONTRACTS-7.md 9.3): `--fixture` gives `PhoneModel`
// one record, `fixture`, and a dialer whose transport answers as a host of
// protocol 2 from the sample data of card A701 (`SamplePhoneData.swift`). The
// connection is keyed, as every connection of the phone, so the fixture runs
// the same path as a real host.

#if DEBUG || targetEnvironment(simulator)
// Compiled only where `--fixture` is read (`PhoneRoot.readsArguments`): a
// release build for a phone holds no fixture and no fixture key.

/// The fixture host: its record, its keys and its folder.
enum FixtureHost {
    /// The ID of the one record of fixture mode.
    static let recordID = "fixture"
    /// The `host_id` of the pair `host` of `tests/fixtures/keys/vectors.json`.
    static let hostID = "3f2b8c1e-5d4a-4e6f-9b7c-2a1d0e9f8c7b"
    /// The public key of that pair (65 bytes, SEC1 uncompressed), as hex: the
    /// `hostKey` of the record.
    static let hostKeyHex =
        "045f43d109913a1ba33c4d88ec0aa87aa86757fb23ae7463a70ee15770c1c407a4"
        + "8347636f4913b029366536b5e886c7b4142492f4776eb5e1da68cb8b3f4b2c5e"
    /// The private scalar of that pair, as hex: the fixture signs its
    /// `key_challenge` with it. A test key, public in the repository.
    static let hostScalarHex = "d7f41ea14de2689ecbdbe2e9fa9d83ae8cc3999bf67aad87109736ed584b8a2a"
    /// Where the record points: `127.0.0.1:<PORT_STABLE>`. Nothing listens
    /// there; `FixtureDialer` never opens a socket.
    static let endpoint = URL(string: "ws://127.0.0.1:\(Limits.portStable)\(Limits.socketPath)")

    /// The record `fixture`: name "Home Mac", short name "Home", color
    /// "#4ade80" (`PhoneMachine.home`), the endpoint above, the device ID
    /// "00000000-0000-4000-8000-000000000001", `firstHostID` = `hostID` and
    /// `hostKey` = `hostKeyHex`.
    static var record: HostRecord {
        notBuilt("A715")
    }

    /// `MemoryDeviceKeys` with a key under `recordID`. The fixture host takes
    /// any `key_proof`.
    static func keys() throws -> MemoryDeviceKeys {
        notBuilt("A715")
    }

    /// Where the app keeps the folder of fixture mode: a temporary folder,
    /// never Application Support.
    static let parent = FileManager.default.temporaryDirectory.appendingPathComponent("pitwall-fixture")

    /// The folder `<parent>/fixture`: what an older start left there is
    /// removed first, then the folder is made with a `hosts.json` that holds
    /// `record` alone, and no `pairing.json`. The folder of a `PhoneModel` of
    /// fixture mode. The app passes `parent`; tests a temp folder.
    static func folder(in parent: URL) throws -> PhoneFolder {
        notBuilt("A715")
    }
}

/// A `TransportDialer` whose transport answers as a host of protocol 2 from
/// the sample data of card A701 (9.3). Exactly this, and nothing more:
///
/// - Keyed `hello`: a `key_challenge` signed with `hostScalarHex` that lists
///   `127.0.0.1` in `addresses`. Any `key_proof`: a `welcome` of protocol 2,
///   host name "Home Mac". `ping`: `pong`. Each command gets the result
///   that PitwallKit expects for it: `send_prompt` a `prompt { prompt_id,
///   ACCEPTED }`, `read_events` an empty page of `events`, every other
///   command of the phone (`interrupt_chat`, `answer_approval`,
///   `set_presence`, `resize_terminal`) `done`.
/// - `host`: a reset whose snapshot holds the organization
///   `PhoneSample.organization`, one project, and one ready workspace for
///   each of `PhoneSample.workspaces` with its `id`, `name` and `branch`,
///   all on this one host (one record holds one machine, so the Work Mac
///   rows of the sample show Home Mac). Each workspace has one chat, ID
///   "chat-<workspace id>", whose record gives the state of the sample:
///   `needsYou`: `pending_approvals` 1; `working`: state `RUNNING`;
///   `unread`: `last_seq` 1; `idle` and `failed`: `last_seq` 0, idle (the
///   phone shows "failed" only for a chat that it watched, 9.1, so the
///   Scaleway row shows idle). The workspace `PhoneSample.chatWorkspace` has
///   in its place the three chats of `PhoneChatSample.tabs` (IDs and titles
///   of the tabs; the first waits for an approval, the second runs). The
///   terminals of `PhoneTerminalSample.tabs` (IDs and titles), on that
///   workspace, 80 by 24.
/// - `session:<chat>`: a reset with the record of the chat; for the first
///   tab also the approval of the sample (`Bash`, the command of
///   `PhoneChatSample`, options `ALLOW_ONCE` and `DENY`). Another chat:
///   `stream_error` `NOT_FOUND`.
/// - `term:<id>`: a reset of 80 by 24; for the first terminal tab its
///   snapshot is the bytes of `PhoneTerminalSample.bytes`. Another ID:
///   `stream_error` `NOT_FOUND`.
///
/// Its `endpoint` is `FixtureHost.endpoint`.
struct FixtureDialer: TransportDialer {
    init() {}

    var endpoint: URL? { FixtureHost.endpoint }

    func dial() async throws -> any Transport {
        notBuilt("A715")
    }
}
#endif
