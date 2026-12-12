import BastionKit
import Testing

@testable import BastionMacUI

private func bugIdea(_ id: String, minutesAgo: Int64, photo: String) -> BNIdea {
    var idea = BNIdea()
    idea.ideaID = id
    idea.title = id
    idea.createdMs = 1_794_493_380_000 - minutesAgo * 60_000
    var picture = BNIdeaPhoto()
    picture.photoID = photo
    idea.photos = [picture]
    return idea
}

@MainActor @Test func bug_refreshRetriesThePhotoOfTheIdeaShownAfterANewerIdeaCame() throws {
    var sent: [(command: BNCommand.OneOf_Body, done: @MainActor (DashboardCommands.Answer) -> Void)] = []
    let chip = HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#4ade80")
    let commands = DashboardCommands(
        hosts: { [WorkHost(chip: chip, work: WorkState())] }, isReady: { _ in true }, send: { _, command, done in sent.append((command, done)) })
    let defaults = MemoryDefaults()
    let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
    DashboardCommands.register(commands, for: model)
    let ideas = DashboardIdeas.of(model)
    func answerList(_ list: [BNIdea]) throws {
        let ask = try #require(sent.last { if case .listIdeas = $0.command { true } else { false } })
        var result = BNIdeaList()
        result.ideas = list
        ask.done(.success(.ideas(result)))
    }
    func photoReads() -> Int { sent.filter { if case .readIdeaPhoto = $0.command { true } else { false } }.count }
    func failPhoto() throws {
        let read = try #require(sent.last { if case .readIdeaPhoto = $0.command { true } else { false } })
        read.done(.failure(DashboardCommandFailure("no connection to this host")))
    }

    ideas.refresh()
    let x = bugIdea("x", minutesAgo: 5, photo: "x-1")
    try answerList([x])
    // The owner clicks the newest idea, its photo fails, then a newer idea arrives.
    let key = DashboardRowKey(hostID: "home", id: "x")
    ideas.pick(key)
    ideas.frontShown(key)
    let photo = DashboardRowKey(hostID: "home", id: "x-1")
    try failPhoto()
    #expect(ideas.photos[photo] == .failed("no connection to this host"))
    // A Refresh that brings the newer idea: it retries the photo once, which fails again.
    ideas.refresh(again: true)
    try failPhoto()
    try answerList([x, bugIdea("z", minutesAgo: 1, photo: "z-1")])
    #expect(photoReads() == 2)

    ideas.refresh(again: true)
    #expect(ideas.front?.id == key)
    #expect(photoReads() == 3)
}
