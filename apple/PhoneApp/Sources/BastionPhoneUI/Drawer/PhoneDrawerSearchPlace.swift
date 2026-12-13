import Foundation

/// Places and commands share word boundaries, including multi-word and accented names.
struct PhoneDrawerSearchTerms: Sendable {
    private let terms: [Substring]
    private static let options: String.CompareOptions = [.diacriticInsensitive, .caseInsensitive]

    init?(_ query: String) {
        terms = Self.words(query)
        if terms.isEmpty { return nil }
    }

    private static func boundary(_ letter: Character) -> Bool { !letter.isLetter && !letter.isNumber }

    private static func words(_ text: String) -> [Substring] {
        text.folding(options: options, locale: .current).split(whereSeparator: boundary)
    }

    /// Keep indices in the original host text. A folded accent or ligature may
    /// have a different length, and overlapping prefixes should mark only once.
    func prefixes(in text: String) -> [Range<String.Index>] {
        text.split(whereSeparator: Self.boundary).compactMap { word in
            let bounds = word.startIndex..<word.endIndex
            return terms.compactMap { term in
                text.range(of: term, options: Self.options.union(.anchored), range: bounds, locale: .current)
            }.max { $0.upperBound < $1.upperBound }
        }
    }

    private func includes(_ words: [Substring]) -> Bool {
        terms.allSatisfy { term in words.contains { $0.hasPrefix(term) } }
    }

    func matches(_ text: String) -> Bool { includes(Self.words(text)) }

    func matches<T>(_ items: [T], title: (T) -> String, detail: (T) -> String, requireTitleWord: Bool = false) -> [T] {
        guard let first = terms.first else { return [] }
        var titles: [T] = []
        var details: [T] = []
        for item in items {
            let name = Self.words(title(item))
            let text = name + Self.words(detail(item))
            guard includes(text) else { continue }
            if name.contains(where: { $0.hasPrefix(first) }) {
                titles.append(item)
            } else if !requireTitleWord || terms.contains(where: { term in name.contains { $0.hasPrefix(term) } }) {
                details.append(item)
            }
        }
        return titles + details
    }
}

struct PhoneDrawerSearchPlace: Identifiable, Equatable, Sendable {
    enum ID: String, Sendable {
        case dashboard, needsYou, ideas, settings, machines
    }

    let id: ID
    let title: String
    let symbol: String
    let detail: String

    static func find(_ query: String, in values: PhoneDrawerValues, loadedIdeas: Int) -> [Self] {
        guard let terms = PhoneDrawerSearchTerms(query) else { return [] }
        let names = values.groupHosts.isEmpty ? values.machines.map(\.machine.name) : values.groupHosts.map(\.machine)
        let ideas = loadedIdeas == 1 ? "1 idea loaded" : "\(loadedIdeas) ideas loaded"
        let places = [
            Self(id: .dashboard, title: "Dashboard", symbol: "square.grid.2x2", detail: "Home · Usage, today, machines"),
            Self(id: .needsYou, title: "Needs you", symbol: "hand.raised", detail: values.needsDetail ?? "\(values.needsYou) waiting"),
            Self(id: .ideas, title: "Ideas", symbol: "lightbulb", detail: "\(ideas) · Talks · Asks"),
            Self(id: .settings, title: "Settings", symbol: "gearshape", detail: "Accounts, voice, network, notifications"),
            Self(id: .machines, title: "Machines", symbol: "desktopcomputer", detail: names.joined(separator: ", ")),
        ]
        // A title (including the Home alias) outranks a matching detail like “Home Mac”.
        return terms.matches(places, title: { $0.title + ($0.id == .dashboard ? " Home" : "") }, detail: \.detail)
    }
}

extension PhoneDrawerValues {
    func samePlaces(hosts: [PhoneHost], ideasVersion: Int) -> Bool {
        guard ideasVersion == ideasHostVersion, !hosts.isEmpty else { return false }
        return groupHosts.elementsEqual(hosts) { snapshot, live in
            snapshot.recordID == live.id && snapshot.hostID == live.record.firstHostID && snapshot.epoch == live.host.epoch
        }
    }
}

extension PhoneDrawerActions {
    @MainActor func openPlace(_ id: PhoneDrawerSearchPlace.ID, query: String, term: String, dismissSearch: () -> Void) {
        guard !term.isEmpty, query.trimmingCharacters(in: .whitespacesAndNewlines) == term, canOpenPlaces() else { return }
        dismissSearch()
        switch id {
        case .dashboard: openDashboard()
        case .needsYou: openNeedsYou()
        case .ideas: openIdeas()
        case .settings: openSettings()
        case .machines: openMachines()
        }
    }
}
