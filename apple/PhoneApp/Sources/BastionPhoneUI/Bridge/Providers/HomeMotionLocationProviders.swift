import CoreLocation
import Foundation

#if os(iOS)
import CoreMotion
import HomeKit
import Intents
import MediaPlayer
#endif

// Part 26 (CONTRACTS-26.md): HomeKit, CoreMotion, CoreLocation, Apple Music,
// and Focus Status providers.

// MARK: - HomeKit (`source: "home"`)

public final class HomeProvider: PhoneSourceProvider, Sendable {
    public let source: PhoneSource = .home

    #if os(iOS)
    private let helper = HomeKitHelper()
    #endif

    public init() {}

    public func permissionState() async -> PhonePermissionState {
        #if os(iOS)
        return await helper.authorizationState()
        #else
        return .unavailable
        #endif
    }

    public func requestPermission() async -> PhonePermissionState {
        #if os(iOS)
        return await helper.ensureLoadedAndState(wait: .seconds(60))
        #else
        return .unavailable
        #endif
    }

    public func handle(action: String, params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        #if os(iOS)
        switch action {
        case "list":
            return await helper.listHomes()
        case "set_characteristic":
            return await helper.setCharacteristic(params)
        case "run_scene":
            return await helper.runScene(params)
        default:
            return .failure("Unknown home action '\(action)'. Valid: \(source.actions.joined(separator: ", ")).")
        }
        #else
        return .failure("HomeKit is only available on iPhone.")
        #endif
    }
}

#if os(iOS)
@MainActor
private final class HomeKitHelper: NSObject, HMHomeManagerDelegate {
    private var manager: HMHomeManager?
    private var loaded = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    nonisolated override init() {
        super.init()
    }

    private func ensureManager() -> HMHomeManager {
        if let manager { return manager }
        let m = HMHomeManager()
        m.delegate = self
        manager = m
        return m
    }

    func authorizationState() -> PhonePermissionState {
        guard let manager else { return .notAsked }
        let status = manager.authorizationStatus
        if status.contains(.authorized) { return .allowed }
        if status.contains(.determined) { return .denied }
        if status.contains(.restricted) { return .restricted }
        return .notAsked
    }

    /// `wait` is how long to wait for the homes to load. The first request shows the
    /// system prompt and homes load only after the answer, so it waits much longer.
    func ensureLoadedAndState(wait: Duration = .seconds(2)) async -> PhonePermissionState {
        let m = ensureManager()
        if !loaded {
            // Cancelled on return so an old timer cannot flush a later wait early.
            let timer = Task { @MainActor in
                do { try await Task.sleep(for: wait) } catch { return }
                self.flushWaiters()
            }
            await withCheckedContinuation { waiters.append($0) }
            timer.cancel()
        }
        let status = m.authorizationStatus
        if status.contains(.authorized) { return .allowed }
        if status.contains(.restricted) { return .restricted }
        if status.contains(.determined) { return .denied }
        return .notAsked
    }

    nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        Task { @MainActor in
            self.loaded = true
            self.flushWaiters()
        }
    }

    private func flushWaiters() {
        let pending = waiters
        waiters.removeAll()
        for w in pending { w.resume() }
    }

    func listHomes() async -> PhoneQueryOutput {
        let state = await ensureLoadedAndState()
        guard state == .allowed, let manager else {
            return .failure("HomeKit access is not granted on this iPhone.")
        }
        let homes: [BridgeJSON] = manager.homes.map { home in
            let accessories: [BridgeJSON] = home.accessories.map { acc in
                let chars: [BridgeJSON] = acc.services.flatMap(\.characteristics).compactMap { ch in
                    guard let name = friendlyCharName(ch.characteristicType) else { return nil }
                    var obj: [String: BridgeJSON] = [
                        "type": .string(name),
                        "writable": .bool(ch.properties.contains(HMCharacteristicPropertyWritable)),
                    ]
                    if let val = ch.value {
                        obj["value"] = BridgeJSON.fromFoundation(val)
                    }
                    return .object(obj)
                }
                return .object([
                    "id": .string(acc.uniqueIdentifier.uuidString),
                    "name": .string(acc.name),
                    "room": .string(acc.room?.name ?? ""),
                    "reachable": .bool(acc.isReachable),
                    "characteristics": .array(chars),
                ])
            }
            let scenes: [BridgeJSON] = home.actionSets.map { s in
                .object(["id": .string(s.uniqueIdentifier.uuidString), "name": .string(s.name)])
            }
            return .object([
                "id": .string(home.uniqueIdentifier.uuidString),
                "name": .string(home.name),
                "accessories": .array(accessories),
                "scenes": .array(scenes),
            ])
        }
        return .success(.object(["homes": .array(homes), "count": .int(homes.count)]))
    }

    func setCharacteristic(_ params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        let state = await ensureLoadedAndState()
        guard state == .allowed, let manager else {
            return .failure("HomeKit access is not granted on this iPhone.")
        }
        let id = params["accessory_id"]?.stringValue?.lowercased()
        let name = params["accessory_name"]?.stringValue?.lowercased()
        guard let charKey = params["characteristic"]?.stringValue?.lowercased(),
            let rawValue = params["value"]
        else {
            return .failure("accessory_id (or accessory_name), characteristic, and value are required.")
        }
        let allAccessories = manager.homes.flatMap(\.accessories)
        guard let acc = allAccessories.first(where: {
            (id != nil && $0.uniqueIdentifier.uuidString.lowercased() == id)
                || (name != nil && $0.name.lowercased() == name)
        }) else {
            return .failure("No matching HomeKit accessory found.")
        }
        guard let targetType = homeKitCharType(charKey),
            let characteristic = acc.services.flatMap(\.characteristics).first(where: { $0.characteristicType == targetType })
        else {
            return .failure("Accessory '\(acc.name)' has no characteristic '\(charKey)'.")
        }
        let foundationValue = rawValue.toFoundation()
        let writeError: Error? = await withCheckedContinuation { continuation in
            characteristic.writeValue(foundationValue) { err in
                continuation.resume(returning: err)
            }
        }
        if let writeError {
            return .failure("HomeKit write failed: \(writeError.localizedDescription)")
        }
        return .success(.object(["accessory": .string(acc.name), "characteristic": .string(charKey), "updated": .bool(true)]))
    }

    func runScene(_ params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        let state = await ensureLoadedAndState()
        guard state == .allowed, let manager else {
            return .failure("HomeKit access is not granted on this iPhone.")
        }
        let id = params["scene_id"]?.stringValue?.lowercased()
        let name = params["scene_name"]?.stringValue?.lowercased()
        for home in manager.homes {
            if let scene = home.actionSets.first(where: {
                (id != nil && $0.uniqueIdentifier.uuidString.lowercased() == id)
                    || (name != nil && $0.name.lowercased() == name)
            }) {
                let err: Error? = await withCheckedContinuation { continuation in
                    home.executeActionSet(scene) { error in
                        continuation.resume(returning: error)
                    }
                }
                if let err { return .failure("Failed to run scene: \(err.localizedDescription)") }
                return .success(.object(["scene": .string(scene.name), "executed": .bool(true)]))
            }
        }
        return .failure("No matching HomeKit scene found.")
    }

    private func friendlyCharName(_ type: String) -> String? {
        switch type {
        case HMCharacteristicTypePowerState: "power"
        case HMCharacteristicTypeBrightness: "brightness"
        case HMCharacteristicTypeHue: "hue"
        case HMCharacteristicTypeSaturation: "saturation"
        case HMCharacteristicTypeCurrentTemperature: "current_temperature"
        case HMCharacteristicTypeTargetTemperature: "target_temperature"
        case HMCharacteristicTypeCurrentRelativeHumidity: "humidity"
        case HMCharacteristicTypeMotionDetected: "motion_detected"
        case HMCharacteristicTypeContactState: "contact_state"
        case HMCharacteristicTypeCurrentLockMechanismState: "lock_current_state"
        case HMCharacteristicTypeTargetLockMechanismState: "lock_target_state"
        case HMCharacteristicTypeBatteryLevel: "battery_level"
        default: nil
        }
    }

    private func homeKitCharType(_ name: String) -> String? {
        switch name {
        case "power": HMCharacteristicTypePowerState
        case "brightness": HMCharacteristicTypeBrightness
        case "hue": HMCharacteristicTypeHue
        case "saturation": HMCharacteristicTypeSaturation
        case "target_temperature": HMCharacteristicTypeTargetTemperature
        case "lock_target_state": HMCharacteristicTypeTargetLockMechanismState
        default: nil
        }
    }
}
#endif

