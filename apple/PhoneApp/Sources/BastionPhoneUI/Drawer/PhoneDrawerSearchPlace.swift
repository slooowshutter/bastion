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
        case dashboard, needsYou, ideas, settings, machines, chief, bookmarks
    }

    let id: ID
    let title: String
    let symbol: String
    let detail: String
    var hosts: [PhoneDrawerGroups] = []
    var ideasVersion: Int?

    static func find(_ query: String, in values: PhoneDrawerValues, loadedIdeas: Int) -> [Self] {
        guard let terms = PhoneDrawerSearchTerms(query) else { return [] }
        let names = values.groupHosts.isEmpty ? values.machines.map(\.machine.name) : values.groupHosts.map(\.machine)
        let ideas = loadedIdeas == 1 ? "1 idea loaded" : "\(loadedIdeas) ideas loaded"
        var places = [
            Self(id: .dashboard, title: "Dashboard", symbol: "square.grid.2x2", detail: "Home · Usage, today, machines"),
            Self(id: .needsYou, title: "Needs you", symbol: "hand.raised", detail: values.needsDetail ?? "\(values.needsYou) waiting"),
            Self(id: .ideas, title: "Ideas", symbol: "lightbulb", detail: "\(ideas) · Talks · Asks"),
            Self(id: .settings, title: "Settings", symbol: "gearshape", detail: "Accounts, voice, network, notifications"),
            Self(id: .machines, title: "Machines", symbol: "desktopcomputer", detail: names.joined(separator: ", ")),
        ]
        // Chief lists every connected Mac. X belongs only to the first paired Mac.
        let hosts = values.groupHosts
        let unique = Set(hosts.map(\.recordID)).count == hosts.count
        func connected(_ host: PhoneDrawerGroups) -> Bool {
            unique && !host.recordID.isEmpty && host.current && host.connectionID != nil
                && host.hostID?.isEmpty == false && host.epoch != nil
        }
        if hosts.contains(where: connected) {
            places.append(Self(id: .chief, title: "Chief", symbol: "bubble.left.and.bubble.right",
                               detail: values.chiefWorking ? "Threads · Working" : "Threads", hosts: hosts))
        }
        if let first = hosts.first, connected(first) {
            let unread = values.bookmarksUnread
            places.append(Self(id: .bookmarks, title: "X Bookmarks", symbol: "bookmark",
                               detail: unread > 0 ? "Saved posts · \(unread) unread" : "Saved posts",
                               hosts: hosts, ideasVersion: values.ideasHostVersion))
        }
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
    @MainActor func offers(_ place: PhoneDrawerSearchPlace) -> Bool {
        guard place.id == .chief || place.id == .bookmarks else { return true }
        guard let model = searchActions?.model, !place.hosts.isEmpty, place.hosts == PhoneDrawerGroups.live(model)
        else { return false }
        if place.id == .chief { return true }
        guard let source = searchIdea, let owner = place.hosts.first, source.owner == owner,
              source.store.x.recordID == owner.recordID, source.version == place.ideasVersion,
              !source.store.x.olderHost else { return false }
        return source.state(nil) == .ready
    }

    @MainActor func openPlace(
        _ id: PhoneDrawerSearchPlace.ID, query: String, term: String, source: PhoneDrawerSearchPlace? = nil,
        dismissSearch: () -> Void
    ) {
        guard !term.isEmpty, query.trimmingCharacters(in: .whitespacesAndNewlines) == term, canOpenPlaces() else { return }
        if id == .chief || id == .bookmarks {
            guard let source, source.id == id, offers(source) else { return }
        }
        dismissSearch()
        switch id {
        case .dashboard: openDashboard()
        case .chief: openChief()
        case .bookmarks: openBookmarks()
        case .needsYou: openNeedsYou()
        case .ideas: openIdeas()
        case .settings: openSettings()
        case .machines: openMachines()
        }
    }
}
