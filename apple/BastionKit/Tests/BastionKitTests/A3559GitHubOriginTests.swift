import BastionKit
import Testing

@Test func a3559_originsKeepShipRecognitionSeparateFromDisplay() {
    let longest = String(repeating: "a", count: 100)
    for prefix in ["https://github.com/", "git@github.com:", "ssh://git@github.com/"] {
        #expect(GitHubOrigin.matches(prefix))
        #expect(GitHubOrigin.repository(prefix + "Owner_1/.github.git") == "Owner_1/.github")
        #expect(GitHubOrigin.repository(prefix + "a.b/mono-repo") == "a.b/mono-repo")
        #expect(GitHubOrigin.repository(prefix + "Org/app.git.git") == "Org/app.git")
        #expect(GitHubOrigin.repository(prefix + longest + "/" + longest) == longest + "/" + longest)
        for path in ["", "/", "/repo", "owner/", "/a/b", "one/two/three", "x/y/", "x//y", "./y", "x/..", "x/...git",
                     "x/.git", "-x/y", "x/-y", "x/y?value", "x/y#ref", "x/%2F", "x/é", "x/y\n", "a@b/c", "x/with spaces",
                     longest + "a/b", "a/" + longest + "b.git"] {
            #expect(GitHubOrigin.matches(prefix + path))
            #expect(GitHubOrigin.repository(prefix + path) == nil)
        }
    }
    for origin in ["https://example@github.com/a/b", "https://github.com:443/a/b", "https://github.com.test/a/b",
                   "http://github.com/a/b", "ssh://github.com/a/b", "file:///a/b", "a/b", "/Users/example/.git"] {
        #expect(!GitHubOrigin.matches(origin))
        #expect(GitHubOrigin.repository(origin) == nil)
    }
}
