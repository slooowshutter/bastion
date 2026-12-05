import BastionKit
import Foundation
import Observation
import os

#if os(iOS)
import UIKit
#endif

// Part 26 (CONTRACTS-26.md): PhoneBridgeManager owns the iPhone's Phone Bridge
// config, OS permission states, keep-awake timer, and request dispatch loop for
// all connected Mac hosts.

private let bridgeLog = Logger(subsystem: "com.marclamy.bastion", category: "phone-bridge")

@MainActor
@Observable
public final class PhoneBridgeManager {
    public private(set) var config: PhoneBridgeConfig
    public private(set) var permissions: [PhoneSource: PhonePermissionState] = [:]
    public private(set) var recentActivity: [PhoneBridgeActivity] = []
    public private(set) var activeHostIDs: Set<String> = []
    public private(set) var connectingAll = false

    @ObservationIgnored private let providers: [PhoneSource: any PhoneSourceProvider]
    @ObservationIgnored private let storageKey: String
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let deviceName: () -> String
    @ObservationIgnored private var inFlight: [String: Task<Void, Never>] = [:]
    @ObservationIgnored public var onConfigChanged: (@MainActor (PhoneBridgeConfig, String) -> Void)?

    public init(
        providers: [any PhoneSourceProvider] = PhoneBridgeManager.liveProviders(),
        defaults: UserDefaults? = .standard,
        storageKey: String = "com.marclamy.bastion.phoneBridge.v1",
        deviceName: @escaping () -> String = { SystemDeviceName().name }
    ) {
        var map: [PhoneSource: any PhoneSourceProvider] = [:]
        for p in providers { map[p.source] = p }
        self.providers = map
        self.defaults = defaults
        self.storageKey = storageKey
        self.deviceName = deviceName
        if let defaults, let data = defaults.data(forKey: storageKey),
            let saved = try? JSONDecoder().decode(PhoneBridgeConfig.self, from: data)
        {
            self.config = saved
        } else {
            self.config = PhoneBridgeConfig()
        }
        applyKeepAwake()
    }

    public static func liveProviders() -> [any PhoneSourceProvider] {
        [
            RemindersProvider(),
            CalendarProvider(),
            HealthProvider(),
            PhotosProvider(),
            ContactsProvider(),
            HomeProvider(),
            MotionProvider(),
            LocationProvider(),
            MusicProvider(),
            FocusProvider(),
        ]
    }

    /// Name sent to Mac hosts in `register_phone`, trimmed and clamped to `Limits.phoneNameMax`.
    public var phoneName: String {
        let raw = deviceName().trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = raw.filter { !$0.isNewline }
        let base = cleaned.isEmpty ? "iPhone" : cleaned
        return String(base.prefix(Limits.phoneNameMax))
    }

    /// Refreshes OS permission state for every source.
    public func refreshPermissions() async {
        for source in PhoneSource.allCases {
            if let provider = providers[source] {
                permissions[source] = await provider.permissionState()
            } else {
                permissions[source] = .unavailable
            }
        }
    }

    public func setEnabled(_ enabled: Bool) {
        guard config.enabled != enabled else { return }
        config.enabled = enabled
        persistAndNotify()
    }

    public func setKeepAwake(_ keepAwake: Bool) {
        guard config.keepAwake != keepAwake else { return }
        config.keepAwake = keepAwake
        persistAndNotify()
    }

    /// Toggles one iOS source. Turning it on automatically requests the OS
    /// permission if not yet asked.
    public func setSource(_ source: PhoneSource, enabled: Bool) async {
        if enabled {
            if let provider = providers[source] {
                let state = await provider.requestPermission()
                permissions[source] = state
                guard state == .allowed else {
                    config.enabledSources.remove(source)
                    persistAndNotify()
                    return
                }
            }
            config.enabledSources.insert(source)
        } else {
            config.enabledSources.remove(source)
        }
        persistAndNotify()
    }

    /// Requests OS permissions for every available source in sequence and
    /// enables all granted ones, turning Phone Bridge on if at least one succeeds.
    public func connectAll() async {
        guard !connectingAll else { return }
        connectingAll = true
        defer { connectingAll = false }
        var grantedAny = false
        for source in PhoneSource.allCases {
            guard let provider = providers[source] else { continue }
            let current = await provider.permissionState()
            if current == .unavailable {
                permissions[source] = .unavailable
                continue
            }
            let state = current == .allowed ? .allowed : await provider.requestPermission()
            permissions[source] = state
            if state == .allowed {
                config.enabledSources.insert(source)
                grantedAny = true
            }
        }
        if grantedAny {
            config.enabled = true
        }
        persistAndNotify()
    }

