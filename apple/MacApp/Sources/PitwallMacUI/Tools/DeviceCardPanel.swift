import AppKit
import PitwallKit

// Card A406. The card of a device request on this Mac (CONTRACTS-4.md 14.4
// rules 7 and 8): a panel above the other windows, also when the app is not
// in front, that never takes the keyboard. Its texts are host data: shown,
// never run. Every color, size and font comes from `Theme`.

public enum DeviceCardID {
    /// The host dot and the short name of the host.
    public static let host = "device.host"
    public static let chat = "device.chat"
    public static let workspace = "device.workspace"
    public static let agent = "device.agent"
    /// The whole command, escaped (`DeviceCard.shownCommand`), in a
    /// monospace font in a scroll view: never cut.
    public static let command = "device.command"
    /// "<n> bytes · <m> lines".
    public static let size = "device.size"
    public static let folder = "device.folder"
    /// "Time limit: <n> seconds".
    public static let timeLimit = "device.timeLimit"
    /// "The output goes to the agent."
    public static let output = "device.output"
    /// "The list is full." when the card offers no "Always" for that reason.
    public static let listFull = "device.listFull"
    public static let runOnce = "device.runOnce"
    public static let always = "device.always"
    public static let deny = "device.deny"
}

/// The panel of one card. The wiring (card A408) shows it with
/// `orderFrontRegardless()`, and posts a notification when the app is not
/// in front.
///
/// - It cannot become the key window (`canBecomeKey` false) nor the main
///   window; it floats above the other windows (`level` `.floating`) on
///   every space, and it stays when the app is not active
///   (`hidesOnDeactivate` false).
/// - It has no default button and no key equivalent: Return, Enter, Space
///   and Escape do nothing (`performKeyEquivalent` and `keyDown` send no
///   decision).
/// - Its content, from the top: the host (`DeviceCardID.host`: a dot in
///   the color of `hostColorHex` and `hostShortName`), the chat title, the
///   workspace, the agent, the command (`DeviceCardID.command`), its size,
///   the folder ("Home folder" when `cwd` is empty), the time limit, and
///   "The output goes to the agent.". Then the buttons: "Run once"
///   (`DeviceCardID.runOnce`), "Always for this exact command"
///   (`DeviceCardID.always`, only when `card.offersAlways`), "Deny"
///   (`DeviceCardID.deny`); with `card.listFull`, the line "The list is
///   full." in place of "Always".
/// - "Run once" and "Always" are not enabled for the first
///   `Limits.deviceCardArm` after the panel is made; then they are. "Deny"
///   is enabled at once.
/// - A click sends `.runOnce`, `.always` or `.deny` through `onDecision`,
///   once; the panel then sends nothing more (the wiring closes it).
public final class DeviceCardPanel: NSPanel {
    public let card: DeviceCard

    public var onDecision: (@MainActor (PWDeviceDecision) -> Void)?

    public init(card: DeviceCard) {
        notBuilt("A406")
    }

    /// Real in P4.0 (14.4 rule 8): the card never takes the keyboard.
    override public var canBecomeKey: Bool { false }

    override public var canBecomeMain: Bool { false }
}
