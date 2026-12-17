import BastionKit
import SwiftUI

/// The preference belongs to this app's defaults, even when the owner changes Macs.
@MainActor
final class UsageWarning: ObservableObject, SettingsStore {
    static let row = SettingsPage.Row(
        id: "usage.warnAt", label: "Warn me at",
        description: "Show a quiet note in the workspace list when the current chat’s account reaches this share of a usage window.",
        keywords: "limit threshold percentage warning never")
    static let choices = Limits.usageWarnPercents.map { ThemeChoice(value: String($0), label: "\($0)%") }
        + [ThemeChoice(value: "never", label: "Never")]
    private static let key = "settings." + row.id
    private static let initial = String(Limits.defaultUsageWarnPercent)

    static func of(_ app: AppModel?) -> UsageWarning? {
        guard let app, let defaults = app.chat.defaults else { return nil }
        return app.work.usageWarning(in: defaults)
    }

    let defaults: UserDefaults
    private let refresh: () -> Void

    init(defaults: UserDefaults, refresh: @escaping () -> Void) {
        self.defaults = defaults
        self.refresh = refresh
    }

    var value: String {
        guard let saved = defaults.object(forKey: Self.key) as? String,
              Self.choices.contains(where: { $0.value == saved }) else { return Self.initial }
        return saved
    }

    var isChanged: Bool { value != Self.initial }
    func restore() { choose(Self.initial) }

    func choose(_ next: String) {
        guard next != value, Self.choices.contains(where: { $0.value == next }) else { return }
        objectWillChange.send()
        defaults.set(next, forKey: Self.key)
        refresh()
    }
}

struct UsageWarningRow: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var warning: UsageWarning

    var body: some View {
        let row = UsageWarning.row
        AccountRowFrame(label: row.label, description: row.description ?? "", note: nil, tokens: model.tokens) {
            MenuField(choices: UsageWarning.choices, value: warning.value, label: row.label, tokens: model.tokens) { value in
                guard UsageWarning.of(model.app) === warning else { return }
                model.objectWillChange.send()
                warning.choose(value)
            }
            .accessibilityIdentifier(row.id)
        }
        .settingsRow(row.id, model: model)
    }
}
