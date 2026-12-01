import Foundation
import Testing

@testable import BastionKit

// The lead's fix of 23 Nov: a server of a plugin shows its own name, with
// the plugin as its detail (the panel showed `plugin:sales:gmail`).

@Test func a1200_aServerOfAPluginShowsItsNameAndThePlugin() {
    func child(_ name: String, _ status: String, detail: String = "") -> BNStartStepChild {
        var child = BNStartStepChild()
        child.name = name
        child.status = status
        child.detail = detail
        return child
    }
    let groups = StartSteps.serverGroups([
        child("plugin:sales:gmail", "failed", detail: "ENOENT"), child("plugin:marketing:gmail", "failed"),
        child("linear", "failed"), child("plugin:odd", "failed"), child("plugin::x", "failed"),
    ])
    let failed = groups[0].servers
    #expect(failed.map(\.name) == ["gmail", "gmail", "linear", "plugin::x", "plugin:odd"])
    #expect(failed.map(\.detail) == ["marketing", "sales · ENOENT", "", "", ""])
    #expect(Set(failed.map(\.id)).count == 5)
}