// MARK: - CoreMotion (`source: "motion"`)

public final class MotionProvider: PhoneSourceProvider, Sendable {
    public let source: PhoneSource = .motion

    #if os(iOS)
    private let box = MotionBox()
    #endif

    public init() {}

    public func permissionState() async -> PhonePermissionState {
        #if os(iOS)
        guard CMPedometer.isStepCountingAvailable() || CMMotionActivityManager.isActivityAvailable() else {
            return .unavailable
        }
        switch CMMotionActivityManager.authorizationStatus() {
        case .authorized: return .allowed
        case .notDetermined: return .notAsked
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .denied
        }
        #else
        return .unavailable
        #endif
    }

    public func requestPermission() async -> PhonePermissionState {
        #if os(iOS)
        guard CMPedometer.isStepCountingAvailable() else { return .unavailable }
        let now = Date()
        let start = now.addingTimeInterval(-3600)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            box.pedometer.queryPedometerData(from: start, to: now) { _, _ in
                continuation.resume()
            }
        }
        return await permissionState()
        #else
        return .unavailable
        #endif
    }

    public func handle(action: String, params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        #if os(iOS)
        let end = BridgeDates.parse(params["to"]?.stringValue) ?? Date()
        let start = BridgeDates.parse(params["from"]?.stringValue) ?? end.addingTimeInterval(-86_400)
        switch action {
        case "pedometer":
            guard CMPedometer.isStepCountingAvailable() else { return .failure("Pedometer is unavailable on this device.") }
            return await withCheckedContinuation { continuation in
                box.pedometer.queryPedometerData(from: start, to: end) { data, error in
                    if let error {
                        continuation.resume(returning: .failure("Pedometer query failed: \(error.localizedDescription)"))
                        return
                    }
                    guard let data else {
                        continuation.resume(returning: .failure("No pedometer data returned."))
                        return
                    }
                    var obj: [String: BridgeJSON] = [
                        "from": .string(BridgeDates.format(data.startDate)),
                        "to": .string(BridgeDates.format(data.endDate)),
                        "steps": .int(data.numberOfSteps.intValue),
                    ]
                    if let dist = data.distance { obj["distance_m"] = .double(dist.doubleValue.rounded()) }
                    if let up = data.floorsAscended { obj["floors_ascended"] = .int(up.intValue) }
                    if let down = data.floorsDescended { obj["floors_descended"] = .int(down.intValue) }
                    continuation.resume(returning: .success(.object(obj)))
                }
            }
        case "activity":
            guard CMMotionActivityManager.isActivityAvailable() else { return .failure("Motion activity is unavailable.") }
            return await withCheckedContinuation { continuation in
                box.activity.queryActivityStarting(from: start, to: end, to: box.queue) { activities, error in
                    if let error {
                        continuation.resume(returning: .failure("Activity query failed: \(error.localizedDescription)"))
                        return
                    }
                    let items: [BridgeJSON] = (activities ?? []).suffix(200).map { a in
                        var kinds: [String] = []
                        if a.walking { kinds.append("walking") }
                        if a.running { kinds.append("running") }
                        if a.cycling { kinds.append("cycling") }
                        if a.automotive { kinds.append("automotive") }
                        if a.stationary { kinds.append("stationary") }
                        if kinds.isEmpty { kinds.append("unknown") }
                        return .object([
                            "start": .string(BridgeDates.format(a.startDate)),
                            "activities": .array(kinds.map { .string($0) }),
                            "confidence": .int(a.confidence.rawValue),
                        ])
                    }
                    continuation.resume(returning: .success(.object(["activities": .array(items), "count": .int(items.count)])))
                }
            }
        default:
            return .failure("Unknown motion action '\(action)'. Valid: \(source.actions.joined(separator: ", ")).")
        }
        #else
        return .failure("CoreMotion is only available on iPhone.")
        #endif
    }
}

