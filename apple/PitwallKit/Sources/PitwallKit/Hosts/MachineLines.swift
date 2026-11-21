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
public struct MachineCredential: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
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
        "MachineCredential(name: \(name), url: \(url.absoluteString), deviceID: \(deviceID))"
    }

    /// As `description`.
    public var debugDescription: String { description }

    /// `dump` and `Mirror` show no token either.
    public var customMirror: Mirror {
        Mirror(self, children: ["name": name, "url": url, "deviceID": deviceID, "token": "<hidden>"], displayStyle: .struct)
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
        let data = Data(line.utf8)
        let decoder = JSONDecoder()
        guard let kind = try? decoder.decode(Kind.self, from: data) else { return nil }
        switch kind.kind {
        case "check":
            guard let raw = try? decoder.decode(RawCheck.self, from: data) else { return nil }
            return .check(MachineCheck(name: raw.name, ok: raw.ok, required: raw.required, value: raw.value, text: raw.text, command: raw.command))
        case "end":
            guard let raw = try? decoder.decode(RawEnd.self, from: data) else { return nil }
            return .end(
                MachineEnd(ready: raw.ready, os: raw.os, arch: raw.arch, hostName: raw.hostName, address: raw.address, engine: raw.engine))
        case "step":
            guard let raw = try? decoder.decode(RawStep.self, from: data), let state = MachineStepState(rawValue: raw.state) else { return nil }
            return .step(MachineStep(name: raw.name, state: state, text: raw.text, command: raw.command))
        case "credential":
            guard let raw = try? decoder.decode(RawCredential.self, from: data), !raw.name.isEmpty,
                PitwallID.isValid(raw.deviceID), isToken(raw.token), let url = socketURL(raw.url)
            else { return nil }
            return .credential(MachineCredential(name: raw.name, url: url, deviceID: raw.deviceID, token: raw.token))
        default:
            return nil
        }
    }

    /// The rule of `Pairing.addHost`, and no user, query or fragment.
    private static func socketURL(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme == "ws", let host = url.host, !host.isEmpty, let port = url.port, (1...65535).contains(port),
            url.path == Limits.socketPath, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil
        else { return nil }
        return url
    }

    private static func isToken(_ text: String) -> Bool {
        text.utf8.count == 64 && text.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) }
    }

    private struct Kind: Decodable {
        let kind: String
    }

    private struct Keys: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ name: String) { stringValue = name }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// A field that the line does not name is empty or false; one that it
    /// names must have the JSON type (a `null` is a wrong type).
    private static func text(_ c: KeyedDecodingContainer<Keys>, _ key: String) throws -> String {
        let k = Keys(key)
        return c.contains(k) ? try c.decode(String.self, forKey: k) : ""
    }

    private static func flag(_ c: KeyedDecodingContainer<Keys>, _ key: String) throws -> Bool {
        let k = Keys(key)
        return c.contains(k) ? try c.decode(Bool.self, forKey: k) : false
    }

    private struct RawCheck: Decodable {
        let name, value, text, command: String
        let ok, required: Bool
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            name = try MachineLines.text(c, "name")
            value = try MachineLines.text(c, "value")
            text = try MachineLines.text(c, "text")
            command = try MachineLines.text(c, "command")
            ok = try MachineLines.flag(c, "ok")
            required = try MachineLines.flag(c, "required")
        }
    }

    private struct RawEnd: Decodable {
        let os, arch, hostName, address, engine: String
        let ready: Bool
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            os = try MachineLines.text(c, "os")
            arch = try MachineLines.text(c, "arch")
            hostName = try MachineLines.text(c, "host_name")
            address = try MachineLines.text(c, "address")
            engine = try MachineLines.text(c, "engine")
            ready = try MachineLines.flag(c, "ready")
        }
    }

    private struct RawStep: Decodable {
        let name, state, text, command: String
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            name = try MachineLines.text(c, "name")
            state = try MachineLines.text(c, "state")
            text = try MachineLines.text(c, "text")
            command = try MachineLines.text(c, "command")
        }
    }

    private struct RawCredential: Decodable {
        let name, url, deviceID, token: String
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            name = try MachineLines.text(c, "name")
            url = try MachineLines.text(c, "url")
            deviceID = try MachineLines.text(c, "device_id")
            token = try MachineLines.text(c, "token")
        }
    }
}
