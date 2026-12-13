import SwiftUI
import Testing

@testable import BastionPhoneUI

@MainActor @Test func a3225_placesMatchTitleAliasAndLocalDetails() throws {
    var values = PhoneDrawerSample.values
    values.needsDetail = "Not up to date · 2 agents are stopped on you"
    values.machines = [PhoneSample.charlot]
    values.machines[0].machine.name = "Home Mac mini"
    func matches(_ term: String) -> [PhoneDrawerSearchPlace] {
        PhoneDrawerSearchPlace.find(term, in: values, loadedIdeas: 3)
    }
    for term in ["", "  \n ", "....", "board", "voice asks"] {
        #expect(matches(term).isEmpty)
    }
    #expect(matches("  hÓmE  ").map(\.id) == [.dashboard, .machines])
    #expect(matches("dash").map(\.id) == [.dashboard])
    #expect(matches("mach").map(\.id) == [.machines, .dashboard])
    #expect(matches("hom MAC").map(\.id) == [.dashboard, .machines])
    #expect(matches("hom MINI").map(\.id) == [.machines])
    #expect(matches("needs you").first?.detail == values.needsDetail)
    #expect(matches("asks idea").first?.detail == "3 ideas loaded · Talks · Asks")
    #expect(matches("net VOi").map(\.id) == [.settings])
    #expect(matches("today").map(\.id) == [.dashboard])
}

@MainActor @Test func a3225_placesAlongsideAnIdeaDoNotLoadOrHideIt() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let file = PendingIdeasFile(folder: temp.folder)
    try file.write([a1001_sample("Settings for voice")])
    let host = A1803Host()
    let store = IdeasStore(file: file, host: host.seam, x: a1803_store(host))
    let found = PhoneDrawerSearch.find("Settings", in: store)
    let idea = try #require(found.rows.first)
    #expect(idea.route(in: store) != nil)
    #expect(found.loadedIdeas == 1)
    let values = PhoneDrawerSample.values
    let matches = PhoneDrawerSearchPlace.find("Settings", in: values, loadedIdeas: found.loadedIdeas)
    #expect(matches.map(\.id) == [.settings])
    #expect(host.commands.isEmpty)
}

@MainActor @Test func a3225_onlyLiveSearchCanDismissAndRoute() {
    let host = NeedsYouChiefSample.host
    let values = PhoneDrawerValues(groupHosts: [PhoneDrawerGroups(host, machine: "Home", connection: nil)], ideasHostVersion: 1)
    var events: [String] = []
    var actions = PhoneDrawerActions(
        openDashboard: { events.append("dashboard") },
        openNeedsYou: { events.append("needsYou") },
        openIdeas: { events.append("ideas") },
        openSettings: { events.append("settings") },
        openMachines: { events.append("machines") },
        canOpenPlaces: { values.samePlaces(hosts: [host], ideasVersion: 1) })
    func tap(_ id: PhoneDrawerSearchPlace.ID, query: String? = nil) {
        actions.openPlace(id, query: query ?? id.rawValue, term: id.rawValue) { events.append("dismiss") }
    }
    for id: PhoneDrawerSearchPlace.ID in [.dashboard, .needsYou, .ideas, .settings, .machines] {
        tap(id)
        #expect(events == ["dismiss", id.rawValue])
        events.removeAll()
    }
    tap(.settings, query: "changed")
    actions.canOpenPlaces = { false }
    tap(.ideas)
    actions.canOpenPlaces = { values.samePlaces(hosts: [host], ideasVersion: 2) }
    tap(.ideas)
    var replacement = host
    replacement.record.firstHostID = "replaced"
    actions.canOpenPlaces = { [replacement] in values.samePlaces(hosts: [replacement], ideasVersion: 1) }
    tap(.machines)
    #expect(!values.samePlaces(hosts: [], ideasVersion: 1))
    #expect(events.isEmpty)
}

@MainActor @Test func a3225_accessiblePlaceAtNarrowWidth() throws {
    let place = try #require(PhoneDrawerSearchPlace.find("network", in: PhoneDrawerSample.values, loadedIdeas: 0).first)
    var tapped = false
    let row = PhoneDrawerSearchRow(place: place) { tapped = true }
    let (window, view) = PhoneSnapshot.laidOutView(of: row.frame(width: 280), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let node = try #require(a3012Nodes(view).first { $0.id == "drawer.place.settings" })
    #expect(row.spoken.contains(place.title) && row.spoken.contains(place.detail))
    #expect(node.press())
    #expect(tapped)
}
