import PitwallKit
import Testing

@testable import PitwallMacUI

// The X tab of the Ideas page holds the sign-in while no Mac is signed in to X (`DashboardXSetup`).

@MainActor @Test func xsetup_theXTabOffersTheSignInOnlyWhileNoMacIsSignedIn() throws {
    let hosts = A1802Hosts()
    hosts.chips = [hosts.chips[0]]
    let model = a1802Model(hosts)
    let ideas = DashboardIdeas.of(model)
    let x = DashboardX.of(model)
    x.refresh()
    try hosts.answerLast("home", a1802Page([], account: a1802Account(signedIn: false)), isListXPosts)
    #expect(x.line == .signIn)
    #expect(!DashboardXSetup.shows(ideas, x), "the tab All keeps its list")
    ideas.show(kind: .x)
    #expect(DashboardXSetup.shows(ideas, x))
    ideas.search("design")
    #expect(!DashboardXSetup.shows(ideas, x), "a search says what it found, not how to sign in")
    ideas.search("")

    // Signed in: the empty tab says to bookmark a post, as before.
    x.refresh(again: true)
    try hosts.answerLast("home", a1802Page([]), isListXPosts)
    try hosts.answerLast("home", a1802Synced(0), isSyncX)
    #expect(!DashboardXSetup.shows(ideas, x))
}

@MainActor @Test func xsetup_theClientIDTypedOnThePageGoesToTheVaultOfTheFirstMac() throws {
    let hosts = A1802Hosts()
    let model = a1802Model(hosts)
    model.registeredApp = { nil }
    let feed = DashboardXSetup.feed(of: model, commands: hosts.commands)
    #expect(DashboardXSetup.feed(of: model, commands: hosts.commands) === feed, "one feed for the page")
    feed.appeared()
    var x = PWVaultKey()
    x.keyID = VaultX.keyID
    x.name = "X"
    x.builtin = true
    var vault = PWVault()
    vault.keys = [x]
    try hosts.answerLast("home", .success(.vault(vault))) { if case .listVault = $0 { true } else { false } }
    try hosts.answerLast("home", .success(.xAccount(a1802Account(signedIn: false)))) { if case .readXAccount = $0 { true } else { false } }
    #expect(feed.facts.phase == .shown && feed.facts.row(VaultX.keyID)?.editing == true)
    #expect(feed.facts.account == .noClientID)

    feed.type("  my-client-id \n", row: VaultX.keyID, hostID: "home")
    feed.save(VaultX.keyID, hostID: "home")
    let set = hosts.commands { if case .setVaultKey(let set) = $0 { set } else { nil } }
    #expect(set.map(\.hostID) == ["home"] && set.first?.value.keyID == VaultX.keyID && set.first?.value.value == "my-client-id")
    #expect(feed.draft(VaultX.keyID).isEmpty, "the value leaves the field once sent")
}
