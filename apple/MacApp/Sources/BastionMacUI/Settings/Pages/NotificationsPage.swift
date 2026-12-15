import AppKit
import BastionKit
import SwiftUI

// Card A938. The Notifications page, the web's `Rows` of the section `notifications` (v11-palette.tsx, with
// `SettingRow`; the rows in v11-settings.ts): two groups of rows under their headings, a switch or a menu on
// the right of each. Its values live in `NotificationSettings`, which `Notifier` (Notify/) reads at each change
// of the chats: which notifications go out, with which sound, and the count on the Dock icon.

extension SettingsPage {
    static let notifications = notifications(settings: nil)

    /// The page on these values; nil: the app's (`NotificationSettings.shared`). A test gives its own.
    static func notifications(settings: NotificationSettings?) -> SettingsPage {
        SettingsPage(
            id: .notifications, label: "Notifications", glyph: .bell, category: "Notifications",
            rows: { _ in NotificationRow.all.map(\.row) },
            view: { model in AnyView(NotificationsPageView(model: model, settings: settings ?? .shared)) },
            results: { model, found in
                let ids = Set(found.map(\.id))
                return AnyView(
                    NotificationRowList(model: model, settings: settings ?? .shared, rows: NotificationRow.all.filter { ids.contains($0.id) }, headings: false))
            },
            store: { _ in settings ?? .shared })
    }
}

/// The values of the Notifications page, in `UserDefaults` under `settings.notifications.<id>`, the web's
/// initial values while none is saved. Each read goes to the defaults, so what reads a value sees a change at
/// once; each change is posted as `didChange`.
@MainActor
final class NotificationSettings: ObservableObject {
    /// The app's: in the app's defaults in the real app, in memory anywhere else (`SettingsDefaults`).
    static let shared = NotificationSettings(defaults: SettingsDefaults.app())
    /// Posted, with the store as object, after each change.
    static let didChange = Notification.Name("bastion.settings.notifications.didChange")

    /// A value of the page, by the web's id after "notify.".
    enum Key: String, CaseIterable, Sendable {
        case needsYou, done, failed, background, sound, badge

        var defaultsKey: String { "settings.notifications.\(rawValue)" }
    }

    enum Review: String, CaseIterable {
        case readyToMerge, merged

        var defaultsKey: String { "settings.notifications.reviews.\(rawValue)" }
        var label: String {
            switch self {
            case .readyToMerge: "Ready to merge"
            case .merged: "Merged"
            }
        }
    }

    var reviewAlerts: BNReviewAlerts {
        var value = BNReviewAlerts()
        value.readyToMerge = reviewEnabled(.readyToMerge)
        value.merged = reviewEnabled(.merged)
        return value
    }

    func reviewEnabled(_ review: Review) -> Bool {
        defaults.object(forKey: review.defaultsKey) as? Bool ?? false
    }