    /// Applies the current config to one `Connection`.
    public func apply(to connection: Connection) {
        let cfg = config
        let name = phoneName
        Task {
            await connection.setPhoneBridge(enabled: cfg.enabled, name: name, capabilities: cfg.capabilities)
        }
    }

    /// Called by `PhoneModel` for every event coming from `connection.phoneEvents`.
    public func receive(_ event: PhoneStreamEvent, recordID: String, hostName: String, connection: Connection) {
        switch event {
        case .reset(let pending, _):
            activeHostIDs.insert(recordID)
            for req in pending {
                handleRequest(req, hostName: hostName, connection: connection)
            }
        case .event(let phoneEvent):
            switch phoneEvent.event {
            case .request(let req)?:
                handleRequest(req, hostName: hostName, connection: connection)
            case .cancelled(let requestID)?:
                inFlight.removeValue(forKey: requestID)?.cancel()
            case nil:
                break
            }
        case .disconnected, .ended:
            activeHostIDs.remove(recordID)
        }
    }

    /// Executes a single request directly (used both by live stream handling and unit tests).
    public func execute(_ request: BNPhoneQueryRequest, hostName: String = "Mac") async -> BNPhoneQueryResult {
        let started = Date()
        let output = await runRequest(request)
        let durationMs = UInt64(max(0, Date().timeIntervalSince(started) * 1000))
        let summary = output.ok ? (output.imageJPEG.isEmpty ? "ok" : "ok + image") : output.error
        recordActivity(
            PhoneBridgeActivity(
                hostName: hostName,
                source: request.source,
                action: request.action,
                ok: output.ok,
                summary: summary,
                durationMs: durationMs))
        bridgeLog.info(
            "phone query \(request.source, privacy: .public).\(request.action, privacy: .public) ok=\(output.ok, privacy: .public) ms=\(durationMs, privacy: .public)"
        )
        return output.toProto(durationMs: durationMs)
    }

    private func handleRequest(_ request: BNPhoneQueryRequest, hostName: String, connection: Connection) {
        let requestID = request.requestID
        guard inFlight[requestID] == nil else { return }
        let task = Task { [weak self] in
            guard let self else { return }
            let result = await self.execute(request, hostName: hostName)
            guard !Task.isCancelled else { return }
            do {
                try await connection.answerPhoneQuery(requestID: requestID, result: result)
            } catch {
                bridgeLog.error("answer_phone_query failed: \(String(describing: error), privacy: .public)")
            }
            self.inFlight.removeValue(forKey: requestID)
        }
        inFlight[requestID] = task
    }

    private func runRequest(_ request: BNPhoneQueryRequest) async -> PhoneQueryOutput {
        guard config.enabled else {
            return .failure("Phone Bridge is turned off on this iPhone.")
        }
        guard let source = PhoneSource(rawValue: request.source.lowercased()) else {
            return .failure("Unknown phone source '\(request.source)'.")
        }
        guard config.enabledSources.contains(source) else {
            return .failure("\(source.title) is turned off in Bastion Phone Bridge.")
        }
        guard let provider = providers[source] else {
            return .failure("\(source.title) provider is unavailable.")
        }
        guard let params = BridgeJSON.parseObject(request.paramsJson) else {
            return .failure("Invalid params_json: expected a JSON object.")
        }
        return await provider.handle(action: request.action, params: params)
    }

    private func recordActivity(_ entry: PhoneBridgeActivity) {
        recentActivity.insert(entry, at: 0)
        if recentActivity.count > 20 {
            recentActivity.removeLast(recentActivity.count - 20)
        }
    }

    private func persistAndNotify() {
        if let defaults, let data = try? JSONEncoder().encode(config) {
            defaults.set(data, forKey: storageKey)
        }
        applyKeepAwake()
        onConfigChanged?(config, phoneName)
    }

    public func applyKeepAwake() {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = config.enabled && config.keepAwake
        #endif
    }
}
