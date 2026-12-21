import AppKit
import BastionKit
import SwiftUI

struct HomeConnections: View {
    static let row = SettingsPage.Row(id: "appearance.home", label: "Home", keywords: "calendar events reminders apple mail reply classifier intelligence")
    let tokens: StyleTokens
    var onboarding = false
    @ObservedObject var access = HomeAccess.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeading(title: onboarding ? "Personalize Home (optional)" : "Home", tokens: tokens, first: onboarding) { EmptyView() }
            Text(onboarding
                 ? "Bastion checks these apps on this Mac. You can connect them later in Settings → Appearance."
                 : "Choose what Home shows on this Mac. Bastion processes these items locally and never sends them to your agents.")
                .font(tokens.ui(SettingsMetrics.descriptionFont))
                .foregroundStyle(Color(tokens.soft))
                .fixedSize(horizontal: false, vertical: true)
            ForEach(HomeSource.allCases) { source in
                let connected = access.enabled.contains(source)
                let issue = access.issues[source]
                AgentsFormRow(label: source.name, note: issue ?? source.detail, warns: issue != nil, tokens: tokens) {
                    VStack(alignment: .trailing, spacing: SettingsMetrics.descriptionGap) {
                        AgentsButton(title: access.asking == source ? "Connecting…" : connected ? "Disconnect" : "Connect",
                                     small: true, isEnabled: access.live && access.asking == nil, tokens: tokens) {
                            if connected { access.disconnect(source) }
                            else { Task { await access.connect(source) } }
                        }
                        .accessibilityLabel("\(connected ? "Disconnect" : "Connect") \(source.name)")
                        .accessibilityIdentifier("home.connect.\(source.id)")
                        if issue != nil {
                            Button("Privacy settings…") { access.openPrivacy(source) }
                                .buttonStyle(.link)
                        }
                    }
                }
            }
            if !onboarding {
                AgentsFormRow(label: "Email classifier", note: classifierNote, tokens: tokens) {
                    Picker("Email classifier", selection: $access.classifier) {
                        ForEach(HomeMailClassifier.allCases, id: \.self) { choice in
                            Text(choice.rawValue).tag(choice)
                                .disabled(choice == .intelligence && !HomeMailClassifier.available)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("home.mail.classifier")
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private var classifierNote: String {
        if !HomeMailClassifier.available {
            return "Local rules look for flags and requests. Apple Intelligence requires macOS 26 and an available on-device model."
        }
        return "Local rules look for flags and requests. Apple Intelligence also checks recent subject lines for requests the rules missed."
    }
}
