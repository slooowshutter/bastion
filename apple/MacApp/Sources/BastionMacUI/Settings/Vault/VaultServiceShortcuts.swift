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

    @MainActor static func available(in feed: VaultFeed, shown: VaultPageFacts) -> [Self] {
        let current = feed.facts
        guard shown.phase == .shown, !shown.adding, shown.poolEnabled,
              current.visit == shown.visit, current.listing == shown.listing,
              let host = shown.host, host.isReady, !host.needsReview, current.host == host,
              feed.source.hosts().filter({ $0.id == host.id }) == [host],
              feed.source.live?.accepts(host.id) != false, feed.source.live?.hasSnapshot(host.id) != false,
              feed.canCheckKey(on: host.id), current.keys == shown.keys, current.pools == shown.pools,
              current.inactivePools == shown.inactivePools,
              current.keys.allSatisfy({ $0.hostID == host.id && feed.canRemove($0.id, hostID: host.id) }),
              current.pools.allSatisfy({ pool in
                  !BastionID.isValid(pool.providerID) || current.keys.contains {
                      $0.id == pool.providerID && $0.name.utf8.elementsEqual(pool.name.utf8)
                  }
              })
        else { return [] }
        // The host counts owner keys and every alternative, including dormant ones.
        let stored = (current.pools + current.inactivePools).reduce(current.keys.count) { count, pool in
            count + pool.keys.count(where: { $0.keyID != "primary" })
        }
        guard stored < Limits.vaultKeysMax else { return [] }
        return allCases.filter { !$0.taken(in: current) }
    }

    @MainActor func start(in feed: VaultFeed, shown: VaultPageFacts) {
        guard Self.available(in: feed, shown: shown).contains(self) else { return }
        feed.add()
        guard feed.facts.visit == shown.visit, feed.facts.listing == shown.listing else { return }
        choose(in: feed, shown: feed.facts)
    }

    @MainActor func choose(in feed: VaultFeed, shown: VaultPageFacts) {
        feed.during(shown.visit) {
            let current = feed.facts
            guard shown.adding, shown.host?.isReady == true, let id = shown.hostID,
                  id == current.hostID, current.host?.isReady == true,
                  current.listing == shown.listing, current.poolEnabled,
                  current.adding, current.addBusy == nil, current.poolBusy == nil,
                  !taken(in: current), !taken(in: shown),
                  feed.draft(VaultFeed.newName).isEmpty, feed.draft(VaultFeed.newValue).isEmpty else { return }
            feed.type(rawValue, row: VaultFeed.newName, hostID: id)
        }
    }
}

struct VaultAvailableServices: View {
    let tokens: StyleTokens
    let facts: VaultPageFacts
    @ObservedObject var feed: VaultFeed
    @ObservedObject private var providers: VoiceProvidersFeed
    @State private var visit: UUID?

    init(tokens: StyleTokens, facts: VaultPageFacts, feed: VaultFeed) {
        self.tokens = tokens
        self.facts = facts
        self.feed = feed
        providers = feed.providers
    }

    var body: some View {
        let available = VaultServiceName.available(in: feed, shown: facts)
        if !available.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("These shortcuts only name stored keys. Bastion won’t connect the services or use these keys automatically.")
                    .foregroundStyle(AgentsMetrics.mute(tokens))
                    .text(tokens, VaultMetrics.useFont, leading: VaultMetrics.useLeading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, VaultMetrics.underSpacing)
                ForEach(available, id: \.self) { service in
                    row(service, visit: visit)
                }
            }
            .onAppear { visit = UUID() }
            .onDisappear { visit = nil }
        }
    }

    private func row(_ service: VaultServiceName, visit shown: UUID?) -> some View {
        let detail = service.detail
        let mute = AgentsMetrics.mute(tokens)
        return HStack(spacing: VaultMetrics.rowSpacing) {
            Image(systemName: detail.symbol)
                .foregroundStyle(Color(tokens.soft))
                .frame(width: VaultMetrics.tile, height: VaultMetrics.tile)
                .background(RoundedRectangle(cornerRadius: VaultMetrics.tileRadius).fill(tokens.pressShade))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(service.rawValue).foregroundStyle(Color(tokens.text))
                    .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                Text(detail.purpose).foregroundStyle(mute)
                    .text(tokens, VaultMetrics.useFont, leading: VaultMetrics.useLeading)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Text("Not set").foregroundStyle(mute).text(tokens, SettingsMetrics.noteFont)
            AgentsButton(title: "Add", small: true, isEnabled: shown != nil, tokens: tokens) {
                guard let shown, visit == shown else { return }
                service.start(in: feed, shown: facts)
                if feed.facts.adding { visit = nil }
            }
            .accessibilityLabel("Add \(service.rawValue) key")
            .accessibilityHint("Opens Add a key with this name. Saving does not connect the service.")
        }
        .frame(minHeight: VaultMetrics.rowHeight)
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
