import PitwallKit
import SwiftUI

/// The three main screens of the phone (card A701).
public enum PhoneScreen: String, CaseIterable, Sendable {
    /// Every workspace with the state of its agent.
    case workspaces
    /// One chat, with an approval that waits.
    case chat
    /// One terminal of a workspace.
    case terminal
}

/// The whole app. In card A701 it shows the sample data only.
///
/// `arguments` are those of the program. `--screen <name>` (a raw value of
/// `PhoneScreen`) opens that screen at once, for a screenshot in the
/// Simulator. With no such argument the app opens the workspaces. A tap on a
/// workspace opens its chat, and the terminal button of the chat opens the
/// terminal.
public struct PhoneRoot: View {
    public init(arguments: [String]) { notBuilt("A701") }
    public var body: some View { EmptyView() }
}

#if os(macOS)
/// Draws one screen with the sample data into a PNG, with no window on the
/// display. Tests and the tool `PhoneShots` use it. On the Mac only: the
/// pictures of the real app come from the Simulator.
@MainActor
public enum PhoneSnapshot {
    /// The screen of an iPhone 17 Pro, in points.
    public static let points = CGSize(width: 402, height: 874)
    /// Pixels for each point.
    public static let scale: CGFloat = 3
    /// The safe area of that phone: the screens keep clear of it as on the phone.
    public static let safeTop: CGFloat = 62
    public static let safeBottom: CGFloat = 34

    /// `screen` as PNG data of `points` at `scale`.
    public static func png(of screen: PhoneScreen) throws -> Data { notBuilt("A701") }
}
#endif
