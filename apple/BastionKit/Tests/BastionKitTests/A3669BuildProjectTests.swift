import BastionKit
import Foundation
import Testing

private func a3669Project(_ id: String, _ name: String) -> BNProject {
    var project = BNProject()
    project.projectID = id
    project.name = name
    project.kind = .git
    return project
}

@Test func a3669_wholeNamesOnlyAndNoAmbiguity() {
    let fight = a3669Project("p-fight", "FitFight")
    let live = a3669Project("p-live", "F1 Live")
    let projects = [fight, live, a3669Project("p-ide", "IDE")]
    #expect(BuildProjectMatch.named(in: "Idea for (FITFIGHT).", projects: projects) == fight)
    #expect(BuildProjectMatch.named(in: "Try F1 Live, then F1 Live again", projects: projects) == live)
    for text in [
        "League and gym", "Pit stop", "Idea", "FitFight-dev", "my_FitFight", "F1 Live and FitFight",
        "https://example.net/FitFight", "FitFight.example", "@FitFight", "#FitFight", "me@FitFight",
        "[F1 Live](https://example.net)", "F1 @someone Live"
    ] {
        #expect(BuildProjectMatch.named(in: text, projects: projects) == nil)
    }
}

@Test func a3669_matchingPostWordsExcludeLinkLabelsMentionsAndLaterLines() throws {
    let url = try #require(URL(string: "https://example.net/"))
    let project = a3669Project("post-project", "Bastion")
    let links: [XPostContent.Segment] = [
        .link(shown: "Bastion", url: url), .text(" and "), .mention("Bastion", url: url), .text("\nBastion")
    ]
    #expect(BuildProjectMatch.named(in: links, projects: [project]) == nil)
    #expect(BuildProjectMatch.named(in: [.text("Improve Bastion ")] + links, projects: [project]) == project)
}

@Test func a3669_rejectsDuplicateOrIneligibleProjects() {
    let project = a3669Project("p-é", "Blend")
    var folder = project
    folder.kind = .folder
    var chief = project
    chief.chief = true
    for projects in [
        [folder], [chief], [a3669Project("", "Blend")], [a3669Project("a", "")],
        [project, a3669Project("b", "BLEND")], [project, a3669Project("p-e\u{301}", "Other")]
    ] {
        #expect(BuildProjectMatch.named(in: "Use Blend.", projects: projects) == nil)
    }
}
