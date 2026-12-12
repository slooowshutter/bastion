import BastionKit
import Foundation

// Part 26 (CONTRACTS-26.md): Core types, Sendable JSON representation, and
// provider protocol for Bastion Phone Bridge.

/// Every native iOS app or sensor source supported by Phone Bridge.
public enum PhoneSource: String, CaseIterable, Identifiable, Codable, Sendable {
    case reminders
    case calendar
    case health
    case photos
    case contacts
    case home
    case motion
    case location
    case music
    case focus

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .reminders: "Reminders"
        case .calendar: "Calendar"
        case .health: "Health"
        case .photos: "Photos"
        case .contacts: "Contacts"
        case .home: "Home"
        case .motion: "Motion & Steps"
        case .location: "Location"
        case .music: "Apple Music"
        case .focus: "Focus Status"
        }
    }

    public var subtitle: String {
        switch self {
        case .reminders: "Read, create, complete, and edit reminders"
        case .calendar: "Read, create, and edit calendar events"
        case .health: "Sleep, workouts, heart rate, steps, and vitals"
        case .photos: "Search by date, place, album, OCR text, and fetch thumbnails"
        case .contacts: "Search, list, and create contacts"
        case .home: "Inspect HomeKit sensors, control devices, run scenes"
        case .motion: "Last 7 days of steps, floors, and walking/running/driving activity"
        case .location: "Current GPS + city and recorded visits"
        case .music: "Now playing, playlists, library search, playback control"
        case .focus: "Whether Focus / Do Not Disturb is currently active"
        }
    }

    public var symbol: String {
        switch self {
        case .reminders: "checklist"
        case .calendar: "calendar"
        case .health: "heart.fill"
        case .photos: "photo.on.rectangle"
        case .contacts: "person.crop.circle"
        case .home: "house.fill"
        case .motion: "figure.walk"
        case .location: "location.fill"
        case .music: "music.note"
        case .focus: "moon.fill"
        }
    }

    public var actions: [String] {
        switch self {
        case .reminders: ["list_lists", "list", "create", "complete", "update", "delete"]
        case .calendar: ["list_calendars", "list_events", "create_event", "update_event", "delete_event"]
        case .health: ["summary", "workouts", "sleep", "samples", "write_sample"]
        case .photos: ["list_albums", "search", "get_photo", "favorite", "create_album"]
        case .contacts: ["search", "get", "list", "create"]
        case .home: ["list", "set_characteristic", "run_scene"]
        case .motion: ["pedometer", "activity"]
        case .location: ["current", "visits"]
        case .music: ["now_playing", "search_library", "playlists", "control"]
        case .focus: ["status"]
        }
    }
}

/// Current OS permission state of one `PhoneSource`.
public enum PhonePermissionState: String, Equatable, Sendable {
    case allowed
    case notAsked
    case denied
    case restricted
    case unavailable

    public var label: String {
        switch self {
        case .allowed: "Allowed"
        case .notAsked: "Not asked"
        case .denied: "Denied"
        case .restricted: "Restricted"
        case .unavailable: "iPhone only"
        }
    }
}

/// Persisted configuration of Phone Bridge on this iPhone.
public struct PhoneBridgeConfig: Equatable, Codable, Sendable {
    public var enabled: Bool
    public var keepAwake: Bool
    public var enabledSources: Set<PhoneSource>

    public init(enabled: Bool = false, keepAwake: Bool = true, enabledSources: Set<PhoneSource> = []) {
        self.enabled = enabled
        self.keepAwake = keepAwake
        self.enabledSources = enabledSources
    }

    /// Sorted capability strings reported to the host in `register_phone`.
    public var capabilities: [String] {
        enabledSources.map(\.rawValue).sorted()
    }
}

/// One recent Mac-agent query logged in memory for the owner to see.
public struct PhoneBridgeActivity: Identifiable, Equatable, Sendable {
    public var id: String
    public var at: Date
    public var hostName: String
    public var source: String
    public var action: String
    public var ok: Bool
    public var summary: String
    public var durationMs: UInt64

    public init(
        id: String = UUID().uuidString,
        at: Date = Date(),
        hostName: String,
        source: String,
        action: String,
        ok: Bool,
        summary: String,
        durationMs: UInt64
    ) {
        self.id = id
        self.at = at
        self.hostName = hostName
        self.source = source
        self.action = action
        self.ok = ok
        self.summary = summary
        self.durationMs = durationMs
    }
}

