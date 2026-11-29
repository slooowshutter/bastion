import BastionKit
import Testing

@testable import BastionMacUI

// Review findings of part 17, cards A1701 and A1712.

/// A chat with no process yet (EXITED: a new one, until its machine starts it) whose prompt waits: it waits for the
/// machine, and after `SLOW_HINT_AFTER` its row says so (CONTRACTS-17.md 2.3 rule 3).
@Test func a1701_review_aPromptOfAChatWithNoProcessWaitsForItsMachine() {
    let wait = QueueReason.wait(workspaceStep: nil, isRunning: false, session: .exited)
    #expect(wait == .machine)
    #expect(QueueReason.text(wait, machine: "Home Mac", waited: Limits.slowHintAfter + 2) == "Waiting for Home Mac · 7 s")
}

/// The Dashboard's header counts the items of "Needs you" on every page: the store reads the hosts at each change of
/// the app, also while its page is not shown (CONTRACTS-17.md 10.4).
@MainActor @Test func a1712_review_theStoreFollowsTheHostsAlsoWhileItsPageIsNotShown() throws {
    let hosts = A1712Hosts()
    hosts.hosts = a1712Hosts(try Fixture.shellModel().hosts, A959States())
    let follower = A17Follower()
    let source = NeedsYouWorkSource(hosts: { hosts.hosts }, run: { _, _ in nil }, follow: { follower.changed = $0 })
    let work = NeedsYouWork(model: nil, source: source)
    let before = work.tests.count
    hosts.change("w-alpha") { $0.tests.append(a1712Item("login", "Log in", url: "/login")) }
    follower.changed?()
    #expect(work.tests.count == before + 1)
}

/// The change handler that a store gave its source.
@MainActor
private final class A17Follower {
    var changed: (@MainActor () -> Void)?
}