#if os(iOS)
private final class MotionBox: @unchecked Sendable {
    let pedometer = CMPedometer()
    let activity = CMMotionActivityManager()
    let queue = OperationQueue()
}
#endif

// MARK: - CoreLocation (`source: "location"`)

public final class LocationProvider: PhoneSourceProvider, Sendable {
    public let source: PhoneSource = .location
    private let helper = LocationHelper()

    public init() {}

    public func permissionState() async -> PhonePermissionState {
        await helper.permissionState()
    }

    public func requestPermission() async -> PhonePermissionState {
        await helper.requestPermission()
    }

    public func handle(action: String, params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        switch action {
        case "current":
            return await helper.currentLocation()
        case "visits":
            return await helper.recordedVisits()
        default:
            return .failure("Unknown location action '\(action)'. Valid: \(source.actions.joined(separator: ", ")).")
        }
    }
}

@MainActor
private final class LocationHelper: NSObject, CLLocationManagerDelegate {
    private var manager: CLLocationManager?
    private var locationWaiters: [CheckedContinuation<Result<CLLocation, Error>, Never>] = []
    private var authWaiters: [CheckedContinuation<PhonePermissionState, Never>] = []
    private var visits: [BridgeJSON] = []

    nonisolated override init() {
        super.init()
    }

    private func ensureManager() -> CLLocationManager {
        if let manager { return manager }
        let m = CLLocationManager()
        m.delegate = self
        m.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager = m
        return m
    }

    func permissionState() -> PhonePermissionState {
        let status = ensureManager().authorizationStatus
        return mapLocAuth(status)
    }

    func requestPermission() async -> PhonePermissionState {
        let m = ensureManager()
        let current = mapLocAuth(m.authorizationStatus)
        if current != .notAsked {
            #if os(iOS)
            if current == .allowed { m.startMonitoringVisits() }
            #endif
            return current
        }
        // No timer: the owner may read the prompt as long as they like, and
        // locationManagerDidChangeAuthorization always follows the answer. With
        // Location Services off in Settings no prompt comes, so do not wait.
        guard CLLocationManager.locationServicesEnabled() else { return .denied }
        return await withCheckedContinuation { continuation in
            authWaiters.append(continuation)
            m.requestWhenInUseAuthorization()
        }
    }

