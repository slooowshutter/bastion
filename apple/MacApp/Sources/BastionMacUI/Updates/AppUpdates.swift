import BastionKit
import Foundation

/// Card A2501 (CONTRACTS-25.md sections 4.3, 4.4 and 5). The update of the
/// app that Sparkle downloaded and that waits for a restart: its version and
/// the block that installs it, and whether the owner chose "Restart when
/// idle". It never names Sparkle: `BastionApp/Updater.swift` gives it what
/// Sparkle gives. It lives in memory only: after a restart there is none.
@MainActor
public final class AppUpdates {
    /// The version of the update that is ready, as `13`. Nil when none is.
    public private(set) var version: String?

    public init() {}

    /// Sparkle downloaded `version`, and `install` quits the app and installs
    /// it. A newer update replaces the one that is ready (5.4).
    public func ready(version: String, install: @escaping () -> Void) {
        notBuilt("A2501")
    }

    /// True when the app looks for updates by itself: false for a hand
    /// build, whose `CFBundleVersion` is `"0"` or empty (1.4).
    public nonisolated static func looksByItself(bundleVersion: String) -> Bool {
        notBuilt("A2501")
    }

    /// The version line of About Bastion (4.4): `"13 (c4104cf2de7c)"`, or
    /// `"13"` with no engine build.
    public nonisolated static func versionLine(bundleVersion: String, engineBuild: String?) -> String {
        notBuilt("A2501")
    }
}
