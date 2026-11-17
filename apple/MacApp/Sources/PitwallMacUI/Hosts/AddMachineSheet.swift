import AppKit
import PitwallKit

// Card A802. The sheet "Add a machine…" of the host menu (CONTRACTS-8.md
// 5.5): one field "SSH name", "Check" (the probe), the list of checks with
// the text and the command of each, a "Copy" button for each failing one,
// "Install" when the machine is ready, the steps live, and at the end the
// record and its token from the `credential` line (`Pairing.addMachine`),
// then the hint to log in to Claude there. The tool runs through
// `MachineTool` (card A808); its lines are `MachineLine` (card A801).
//
// Every text of a line comes from the tool and is shown as text, never as
// Markdown or a link. The token never reaches the model, a view or a log:
// only `Pairing.addMachine` gets it.

/// One check of the probe as the sheet shows it (4.4, 4.5).
public struct AddMachineRow: Equatable, Sendable, Identifiable {
    /// The name of the check.
    public var id: String
    public var ok: Bool
    public var required: Bool
    /// The `text` of the check, or its `value` when the text is empty.
    public var text: String
    /// The one command, or empty.
    public var command: String
    /// A failing check with a command has "Copy".
    public var showsCopy: Bool

    public init(id: String, ok: Bool, required: Bool, text: String, command: String, showsCopy: Bool) {
        self.id = id
        self.ok = ok
        self.required = required
        self.text = text
        self.command = command
        self.showsCopy = showsCopy
    }
}

/// What the sheet shows. The controller makes it; the view only draws it.
public struct AddMachineModel: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// The owner types the SSH name.
        case editing
        /// The probe runs.
        case checking
        /// The probe ended: `end` says whether the machine is ready.
        case checked
        /// The install runs: `steps` grow.
        case installing
        /// The install ended and the record is there (`record`).
        case installed
        /// The tool failed: `error` says why.
        case failed
    }

    public var sshName = ""
    public var phase = Phase.editing
    /// The check lines of the last probe, in the order of the tool.
    public var checks: [MachineCheck] = []
    /// The end line of the last probe.
    public var end: MachineEnd?
    /// The step lines of the install: one entry for each step name, its
    /// last state.
    public var steps: [MachineStep] = []
    /// The record of this machine when the app has one already (the same
    /// address, `Pairing.machineRecord`): the install is an update (5.5).
    public var existing: HostRecord?
    /// The record that the install added, or the one it updated.
    public var record: HostRecord?
    /// Why the tool failed, for people. Empty: it did not.
    public var error = ""

    public init() {}

    /// Folds one line of the tool into the model: a check is added (a
    /// second probe starts the list again: `checking` clears it), an end
    /// is kept, a step replaces the entry of its name or is added. A
    /// `credential` changes nothing here: the controller hands it to
    /// `Pairing.addMachine`.
    public mutating func apply(_ line: MachineLine) {
        notBuilt("A802")
    }

    /// One row for each check, in order (`AddMachineRow`).
    public var rows: [AddMachineRow] {
        notBuilt("A802")
    }

    /// "Check" is on: an SSH name that is not empty after trimming spaces,
    /// and no run of the tool (`checking`, `installing`).
    public var canCheck: Bool {
        notBuilt("A802")
    }

    /// "Install" is on only after a probe whose `end` is `ready`, while
    /// nothing runs, and before an install ended (5.5: "Install" when
    /// ready).
    public var canInstall: Bool {
        notBuilt("A802")
    }

    /// The command of "Install": `install --update` with no device name
    /// for a machine that has a record (`existing`), else `install
    /// --device-name <deviceName>` (5.5).
    public func installCommand(deviceName: String) -> MachineCommand {
        notBuilt("A802")
    }

    /// After the install: "Log in to Claude in a terminal of <name>: run
    /// `claude` and follow its login." with the name of `record`. Empty
    /// before (5.5).
    public var loginHint: String {
        notBuilt("A802")
    }
}

/// What the owner did in the sheet. The view sends it and changes nothing.
public enum AddMachineAction: Equatable, Sendable {
    case typed(String)
    case check
    case install
    /// "Copy" of a row: its command.
    case copy(String)
    /// The button of the login hint: a terminal on the new host.
    case openTerminal
    case close
}

