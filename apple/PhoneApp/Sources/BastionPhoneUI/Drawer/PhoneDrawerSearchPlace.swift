import Foundation

struct PhoneDrawerSearchPlace: Identifiable, Equatable, Sendable {
    enum ID: String, Sendable {
        case dashboard, needsYou, ideas, settings, machines
    }

    let id: ID
    let title: String
    let symbol: String
    let detail: String

    static func find(_ query: String, in values: PhoneDrawerValues, loadedIdeas: Int) -> [Self] {
        func words(_ text: String) -> [Substring] {
            text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
                .split { !$0.isLetter && !$0.isNumber }
        }
        let terms = words(query)
        guard let first = terms.first else { return [] }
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
        var titles: [Self] = []
        var details: [Self] = []
        for place in places {
            let title = words(place.title + (place.id == .dashboard ? " Home" : ""))
            let text = title + words(place.detail)
            guard terms.allSatisfy({ term in text.contains { $0.hasPrefix(term) } }) else { continue }
            if title.contains(where: { $0.hasPrefix(first) }) { titles.append(place) }
            else { details.append(place) }
        }
        return titles + details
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
