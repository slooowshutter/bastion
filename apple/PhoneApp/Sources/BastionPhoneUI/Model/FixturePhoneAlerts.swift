#if DEBUG || targetEnvironment(simulator)
import BastionKit
import Foundation

actor FixturePhoneAlerts {
    static var enabled: FixturePhoneAlerts? {
        ProcessInfo.processInfo.arguments.contains("--fixture-phone-alerts") ? FixturePhoneAlerts() : nil
    }

    private(set) var settings = BNPhoneAlerts()
    private(set) var reads = 0
    private(set) var changes = 0
    private var supported = true
    private var held = false
    private var pending: CheckedContinuation<Void, Never>?

    func setSupported(_ value: Bool) { supported = value }

    func hold(_ value: Bool) {
        held = value
        if !value {
            pending?.resume()
            pending = nil
        }
    }

    func read() async -> BNPhoneAlerts? {
        reads += 1
        if held && pending == nil { await withCheckedContinuation { pending = $0 } }
        return supported ? settings : nil
    }

    func change(_ update: BNChangePhoneAlerts) -> Bool {
        changes += 1
        guard supported, update.expectedRevision == settings.revision, update.hasMuteNeedsYou,
              update.hasMuteFinished, update.hasMuteFailed else { return false }
        settings.muteNeedsYou = update.muteNeedsYou
        settings.muteFinished = update.muteFinished
        settings.muteFailed = update.muteFailed
        settings.revision = BastionID.make()
        return true
    }
}
#endif