/// Strict Sendable JSON value used for provider parameters and outputs.
public enum BridgeJSON: Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([BridgeJSON])
    case object([String: BridgeJSON])

    public static func parseObject(_ text: String) -> [String: BridgeJSON]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [:] }
        guard let data = trimmed.data(using: .utf8),
            let raw = try? JSONSerialization.jsonObject(with: data, options: []),
            let dict = raw as? [String: Any]
        else {
            return nil
        }
        return dict.mapValues(fromFoundation)
    }

    public static func fromFoundation(_ value: Any) -> BridgeJSON {
        switch value {
        case is NSNull:
            return .null
        case let num as NSNumber:
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return .bool(num.boolValue)
            }
            let doubleVal = num.doubleValue
            if doubleVal.rounded() == doubleVal, let intVal = Int(exactly: doubleVal) {
                return .int(intVal)
            }
            return .double(doubleVal)
        case let str as String:
            return .string(str)
        case let arr as [Any]:
            return .array(arr.map(fromFoundation))
        case let dict as [String: Any]:
            return .object(dict.mapValues(fromFoundation))
        default:
            return .string(String(describing: value))
        }
    }

    public func toFoundation() -> Any {
        switch self {
        case .null: return NSNull()
        case .bool(let v): return v
        case .int(let v): return v
        case .double(let v): return v.isFinite ? v : 0
        case .string(let v): return v
        case .array(let v): return v.map { $0.toFoundation() }
        case .object(let v): return v.mapValues { $0.toFoundation() }
        }
    }

    public func encodeCompact() -> String {
        let obj = toFoundation()
        guard JSONSerialization.isValidJSONObject(obj),
            let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
            let text = String(data: data, encoding: .utf8)
        else {
            return "{}"
        }
        return text
    }

    public var stringValue: String? {
        if case .string(let v) = self { return v }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }

    public var intValue: Int? {
        switch self {
        case .int(let v): return v
        case .double(let v): return Int(exactly: v.rounded(.towardZero))
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let v): return v
        case .int(let v): return Double(v)
        default: return nil
        }
    }

    public var stringArray: [String]? {
        guard case .array(let items) = self else { return nil }
        return items.compactMap(\.stringValue)
    }
}

/// Output of one provider action.
public struct PhoneQueryOutput: Sendable, Equatable {
    public var ok: Bool
    public var dataJSON: String
    public var error: String
    public var imageJPEG: Data

    public init(ok: Bool, dataJSON: String = "{}", error: String = "", imageJPEG: Data = Data()) {
        self.ok = ok
        self.dataJSON = dataJSON
        self.error = error
        self.imageJPEG = imageJPEG
    }

    public static func success(_ value: BridgeJSON, imageJPEG: Data = Data()) -> PhoneQueryOutput {
        var encoded = value.encodeCompact()
        if encoded.utf8.count > Limits.phoneResultMaxBytes {
            encoded = BridgeJSON.object([
                "truncated": .bool(true),
                "error": .string("Response exceeded \(Limits.phoneResultMaxBytes) bytes. Narrow your filter or reduce limit."),
            ]).encodeCompact()
        }
        let cappedImage = imageJPEG.count <= Limits.phoneImageMaxBytes ? imageJPEG : Data()
        return PhoneQueryOutput(ok: true, dataJSON: encoded, error: "", imageJPEG: cappedImage)
    }

    public static func failure(_ message: String) -> PhoneQueryOutput {
        PhoneQueryOutput(ok: false, dataJSON: "", error: message, imageJPEG: Data())
    }

    public func toProto(durationMs: UInt64) -> BNPhoneQueryResult {
        var result = BNPhoneQueryResult()
        result.ok = ok
        result.dataJson = dataJSON
        result.error = error
        result.imageJpeg = imageJPEG
        result.durationMs = durationMs
        return result
    }
}

/// Implemented by each iOS app/sensor provider (and test fakes).
public protocol PhoneSourceProvider: Sendable {
    var source: PhoneSource { get }
    func permissionState() async -> PhonePermissionState
    func requestPermission() async -> PhonePermissionState
    func handle(action: String, params: [String: BridgeJSON]) async -> PhoneQueryOutput
}

/// Shared ISO8601 date formatting helpers for providers.
enum BridgeDates {
    static func parse(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFrac.date(from: raw) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: raw) { return date }
        // No time zone: the owner means the iPhone's own zone, not UTC.
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd"] {
            local.dateFormat = format
            if let date = local.date(from: raw) { return date }
        }
        return nil
    }

    static func format(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
