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
    /// True after "Restart when idle", until the block runs (5.3).
    private(set) var waitsForIdle = false
    /// The workspaces at work on This Mac, as the status bar read them last.
    /// Only this Mac counts: a restart of the app stops no chat of another
    /// machine, which runs there (5.3).
    var working = 0 {
        didSet { installIfIdle() }
    }
    private var install: (() -> Void)?
    /// What reads the update again after each change of it: the status bars.
    private var followers: [@MainActor () -> Void] = []

    public init() {}

    /// Sparkle downloaded `version`, and `install` quits the app and installs
    /// it. A newer update replaces the one that is ready (5.4).
    public func ready(version: String, install: @escaping () -> Void) {
        // A choice of "Restart when idle" stays: the owner still wants it when no agent works.
        self.version = version
        self.install = install
        tell()
    }

    /// "Restart now": the block runs once. The app quits as with ⌘Q; on
    /// "Keep editing" it stays, and so does the update, for another try (5.2).
    func restartNow() {
        install?()
    }

    /// "Restart when idle": the block runs once no agent works on this Mac,
    /// at once when none does now (5.3).
    func restartWhenIdle() {
        guard install != nil else { return }
        waitsForIdle = true
        tell()
        installIfIdle()
    }

    /// `follower` runs after each change of the update, of the choice, or
    /// of what it waits for.
    func followChanges(_ follower: @escaping @MainActor () -> Void) {
        followers.append(follower)
    }

    /// True when the app looks for updates by itself: false for a hand
    /// build, whose `CFBundleVersion` is `"0"` or empty (1.4).
    public nonisolated static func looksByItself(bundleVersion: String) -> Bool {
        !bundleVersion.isEmpty && bundleVersion != "0"
    }

    /// The version line of About Bastion (4.4): `"13 (c4104cf2de7c)"`, or
    /// `"13"` with no engine build.
    public nonisolated static func versionLine(bundleVersion: String, engineBuild: String?) -> String {
        guard let engineBuild, !engineBuild.isEmpty else { return bundleVersion }
        return "\(bundleVersion) (\(engineBuild))"
    }

    private func installIfIdle() {
        guard waitsForIdle, working == 0, let install else { return }
        // Once: a quit that the owner cancels leaves the update, not the wait.
        waitsForIdle = false
        tell()
        install()
    }

    private func tell() {
        for follower in followers { follower() }
    }
}
