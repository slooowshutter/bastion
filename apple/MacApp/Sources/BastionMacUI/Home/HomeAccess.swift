import AppKit
import EventKit

enum HomeAccessError: LocalizedError {
    case denied(HomeSource), dates, reminders, automation, mail(Int), mailClosed

    var errorDescription: String? {
        switch self {
        case .denied(let source):
            let section = source == .mail ? "Automation → Mail" : source.name
            return "Allow Bastion in System Settings → Privacy & Security → \(section)."
        case .dates: return "Couldn’t determine the current week."
        case .reminders: return "Reminders didn’t return a list. Try refreshing."
        case .automation: return "Mail automation is unavailable on this Mac."
        case .mail(let code): return "Mail couldn’t read the inbox (error \(code))."
        case .mailClosed: return "Open Mail to refresh your inbox."
        }
    }
}

/// A macOS grant and a choice to show a source on Home are separate. Only a Connect click can request access.
@MainActor
final class HomeAccess: ObservableObject {
    static var shared: HomeAccess { AppearanceSettings.current.home }
    private static let classifierKey = "home.mail.classifier"
    private let defaults: UserDefaults
    var live: Bool { defaults === UserDefaults.standard }
    @Published private(set) var enabled: Set<HomeSource>
    @Published private(set) var asking: HomeSource?
    private var discarded = false
    @Published private(set) var issues: [HomeSource: String] = [:]
    @Published var classifier: HomeMailClassifier {
        didSet { defaults.set(classifier.rawValue, forKey: Self.classifierKey) }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        enabled = Set(HomeSource.allCases.filter { defaults.bool(forKey: $0.key) })
        classifier = defaults.string(forKey: Self.classifierKey).flatMap(HomeMailClassifier.init) ?? .rules
    }

    func connect(_ source: HomeSource) async {
        guard live, asking == nil, !enabled.contains(source) else { return }
        discarded = false
        asking = source
        defer { asking = nil }
        do {
            switch source {
            case .calendar:
                guard try await EKEventStore().requestFullAccessToEvents() else { throw HomeAccessError.denied(source) }
            case .reminders:
                guard try await EKEventStore().requestFullAccessToReminders() else { throw HomeAccessError.denied(source) }
            case .mail:
                try await HomeMail.shared.connect()
            }
            guard !discarded else { return }
            issues[source] = nil
            defaults.set(true, forKey: source.key)
            enabled.insert(source)
        } catch {
            if !discarded { issues[source] = error.localizedDescription }
        }
    }

    func disconnect(_ source: HomeSource) {
        defaults.removeObject(forKey: source.key)
        enabled.remove(source)
        issues[source] = nil
    }

    func restore() {
        discarded = true
        for source in enabled { disconnect(source) }
        issues.removeAll()
        classifier = .rules
    }

    func openPrivacy(_ source: HomeSource) {
        guard live else { return }
        let pane = switch source {
        case .mail: "Automation"
        case .calendar: "Calendars"
        case .reminders: "Reminders"
        }
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)"),
              NSWorkspace.shared.open(url) else {
            issues[source] = "Couldn’t open System Settings. Check Privacy & Security."
            return
        }
    }
}
