import AppKit
import BastionMacUI

// Part 25 (CONTRACTS-25.md 4.1 and 4.3). The only code that names Sparkle.
// `project.yml` links it into the app bundle; `Package.swift` does not, so a
// SwiftPM build has no updater and no Check for Updates… (4.4).

#if canImport(Sparkle)
    import OSLog
    import Sparkle

    /// Sparkle's updater of the app that people run. `main.swift` makes it
    /// only on the standard path: never with `--fixture`, `--root` or
    /// `--add-host`.
    @MainActor
    final class Updater: NSObject, SPUUpdaterDelegate {
        private static let log = Logger(subsystem: "com.marclamy.bastion.mac", category: "updates")

        private let model: AppModel
        private var controller: SPUStandardUpdaterController?
        /// Check for Updates… of the menu Bastion: Sparkle's window says
        /// "You're up to date", shows the new version with its notes, or
        /// offers to install the one already downloaded.
        let checkItem: NSMenuItem? = NSMenuItem(
            title: "Check for Updates…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")

        init(model: AppModel) {
            self.model = model
            super.init()
            let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
            checkItem?.target = controller
            self.controller = controller
            // Not `controller.startUpdater()`: that one shows the owner an
            // alert when Sparkle is not set up, as with no `SUPublicEDKey`
            // before card I2501. Here it is logged, and Check for Updates…
            // stays off.
            do {
                try controller.updater.start()
            } catch {
                Self.log.error("Sparkle did not start: \(error.localizedDescription, privacy: .public)")
            }
        }

        /// A look by itself is refused to a hand build (version 0, 1.4). A
        /// look by hand always runs.
        func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
            guard updateCheck == .updatesInBackground else { return }
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            if !AppUpdates.looksByItself(bundleVersion: version) { throw HandBuild() }
        }

        /// The update is downloaded. The status bar shows it, with the block
        /// that installs it now (section 5), so Sparkle shows no window and
        /// no reminder. Sparkle installs it at quit in any case.
        func updater(
            _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
            immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
        ) -> Bool {
            model.updates.ready(version: item.displayVersionString, install: immediateInstallHandler)
            return true
        }

        /// An error of a look by itself is logged, never shown. Sparkle shows
        /// the errors of a look by hand itself.
        func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
            guard updateCheck == .updatesInBackground, let error, !(error is HandBuild) else { return }
            let found = error as NSError
            if found.domain == SUSparkleErrorDomain, found.code == Int(SUError.noUpdateError.rawValue) { return }
            Self.log.error(
                "A look for updates failed: \(found.domain, privacy: .public) \(found.code): \(found.localizedDescription, privacy: .public)")
        }
    }

    /// Why a hand build does not look by itself. Sparkle gives it back at
    /// the end of the cycle, where it is not logged.
    private struct HandBuild: LocalizedError {
        var errorDescription: String? { "A hand build (version 0) does not look for updates by itself." }
    }
#else
    /// A SwiftPM build has no Sparkle: no updater, no Check for Updates….
    @MainActor
    final class Updater {
        let checkItem: NSMenuItem? = nil

        init(model: AppModel) {}
    }
#endif