    func setReview(_ review: Review, enabled: Bool) {
        guard enabled != reviewEnabled(review) else { return }
        objectWillChange.send()
        defaults.set(enabled, forKey: review.defaultsKey)
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// "Sound": the sound of each notification. A saved value the page does not know reads as the web's.
    var sound: NotificationSound {
        get { defaults.string(forKey: Key.sound.defaultsKey).flatMap(NotificationSound.init(rawValue:)) ?? .glass }
        set { write(newValue.rawValue, .sound) }
    }

    /// The value of a switch: the saved one, else the web's (on, but for "Only while Bastion is in the background").
    /// "When a check fails" is a chat's turn that ends in an error, the Mac's notification "… failed".
    func isOn(_ key: Key) -> Bool {
        defaults.object(forKey: key.defaultsKey) as? Bool ?? Self.initial(key)
    }

    /// The web's value of a switch: on, but for "Only while Bastion is in the background".
    private static func initial(_ key: Key) -> Bool { key != .background }

    /// The switches of the page (every key but "Sound").
    private static let switches = Key.allCases.filter { $0 != .sound }

    func set(_ key: Key, to on: Bool) {
        write(on, key)
    }

    /// True when a notification of this kind goes out: its switch is on, and the app is in the background or
    /// "Only while Bastion is in the background" is off.
    func allows(_ kind: ChatNotification.Kind, appActive: Bool) -> Bool {
        if appActive, isOn(.background) { return false }
        switch kind {
        case .needsYou: return isOn(.needsYou)
        case .finished: return isOn(.done)
        case .failed: return isOn(.failed)
        }
    }

    private func write(_ value: Any, _ key: Key) {
        objectWillChange.send()
        defaults.set(value, forKey: key.defaultsKey)
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}

/// Card A944. "Restore the defaults" puts the web's values back; the Dock icon follows at once (`didChange`).
extension NotificationSettings: SettingsStore {
    var isChanged: Bool {
        sound != .glass || Self.switches.contains { isOn($0) != Self.initial($0) }
            || Review.allCases.contains(where: { reviewEnabled($0) })
    }

    func restore() {
        for key in Self.switches where isOn(key) != Self.initial(key) { set(key, to: Self.initial(key)) }
        if sound != .glass { sound = .glass }
        for kind in Review.allCases { setReview(kind, enabled: false) }
    }
}

/// One row of the page: the web's `Setting`, in its words and order.
struct NotificationRow: Identifiable, Sendable {
    enum Control: Sendable {
        case toggle, sound
    }

    let key: NotificationSettings.Key
    /// The heading the row sits under.
    let group: String
    let label: String
    var description: String?
    /// More words that find it.
    var keywords = ""
    var control = Control.toggle

    /// The web's id, as `notify.needsYou`.
    var id: String { "notify.\(key.rawValue)" }

    var row: SettingsPage.Row {
        SettingsPage.Row(id: id, label: label, description: description, keywords: keywords)
    }

    /// The choices of "Sound", as the web names them.
    static let sounds = NotificationSound.allCases.map { ThemeChoice(value: $0.rawValue, label: $0.name ?? "None") }

    static let all: [NotificationRow] = [
        NotificationRow(key: .needsYou, group: "Tell me", label: "When an agent needs me", description: "A command to allow, or a question."),
        NotificationRow(key: .done, group: "Tell me", label: "When an agent finishes"),
        NotificationRow(key: .failed, group: "Tell me", label: "When a check fails"),
        NotificationRow(key: .background, group: "Tell me", label: "Only while Bastion is in the background"),
        NotificationRow(key: .sound, group: "How", label: "Sound", keywords: "alert", control: .sound),
        NotificationRow(
            key: .badge, group: "How", label: "Count on the Dock icon", description: "The number of agents that wait for you.", keywords: "badge unread"),
    ]
}

/// The page: its title, then the rows under their headings.
struct ReviewAlertMenu: View {
    @ObservedObject var settings: NotificationSettings

    func choice(_ review: NotificationSettings.Review) -> Binding<Bool> {
        Binding(get: { settings.reviewEnabled(review) }, set: { settings.setReview(review, enabled: $0) })
    }

    var body: some View {
        Menu {
            Section("On this Mac") {
                ForEach(NotificationSettings.Review.allCases, id: \.self) { review in
                    Toggle(review.label, isOn: choice(review))
                }
            }
        } label: {
            Label("Pull request alerts", systemImage: "bell")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Notify this Mac when a pull request becomes ready to merge or is merged.")
        .accessibilityLabel("Pull request alerts on this Mac")
        .accessibilityIdentifier("notifications.reviews")
    }
}

private struct NotificationsPageView: View {
    @ObservedObject var model: SettingsModel
    let settings: NotificationSettings

    var body: some View {
        SettingsPane(model: model, title: SettingsPage.notifications.label) {
            NotificationRowList(model: model, settings: settings, rows: NotificationRow.all, headings: true)
        }
    }
}

/// Rows in runs of one group, under the group's heading when `headings` (the web's `Rows`, with `top`: the first
/// heading has no room above it).
private struct NotificationRowList: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: NotificationSettings
    let rows: [NotificationRow]
    let headings: Bool

    private var groups: [(name: String, rows: [NotificationRow])] {
        var groups: [(name: String, rows: [NotificationRow])] = []
        for row in rows {
            if let last = groups.indices.last, groups[last].name == row.group {
                groups[last].rows.append(row)
            } else {
                groups.append((row.group, [row]))
            }
        }
        return groups
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                if headings {
                    SettingsHeading(title: group.name, tokens: model.tokens, first: index == 0) {
                        if index == 0 { ReviewAlertMenu(settings: settings) }
                    }
                }
                ForEach(group.rows) { row in
                    NotificationRowView(model: model, settings: settings, row: row).settingsRow(row.id, model: model)
                }
            }
        }
    }
}

/// One row (the web's `SettingRow`): its name and what it does on the left, its control on the right.
private struct NotificationRowView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: NotificationSettings
    let row: NotificationRow

    var body: some View {
        let tokens = model.tokens
        HStack(spacing: SettingsMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text(row.label)
                    .foregroundStyle(Color(tokens.text))
                    .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                if let description = row.description {
                    Text(description)
                        .foregroundStyle(Color(tokens.soft))
                        .fixedSize(horizontal: false, vertical: true)
                        .text(tokens, SettingsMetrics.descriptionFont)
                        .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                        .padding(.top, SettingsMetrics.descriptionGap)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            control
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }

    @ViewBuilder private var control: some View {
        switch row.control {
        case .toggle:
            SettingsSwitch(on: settings.isOn(row.key), label: row.label) { settings.set(row.key, to: $0) }
        case .sound:
            MenuField(choices: NotificationRow.sounds, value: settings.sound.rawValue, label: row.label, tokens: model.tokens) { value in
                guard let sound = NotificationSound(rawValue: value) else { return }
                settings.sound = sound
                // The owner hears the sound he picks, as in the Mac's own settings.
                if let name = sound.name { NSSound(named: NSSound.Name(name))?.play() }
            }
        }
    }
}