    func currentLocation() async -> PhoneQueryOutput {
        let m = ensureManager()
        guard mapLocAuth(m.authorizationStatus) == .allowed else {
            return .failure("Location access is not granted on this iPhone.")
        }
        // Cancelled on return so an old timer cannot end a later query early.
        let timer = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            if let cached = m.location {
                self.finishLocationWaiters(with: .success(cached))
            } else {
                self.finishLocationWaiters(with: .failure(NSError(domain: "Location", code: 1, userInfo: [NSLocalizedDescriptionKey: "Timed out getting location."])))
            }
        }
        let result: Result<CLLocation, Error> = await withCheckedContinuation { continuation in
            locationWaiters.append(continuation)
            m.requestLocation()
        }
        timer.cancel()
        switch result {
        case .failure(let error):
            return .failure("Could not get location: \(error.localizedDescription)")
        case .success(let loc):
            var obj: [String: BridgeJSON] = [
                "lat": .double(loc.coordinate.latitude),
                "lon": .double(loc.coordinate.longitude),
                "altitude_m": .double(loc.altitude.rounded()),
                "accuracy_m": .double(loc.horizontalAccuracy.rounded()),
                "timestamp": .string(BridgeDates.format(loc.timestamp)),
            ]
            if loc.speed >= 0 { obj["speed_mps"] = .double((loc.speed * 10).rounded() / 10) }
            if let place = try? await CLGeocoder().reverseGeocodeLocation(loc).first {
                if let city = place.locality { obj["city"] = .string(city) }
                if let area = place.administrativeArea { obj["region"] = .string(area) }
                if let country = place.country { obj["country"] = .string(country) }
                if let name = place.name { obj["place_name"] = .string(name) }
            }
            return .success(.object(obj))
        }
    }

    func recordedVisits() -> PhoneQueryOutput {
        .success(.object(["visits": .array(visits), "count": .int(visits.count)]))
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            let state = self.mapLocAuth(status)
            #if os(iOS)
            if state == .allowed { self.manager?.startMonitoringVisits() }
            #endif
            if state != .notAsked {
                self.finishAuthWaiters(with: state)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in
            self.finishLocationWaiters(with: .success(last))
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.finishLocationWaiters(with: .failure(error))
        }
    }

    #if os(iOS)
    nonisolated func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        let entry = BridgeJSON.object([
            "lat": .double(visit.coordinate.latitude),
            "lon": .double(visit.coordinate.longitude),
            "accuracy_m": .double(visit.horizontalAccuracy.rounded()),
            "arrival": .string(visit.arrivalDate == .distantPast ? "" : BridgeDates.format(visit.arrivalDate)),
            "departure": .string(visit.departureDate == .distantFuture ? "" : BridgeDates.format(visit.departureDate)),
        ])
        Task { @MainActor in
            self.visits.append(entry)
            if self.visits.count > 100 { self.visits.removeFirst(self.visits.count - 100) }
        }
    }
    #endif

    private func finishLocationWaiters(with result: Result<CLLocation, Error>) {
        let pending = locationWaiters
        locationWaiters.removeAll()
        for w in pending { w.resume(returning: result) }
    }

    private func finishAuthWaiters(with state: PhonePermissionState) {
        let pending = authWaiters
        authWaiters.removeAll()
        for w in pending { w.resume(returning: state) }
    }

    private func mapLocAuth(_ status: CLAuthorizationStatus) -> PhonePermissionState {
        switch status {
        case .authorizedAlways: return .allowed
        #if os(iOS)
        case .authorizedWhenInUse: return .allowed
        #endif
        case .notDetermined: return .notAsked
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .denied
        }
    }
}

// MARK: - Apple Music (`source: "music"`)

public final class MusicProvider: PhoneSourceProvider, Sendable {
    public let source: PhoneSource = .music

    public init() {}

    public func permissionState() async -> PhonePermissionState {
        #if os(iOS)
        switch MPMediaLibrary.authorizationStatus() {
        case .authorized: return .allowed
        case .notDetermined: return .notAsked
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .denied
        }
        #else
        return .unavailable
        #endif
    }

    public func requestPermission() async -> PhonePermissionState {
        #if os(iOS)
        let status = await MPMediaLibrary.requestAuthorization()
        switch status {
        case .authorized: return .allowed
        case .notDetermined: return .notAsked
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .denied
        }
        #else
        return .unavailable
        #endif
    }

