import Foundation
import PitwallKit

// Card A808. The tool `pitwall machine` run as a child process of the Mac
// app (CONTRACTS-8.md 4.1, 4.5, 5.5, D2). The install logic is in the tool,
// in one place; the app only starts it, reads its lines with
// `MachineLines.parse` (card A801), and shows them (card A802). `Process`
// lives here, not in PitwallKit, which builds for iOS too.
//
// The standard output of the tool carries the `credential` line of an
// install, whose token is a secret (5.2): this file never logs a line of
// the standard output, never a token, never the text of a line that does
// not read. The standard error of the tool is the log of the tool: it goes
// to the log of the app.

/// One run of `pitwall machine` that the app makes. Test options (4.1 rule
/// 7) are for tests and `deploy-host.sh`: the app never passes them.
public enum MachineCommand: Hashable, Sendable {
    /// `pitwall machine probe <sshName> [--update]`.
    case probe(sshName: String, update: Bool)
    /// `pitwall machine install <sshName> [--update] [--device-name <name>]`.
    /// A machine that has a record already gets `--update` and no device
    /// name (5.5).
    case install(sshName: String, update: Bool, deviceName: String?)
    /// `pitwall machine remove <sshName>`.
    case remove(sshName: String)

    /// The arguments of the tool, in this order: `machine`, the verb, the
    /// SSH name, then `--update` when asked, then `--device-name` and the
    /// name when given. Each value is one argument: no shell reads them.
    public var arguments: [String] {
        notBuilt("A808")
    }
}

public enum MachineToolError: Error, Equatable, Sendable {
    /// The program did not start (it is not there, or not a program): the
    /// cause as the system gave it.
    case cannotStart(String)
    /// The tool ended with a status that is not 0: the probe was not ready,
    /// or a step failed (4.5). Its lines came before this.
    case exited(status: Int32)
}

/// Runs the tool. A value is cheap; it holds no process between two runs.
public final class MachineTool: Sendable {
    /// The program `pitwall` of the app bundle (`Contents/Helpers/pitwall`,
    /// `AppConfig.toolPath`), or a script in a test.
    public let program: URL
    private let log: @Sendable (String) -> Void

    /// `log` gets the lines of the standard error of the tool, one at a
    /// time, and one line of this file for a start, an end with its status,
    /// and each line of the standard output that does not read (its length
    /// only). Never a line of the standard output itself.
    public init(program: URL, log: @escaping @Sendable (String) -> Void = { MachineTool.systemLog($0) }) {
        self.program = program
        self.log = log
    }

    /// Starts `program` with `command.arguments`, with no standard input
    /// (`/dev/null`) and the environment of the app, and gives each line of
    /// its standard output, read with `MachineLines.parse`, in order, as
    /// soon as it is whole. A line that does not read is left out (and
    /// logged by its length). The stream ends after the last line: with no
    /// error for the status 0, with `MachineToolError.exited(status:)` for
    /// another status, and with `.cannotStart` when the program does not
    /// start. Cancelling the task that reads the stream ends the process
    /// (`terminate`) and the stream.
    public func run(_ command: MachineCommand) -> AsyncThrowingStream<MachineLine, any Error> {
        notBuilt("A808")
    }

    /// The log of the app for the tool: `os.Logger` with the subsystem of
    /// the app and the category "machine", each text `.public` (it holds no
    /// secret: see `init`).
    public static func systemLog(_ text: String) {
        notBuilt("A808")
    }
}
