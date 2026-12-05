import Foundation
import Testing

@testable import BastionKit

// Card A3012, the follow-up of a security review: the address of a PR that a
// host gives is shown and opened only through `ChiefLinks`, which takes an
// https address with a host and no user, and labels GitHub's PR path.

@Test func a3012_aLinkThatIsNotHttpsIsRefused() {
    #expect(ChiefLinks.pullRequest("javascript:alert(document.cookie)") == nil)
    #expect(ChiefLinks.pullRequest("JavaScript://github.com/%0Aalert(1)") == nil)
    #expect(ChiefLinks.pullRequest("http://github.com/bern-builds/bastion/pull/176") == nil)
    #expect(ChiefLinks.pullRequest("file:///etc/passwd") == nil)
    #expect(ChiefLinks.pullRequest("data:text/html,<script>alert(1)</script>") == nil)
    #expect(ChiefLinks.pullRequest("github.com/bern-builds/bastion/pull/176") == nil)
    #expect(ChiefLinks.pullRequest("") == nil)
}

@Test func a3012_aLinkWithAUserOrNoHostIsRefused() {
    // A user before the host reads as another site: "github.com@evil.example" is evil.example.
    #expect(ChiefLinks.pullRequest("https://user@evil.example/") == nil)
    #expect(ChiefLinks.pullRequest("https://github.com@evil.example/bern/bastion/pull/1") == nil)
    #expect(ChiefLinks.pullRequest("https://user:secret@github.com/bern/bastion/pull/1") == nil)
    #expect(ChiefLinks.pullRequest("https://:secret@github.com/") == nil)
    // An empty host.
    #expect(ChiefLinks.pullRequest("https:///bern/bastion/pull/1") == nil)
    #expect(ChiefLinks.pullRequest("https://") == nil)
    // Not an address at all.
    #expect(ChiefLinks.pullRequest("https://evil example/") == nil)
}

@Test func a3012_aGitHubPullRequestIsLabelledByItsNumber() throws {
    let address = ChiefSamples.pullRequest(176)
    let link = try #require(ChiefLinks.pullRequest(address))
    #expect(link.label == "PR #176" && link.url.absoluteString == address)
    #expect(ChiefLinks.pullRequest(" \(address)\n")?.label == "PR #176")
    #expect(ChiefLinks.pullRequest("HTTPS://github.com/bern-builds/bastion/pull/9")?.label == "PR #9")
    // Any other path of the site: labelled by its host.
    #expect(ChiefLinks.pullRequest("https://github.com/bern-builds/bastion/pull/176/files")?.label == "github.com")
    #expect(ChiefLinks.pullRequest("https://github.com/bern-builds/bastion/pull/abc")?.label == "github.com")
    #expect(ChiefLinks.pullRequest("https://github.com/pull/176")?.label == "github.com")
}

@Test func a3012_aGitLabMergeRequestIsLabelledByItsHost() throws {
    let link = try #require(ChiefLinks.pullRequest("https://gitlab.com/bern-builds/bastion/-/merge_requests/42"))
    #expect(link.label == "gitlab.com")
    #expect(link.url.absoluteString == "https://gitlab.com/bern-builds/bastion/-/merge_requests/42")
    #expect(ChiefLinks.pullRequest("https://Git.Example.com:8443/team/app/-/merge_requests/7")?.label == "git.example.com")
}