public enum AddMachineID {
    public static let heading = "addMachine.heading"
    public static let name = "addMachine.name"
    public static let check = "addMachine.check"
    public static let install = "addMachine.install"
    public static func row(_ check: String) -> String { "addMachine.row.\(check)" }
    public static func command(_ check: String) -> String { "addMachine.command.\(check)" }
    public static func copy(_ check: String) -> String { "addMachine.copy.\(check)" }
    public static func step(_ name: String) -> String { "addMachine.step.\(name)" }
    public static let problem = "addMachine.problem"
    public static let loginHint = "addMachine.loginHint"
    public static let openTerminal = "addMachine.openTerminal"
    public static let close = "addMachine.close"
}

/// The sheet: a view of `AddMachineSheet.size`, in the look of the other
/// sheets (`Theme.Sheet`, `Theme.Color`). "Dumb": a click or a typed
/// character sends an action through `onAction`; the model decides. Every
/// button is an `NSControl` with its identifier of `AddMachineID`; "Check"
/// and "Install" are enabled as `canCheck` and `canInstall` say. The list
/// of checks scrolls inside the sheet. The view lays out with no window.
@MainActor
public final class AddMachineSheet: NSView {
    /// Its size, for the overlay of the window.
    public static var size: NSSize {
        notBuilt("A802")
    }

    public var model: AddMachineModel
    public var onAction: ((AddMachineAction) -> Void)?

    public init(model: AddMachineModel) {
        notBuilt("A802")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("this view is made in code")
    }
}

/// Runs the sheet: the tool, the lines, the record (5.5).
@MainActor
public final class AddMachineController {
    /// Starts one run of the tool and gives its lines (`MachineTool.run`).
    public typealias Run = @MainActor (MachineCommand) -> AsyncThrowingStream<MachineLine, any Error>

    public private(set) var model = AddMachineModel()
    /// Called after each change of `model`.
    public var changed: @MainActor () -> Void = {}
    /// A record that an install added or updated: the app connects to it
    /// (card A806).
    public var added: @MainActor (HostRecord) -> Void = { _ in }
    /// Opens a terminal on a host (the button of the login hint).
    public var openTerminal: @MainActor (HostRecord) -> Void = { _ in }
    /// Puts a command on the pasteboard ("Copy"). The default is the
    /// general pasteboard.
    public var copy: @MainActor (String) -> Void = { AddMachineController.copyToPasteboard($0) }

    /// `hostsFile` and `tokens`: where `Pairing.addMachine` writes.
    /// `deviceName`: the name of this Mac for `--device-name`. `run`: the
    /// tool (a test gives scripted lines).
    public init(hostsFile: URL, tokens: any TokenStore, deviceName: String, run: @escaping Run) {
        notBuilt("A802")
    }

    /// The field: the model takes the text, and a probe of an earlier name
    /// is forgotten (`editing`).
    public func setName(_ name: String) {
        notBuilt("A802")
    }

    /// "Check": `probe <sshName>`, its lines into the model as they come.
    /// When its `end` names the address of a record of the app
    /// (`Pairing.machineRecord` with the records of `hostsFile`), that
    /// record is `existing`, and the probe runs once more with `--update`,
    /// whose lines replace the first ones (4.1 rule 9: an update requires
    /// fewer checks). A status that is not 0 is not an error here: the
    /// checks say why the machine is not ready. A tool that does not start
    /// is `failed` with its cause.
    public func check() async {
        notBuilt("A802")
    }

    /// "Install", only when `canInstall`: `installCommand(deviceName:)`,
    /// the steps into the model as they come. A `credential` line goes to
    /// `Pairing.addMachine` (the token first, then the record) and the
    /// record to `added`; an update has no credential and keeps the record
    /// as it is, which goes to `added` too. Then `installed`, with the
    /// login hint. A failed step, or a status that is not 0, is `failed`:
    /// the steps show which; what the earlier steps made stays, and a
    /// second install goes on from it (5.1).
    public func install() async {
        notBuilt("A802")
    }

    /// The actions of the view.
    public func send(_ action: AddMachineAction) {
        notBuilt("A802")
    }

    /// The general pasteboard, as text.
    public static func copyToPasteboard(_ text: String) {
        notBuilt("A802")
    }
}
