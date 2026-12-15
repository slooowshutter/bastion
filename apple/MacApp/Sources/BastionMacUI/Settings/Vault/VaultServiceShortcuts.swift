import BastionKit
import SwiftUI

/// A suggested name in the owner's form. A name alone never selects a runtime provider.
enum VaultServiceName: String, CaseIterable {
    case openAI = "OpenAI"
    case gitHub = "GitHub"
    case vercel = "Vercel"
    case supabase = "Supabase"

    var detail: (symbol: String, purpose: String) {
        switch self {
        case .openAI: ("waveform", "Voice and images")
        case .gitHub: ("arrow.triangle.branch", "Pull requests")
        case .vercel: ("triangle", "Deploys and build logs")
        case .supabase: ("cylinder", "Migrations and logs")
        }
    }

    func taken(in facts: VaultPageFacts) -> Bool {
        facts.keys.contains { $0.name.caseInsensitiveCompare(rawValue) == .orderedSame }
    }

    @MainActor func choose(in feed: VaultFeed, shown: VaultPageFacts) {
        feed.during(shown.visit) {
            let current = feed.facts
            guard shown.adding, shown.host?.isReady == true, let id = shown.hostID,
                  id == current.hostID, current.host?.isReady == true,
                  current.adding, current.addBusy == nil, current.poolBusy == nil,
                  !taken(in: current), !taken(in: shown),
                  feed.draft(VaultFeed.newName).isEmpty, feed.draft(VaultFeed.newValue).isEmpty else { return }
            feed.type(rawValue, row: VaultFeed.newName, hostID: id)
        }
    }
}

struct VaultServiceShortcuts: View {
    let tokens: StyleTokens
    let facts: VaultPageFacts
    let feed: VaultFeed

    var body: some View {
        VStack(alignment: .leading, spacing: VaultMetrics.controlSpacing) {
            Text("Choose a name or type your own. Saving a key here won’t connect the service or share the key with agents.")
                .text(tokens, VaultMetrics.useFont, leading: VaultMetrics.useLeading)
                .foregroundStyle(AgentsMetrics.mute(tokens))
                .fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: VaultMetrics.fieldWidth), spacing: VaultMetrics.controlSpacing)],
                      spacing: VaultMetrics.controlSpacing) {
                ForEach(VaultServiceName.allCases, id: \.self) { service in
                    choice(service)
                }
            }
        }
        .padding(.leading, VaultMetrics.textColumn)
        .padding(.bottom, VaultMetrics.underBottom)
    }

    private func choice(_ service: VaultServiceName) -> some View {
        let saved = service.taken(in: facts)
        let detail = service.detail
        return Button {
            service.choose(in: feed, shown: facts)
        } label: {
            HStack(spacing: VaultMetrics.controlSpacing) {
                Image(systemName: detail.symbol)
                    .frame(width: VaultMetrics.keyMark)
                    .foregroundStyle(Color(tokens.soft))
                VStack(alignment: .leading) {
                    Text(service.rawValue).text(tokens, SettingsMetrics.labelFont).foregroundStyle(Color(tokens.text))
                    Text(detail.purpose).text(tokens, SettingsMetrics.noteFont).foregroundStyle(AgentsMetrics.mute(tokens))
                }
                Spacer(minLength: 0)
                Image(systemName: saved ? "checkmark" : "plus")
                    .foregroundStyle(Color(tokens.soft))
            }
            .padding(VaultMetrics.controlSpacing)
            .background(RoundedRectangle(cornerRadius: VaultMetrics.fieldRadius).fill(tokens.pressShade))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(saved || facts.host?.isReady != true || !feed.draft(VaultFeed.newName).isEmpty || !feed.draft(VaultFeed.newValue).isEmpty)
        .accessibilityLabel("\(service.rawValue), \(detail.purpose), \(saved ? "name already used" : "use this name")")
        .help(saved ? "This name is already in Your keys" : "Use \(service.rawValue) as the name")
    }
}
