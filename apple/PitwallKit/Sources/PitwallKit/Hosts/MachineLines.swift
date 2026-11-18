import Foundation

// Card A801. The lines that the tool `pitwall machine` prints on its
// standard output: one JSON object per line, of four kinds (CONTRACTS-8.md
// 4.5). The Mac app runs the tool (`MachineTool`, card A808) and reads each
// line with `MachineLines.parse`; the sheet "Add a machine" (card A802)
// shows them. PitwallKit builds for iOS too, so the process is not here.
//
// Every value is text that the tool made; what came from the machine was
// cleaned by the tool first (4.1 rule 5). A view shows it as text, never as
// Markdown or a link. The token of a `credential` line is a secret: it is
// never logged, never printed, never shown (4.5, 5.2).

/// One line of the tool, read.
public enum MachineLine: Equatable, Sendable {
    case check(MachineCheck)
    case end(MachineEnd)
    case step(MachineStep)
    case credential(MachineCredential)
}

/// `{"kind":"check",...}`: one check of the probe (the table of 4.4).
public struct MachineCheck: Equatable, Sendable {
    /// The name of the check: `ssh`, `system`, `tailscale`, `tailnet`,
    /// `root`, `disk`, `desktop`, `icloud`, `systemd`, `linger`, `git`,
    /// `gh`, `claude`, `codex`, `opencode`, `curl` or `engine`. A name that
    /// a later tool adds is kept as it is.
    public var name: String
    public var ok: Bool
    /// The install needs it to pass (4.4, "Required").
    public var required: Bool
    /// What was found, for people (a version, "macos arm64").
    public var value: String
    /// What the app shows, for people (the texts of 4.4).
    public var text: String
    /// The one command that fixes it, or empty.
    public var command: String

    public init(name: String, ok: Bool, required: Bool, value: String, text: String, command: String) {
        self.name = name
        self.ok = ok
        self.required = required
        self.value = value
        self.text = text
        self.command = command
    }
}

/// `{"kind":"end",...}`: the last line of a probe.
public struct MachineEnd: Equatable, Sendable {
    /// Every required check passed: "Install" may run (5.5).
    public var ready: Bool
    /// `macos` or `linux` (or what the machine said, cleaned).
    public var os: String
    /// `arm64` or `x86_64`.
    public var arch: String
    /// `Self.HostName` of the machine, cleaned, at most `DEVICE_NAME_MAX`
    /// characters; `machine` when it was empty (4.5).
    public var hostName: String
    /// The first tailnet IPv4 address of the machine (the tailnet rule of
    /// 4.4). The app compares it with the addresses of its records (5.5).
    public var address: String
    /// The build of the Pitwall that is there already, or empty.
    public var engine: String

    public init(ready: Bool, os: String, arch: String, hostName: String, address: String, engine: String) {
        self.ready = ready
        self.os = os
        self.arch = arch
        self.hostName = hostName
        self.address = address
        self.engine = engine
    }
}

/// Where one step of the install stands (5.1).
public enum MachineStepState: String, Equatable, Sendable {
    case run
    case ok
    case fail
}

/// `{"kind":"step",...}`: one step of `install` or `remove` (5.1).
public struct MachineStep: Equatable, Sendable {
    /// `probe`, `root`, `copy`, `install`, `credential` (5.1), or a step of
    /// `remove`.
    public var name: String
    public var state: MachineStepState
    public var text: String
    /// The one command that fixes a failed step, or empty.
    public var command: String

    public init(name: String, state: MachineStepState, text: String, command: String) {
        self.name = name
        self.state = state
        self.text = text
        self.command = command
    }
}

/// `{"kind":"credential",...}`: what `install --device-name` made on the
/// machine (5.1 step 5, 5.2): the record and the token of a new host.
///
/// The token is a secret. `description` and `debugDescription` never hold
/// it, so a log line, a `print` or a failed `#expect` that shows this value
/// shows no token.
public struct MachineCredential: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The name of the new record (`name` of the line).
    public var name: String
    /// The endpoint: "ws://<address>:<port>/v1/socket".
    public var url: URL
    /// The device ID of this app at that host: a `PitwallID`.
    public var deviceID: String
    /// 64 lower-case hex characters.
    public var token: String

    public init(name: String, url: URL, deviceID: String, token: String) {
        self.name = name
        self.url = url
        self.deviceID = deviceID
        self.token = token
    }

    /// The name, the URL and the device ID; never the token.
    public var description: String {
        notBuilt("A801")
    }

    /// As `description`.
    public var debugDescription: String {
        notBuilt("A801")
    }
}

public enum MachineLines {
    /// Reads one line of the standard output of the tool (4.5), with or
    /// without its line end.
    ///
    /// - The line is one JSON object whose `kind` is `check`, `end`, `step`
    ///   or `credential`, with the fields of 4.5, each of its JSON type
    ///   (text, `true`/`false`). A field that the line does not name is
    ///   empty text or false. A field that this app does not know is
    ///   ignored.
    /// - `step.state` is `run`, `ok` or `fail`.
    /// - A `credential` passes only whole: `url` is
    ///   "ws://<host>:<port>/v1/socket" (`Limits.socketPath`), `device_id`
    ///   passes `PitwallID.isValid`, `token` is 64 lower-case hex
    ///   characters, `name` is not empty.
    ///
    /// Anything else gives `nil`: another `kind` (a later tool may add one),
    /// a field of the wrong type, a state that is not one of the three, a
    /// credential that does not pass, text that is not JSON. The caller
    /// ignores such a line; it logs at most its length, never its text (a
    /// broken credential line can hold a token).
    public static func parse(_ line: String) -> MachineLine? {
        notBuilt("A801")
    }
}