    public func handle(action: String, params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        #if os(iOS)
        guard await permissionState() == .allowed else {
            return .failure("Apple Music / Media Library access is not granted on this iPhone.")
        }
        switch action {
        case "now_playing":
            return await MainActor.run {
                let player = MPMusicPlayerController.systemMusicPlayer
                let state: String = switch player.playbackState {
                case .playing: "playing"
                case .paused: "paused"
                case .stopped: "stopped"
                case .interrupted: "interrupted"
                default: "other"
                }
                var obj: [String: BridgeJSON] = [
                    "state": .string(state),
                    "playback_time_s": .double(player.currentPlaybackTime.isFinite ? player.currentPlaybackTime : 0),
                ]
                if let item = player.nowPlayingItem {
                    obj["title"] = .string(item.title ?? "")
                    obj["artist"] = .string(item.artist ?? "")
                    obj["album"] = .string(item.albumTitle ?? "")
                    obj["duration_s"] = .double(item.playbackDuration)
                }
                return .success(.object(obj))
            }
        case "search_library":
            let query = params["query"]?.stringValue?.lowercased() ?? ""
            let limit = max(1, min(params["limit"]?.intValue ?? 50, 200))
            let songs = MPMediaQuery.songs().items ?? []
            let matched: [BridgeJSON] = songs
                .filter { item in
                    guard !query.isEmpty else { return true }
                    let hay = "\(item.title ?? "") \(item.artist ?? "") \(item.albumTitle ?? "")".lowercased()
                    return hay.contains(query)
                }
                .prefix(limit)
                .map { item in
                    .object([
                        "title": .string(item.title ?? ""),
                        "artist": .string(item.artist ?? ""),
                        "album": .string(item.albumTitle ?? ""),
                        "play_count": .int(item.playCount),
                        "duration_s": .double(item.playbackDuration.rounded()),
                    ])
                }
            return .success(.object(["songs": .array(matched), "count": .int(matched.count)]))
        case "playlists":
            let collections = MPMediaQuery.playlists().collections ?? []
            let items: [BridgeJSON] = collections.compactMap { col in
                guard let playlist = col as? MPMediaPlaylist else { return nil }
                return .object([
                    "name": .string(playlist.name ?? "Untitled"),
                    "count": .int(playlist.count),
                ])
            }
            return .success(.object(["playlists": .array(items), "count": .int(items.count)]))
        case "control":
            guard let command = params["command"]?.stringValue?.lowercased() else {
                return .failure("command is required (play, pause, next, previous).")
            }
            return await MainActor.run {
                let player = MPMusicPlayerController.systemMusicPlayer
                switch command {
                case "play": player.play()
                case "pause": player.pause()
                case "next": player.skipToNextItem()
                case "previous": player.skipToPreviousItem()
                default: return .failure("Unknown music control command '\(command)'. Use play, pause, next, or previous.")
                }
                return .success(.object(["command": .string(command), "ok": .bool(true)]))
            }
        default:
            return .failure("Unknown music action '\(action)'. Valid: \(source.actions.joined(separator: ", ")).")
        }
        #else
        return .failure("Apple Music control is only available on iPhone.")
        #endif
    }
}

// MARK: - Focus Status (`source: "focus"`)

public final class FocusProvider: PhoneSourceProvider, Sendable {
    public let source: PhoneSource = .focus

    public init() {}

    public func permissionState() async -> PhonePermissionState {
        #if os(iOS)
        switch INFocusStatusCenter.default.authorizationStatus {
        case .authorized: return .allowed
        case .notDetermined: return .notAsked
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .denied
        }
        #else
        return .unavailable
        #endif
    }

    public func requestPermission() async -> PhonePermissionState {
        #if os(iOS)
        let status = await withCheckedContinuation { continuation in
            INFocusStatusCenter.default.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        switch status {
        case .authorized: return .allowed
        case .notDetermined: return .notAsked
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .denied
        }
        #else
        return .unavailable
        #endif
    }

    public func handle(action: String, params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        #if os(iOS)
        guard action == "status" else {
            return .failure("Unknown focus action '\(action)'. Valid: status.")
        }
        guard await permissionState() == .allowed else {
            return .failure("Focus status access is not granted on this iPhone.")
        }
        let focused = INFocusStatusCenter.default.focusStatus.isFocused
        return .success(.object([
            "is_focused": focused.map { .bool($0) } ?? .null,
        ]))
        #else
        return .failure("Focus status is only available on iPhone.")
        #endif
    }
}
