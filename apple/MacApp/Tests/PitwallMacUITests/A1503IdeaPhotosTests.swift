import AppKit
import ImageIO
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of card A1503 (CONTRACTS-15.md 6): the Ideas page of the Mac shows
// the photos and the link of an idea. Two hosts in memory that the test
// answers by hand, one command at a time: the values of the page for an idea
// with photos and a link, and for a `shared` one; each photo read once with
// `read_idea_photo`, on the idea's host, even when the idea is picked twice
// or its answer comes after another idea was picked; a photo that fails stays
// failed until Refresh; a later edit in the list reads the idea again. One
// test goes through a real `Connection` to a scripted host; the pictures are
// drawn off the screen, into /tmp/a1503-shots.

/// The fixture's moment: 2:23 PM, 12 November 2026, UTC.
private let a1503Now = Date(timeIntervalSince1970: 1_794_493_380)
private let a1503NowMs: Int64 = 1_794_493_380_000
private let a1503Shots = URL(fileURLWithPath: "/tmp/a1503-shots", isDirectory: true)

/// Two hosts in memory: each command waits in `sent` until the test answers it.
@MainActor
private final class A1503Hosts {
    struct Sent {
        let hostID: String
        let command: PWCommand.OneOf_Body
        let done: @MainActor (DashboardCommands.Answer) -> Void
    }

    var sent: [Sent] = []
    let chips = [
        HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#4ade80"),
        HostChip(id: "work", name: "Work Mac", shortName: "Work", colorHex: "#60a5fa"),
    ]
    var ready: Set<String> = ["home", "work"]
    /// The Dashboard whose pages ask these hosts: kept while the test holds the hosts (a page holds its model weakly).
    var model: DashboardModel?

    var commands: DashboardCommands {
        DashboardCommands(
            hosts: { [weak self] in self?.chips.map { WorkHost(chip: $0, work: WorkState()) } ?? [] },
            isReady: { [weak self] hostID in self?.ready.contains(hostID) ?? false },
            send: { [weak self] hostID, command, done in self?.sent.append(Sent(hostID: hostID, command: command, done: done)) })
    }

    /// The photos asked for, with their host, in the order they were asked.
    var photoReads: [DashboardRowKey] {
        sent.compactMap { if case .readIdeaPhoto(let read) = $0.command { DashboardRowKey(hostID: $0.hostID, id: read.photoID) } else { nil } }
    }

    /// The ideas read whole, with their host.
    var ideaReads: [DashboardRowKey] {
        sent.compactMap { if case .readIdea(let read) = $0.command { DashboardRowKey(hostID: $0.hostID, id: read.ideaID) } else { nil } }
    }

    /// Answers the last command sent to `hostID` that `matches`.
    func answerLast(_ hostID: String, _ answer: DashboardCommands.Answer, _ matches: (PWCommand.OneOf_Body) -> Bool) throws {
        let index = try #require(sent.lastIndex { $0.hostID == hostID && matches($0.command) })
        sent[index].done(answer)
    }

    /// Answers the read of the photo `key`.
    func answerPhoto(_ key: DashboardRowKey, _ answer: DashboardCommands.Answer) throws {
        try answerLast(key.hostID, answer) { if case .readIdeaPhoto(let read) = $0 { read.photoID == key.id } else { false } }
    }

    /// Answers the lists of both hosts: `home` with `ideas`, `work` with none.
    func answerLists(_ ideas: [PWIdea]) throws {
        try answerLast("home", a1503Ideas(ideas), isListIdeas)
        try answerLast("work", a1503Ideas([]), isListIdeas)
    }
}

@MainActor
private func a1503Model(_ hosts: A1503Hosts) -> DashboardModel {
    let defaults = MemoryDefaults()
    let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
    model.clock = { a1503Now }
    model.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    model.refresh()
    DashboardCommands.register(hosts.commands, for: model)
    hosts.model = model
    return model
}

private func a1503Photo(_ id: String, width: UInt32 = 1170, height: UInt32 = 2532) -> PWIdeaPhoto {
    var photo = PWIdeaPhoto()
    photo.photoID = id
    photo.mediaType = "image/jpeg"
    photo.width = width
    photo.height = height
    photo.bytes = 1000
    return photo
}

private func a1503Idea(
    _ id: String, _ title: String, minutesAgo: Int64, source: String = "voice", url: String = "", photos: [PWIdeaPhoto] = [],
    editedMinutesAgo: Int64? = nil
) -> PWIdea {
    var idea = PWIdea()
    idea.ideaID = id
    idea.title = title
    idea.body = "What it is about."
    idea.source = source
    idea.createdMs = a1503NowMs - minutesAgo * 60_000
    idea.deviceID = "phone"
    idea.url = url
    idea.photos = photos
    idea.editedMs = editedMinutesAgo.map { a1503NowMs - $0 * 60_000 } ?? 0
    return idea
}

private func a1503Ideas(_ ideas: [PWIdea]) -> DashboardCommands.Answer {
    var list = PWIdeaList()
    list.ideas = ideas
    return .success(.ideas(list))
}

/// A JPEG of one color, `width` by `height` pixels, as the phone sends one.
private func a1503JPEG(width: Int, height: Int) throws -> Data {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(srgbRed: 0.3, green: 0.5, blue: 0.8, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
}

private func a1503PhotoAnswer(_ id: String, _ data: Data) -> DashboardCommands.Answer {
    var photo = PWIdeaPhotoData()
    photo.photoID = id
    photo.mediaType = "image/jpeg"
    photo.data = data
    return .success(.ideaPhotoData(photo))
}

private func isListIdeas(_ body: PWCommand.OneOf_Body) -> Bool {
    if case .listIdeas = body { return true }
    return false
}

private func isReadIdea(_ body: PWCommand.OneOf_Body) -> Bool {
    if case .readIdea = body { return true }
    return false
}

/// The Dashboard of `model` on its Ideas page, drawn at `size` off the screen into `name`: the share of its pixels
/// that are not the tab's background.
@MainActor
private func a1503Draw(_ model: DashboardModel, size: NSSize, name: String) throws -> Double {
    model.page = .ideas
    let view = NSHostingView(rootView: DashboardView(model: model))
    let window = host(view, size: size)
    view.layoutSubtreeIfNeeded()
    let png = try Snapshotter.png(of: view, size: size)
    window.close()
    try FileManager.default.createDirectory(at: a1503Shots, withIntermediateDirectories: true)
    try png.write(to: a1503Shots.appendingPathComponent(name))
    return inkShare(of: png, background: model.look.tokens.work.color())
}

// MARK: - The values of the page

@MainActor @Test func a1503_anIdeaWithPhotosAndALinkShowsThemInItsRowAndInFront() throws {
    let hosts = A1503Hosts()
    let model = a1503Model(hosts)
    let ideas = DashboardIdeas.of(model)
    ideas.refresh()
    let idea = a1503Idea(
        "i-1", "Leagues by city", minutesAgo: 40, url: "https://www.x.com/levelsio/status/1859?lang=en",
        photos: [a1503Photo("p-1"), a1503Photo("p-2", width: 1600, height: 1200)], editedMinutesAgo: 12)
    try hosts.answerLists([idea, a1503Idea("i-2", "Older", minutesAgo: 90)])

    // The row: its photo mark with their count; the other row has none.
    let row = try #require(ideas.front)
    #expect(row.id == DashboardRowKey(hostID: "home", id: "i-1"))
    #expect(row.idea.photos.count == 2 && ideas.rows.last?.idea.photos.isEmpty == true)
    #expect(DashboardIdeasWords.photos(2) == "2 photos" && DashboardIdeasWords.photos(1) == "1 photo")
    // In front: how it came, when it was edited, its link's site and path.
    #expect(DashboardIdeasWords.came(row) == "Said by voice")
    #expect(DashboardIdeasWords.edited(row.idea.editedMs, in: model) == "edited 12m ago")
    #expect(DashboardIdeasWords.edited(a1503NowMs - 1_500 * 60_000, in: model) == "edited yesterday")
    #expect(DashboardIdeasWords.edited(0, in: model) == nil)
    let link = try #require(row.link)
    #expect(link.site == "x.com" && link.path == "/levelsio/status/1859?lang=en")
    #expect(link.url.absoluteString == "https://www.x.com/levelsio/status/1859?lang=en")
    #expect(ideas.rows.last?.link == nil)

    // Shown: read whole, then each photo in its order, on the idea's own host.
    hosts.sent = []
    ideas.frontShown(row.id)
    #expect(hosts.ideaReads == [row.id])
    let keys = [DashboardRowKey(hostID: "home", id: "p-1"), DashboardRowKey(hostID: "home", id: "p-2")]
    #expect(hosts.photoReads == keys && ideas.photoKeys(of: row) == keys)
    #expect(keys.allSatisfy { ideas.photos[$0] == .reading })

    // One comes: its thumbnail is small, in the photo's shape. One fails: it says why, and stays so.
    try hosts.answerPhoto(keys[1], a1503PhotoAnswer("p-2", try a1503JPEG(width: 1600, height: 1200)))
    guard case .shown(let image)? = ideas.photos[keys[1]] else {
        Issue.record("the photo is not shown: \(String(describing: ideas.photos[keys[1]]))")
        return
    }
    #expect(image.thumbnail.width == DashboardIdeaPhotoImage.thumbnailEdge && image.thumbnail.height == 480)
    #expect(image.large?.width == 1600 && image.large?.height == 1200, "the sheet draws it whole")
    try hosts.answerPhoto(keys[0], .failure(DashboardCommandFailure("NOT_FOUND")))
    #expect(ideas.photos[keys[0]] == .failed("NOT_FOUND"))
    #expect(DashboardIdeasWords.couldNotLoad == "Could not load")

    // The row of photos draws each state: the photo, the grey square, ones on their way; past its width it goes on
    // under, every photo in sight.
    let onTheirWay = (3...5).map { DashboardRowKey(hostID: "home", id: "p-\($0)") }
    let states = ideas.photos.merging(onTheirWay.map { ($0, DashboardIdeaPhotoState.reading) }) { $1 }
    let strip = NSHostingView(
        rootView: DashboardIdeaPhotoRow(look: model.look, keys: keys + onTheirWay, states: states) { _ in }
            .padding(20).frame(width: 460, alignment: .topLeading).background(Color(model.look.tokens.work)))
    #expect(strip.fittingSize.height == 40 + 2 * DashboardIdeaPhotoMetrics.side + DashboardIdeaPhotoMetrics.gap, "two rows: \(strip.fittingSize)")
    let stripWindow = host(strip, size: NSSize(width: 460, height: 300))
    let stripPNG = try Snapshotter.png(of: strip, size: NSSize(width: 460, height: 300))
    stripWindow.close()
    try FileManager.default.createDirectory(at: a1503Shots, withIntermediateDirectories: true)
    try stripPNG.write(to: a1503Shots.appendingPathComponent("photo-row.png"))
    #expect(inkShare(of: stripPNG, background: model.look.tokens.work.color()) > 0.05)

    // The page draws the photo and the link. Shown again, it asks once more for the photo that failed.
    #expect(try a1503Draw(model, size: NSSize(width: 1280, height: 800), name: "values-wide.png") > 0.05)
    #expect(try a1503Draw(model, size: NSSize(width: 720, height: 900), name: "values-narrow.png") > 0.05)
    #expect(hosts.photoReads.filter { $0 == keys[0] }.count == 2, "one more ask with the page's read of the list, not one for each picture")
    #expect(hosts.photoReads.filter { $0 == keys[1] }.count == 1)
}

@MainActor @Test func a1503_aSharedIdeaSaysSoInItsRowInFrontAndInItsTranscript() throws {
    let hosts = A1503Hosts()
    let model = a1503Model(hosts)
    let ideas = DashboardIdeas.of(model)
    ideas.refresh()
    try hosts.answerLists([
        a1503Idea("i-shared", "A shared link", minutesAgo: 5, source: "shared", url: "https://docs.stripe.com/billing"),
        a1503Idea("i-typed", "A typed one", minutesAgo: 10, source: "typed"),
        a1503Idea("i-voice", "A said one", minutesAgo: 20),
    ])
    let rows = ideas.rows
    #expect(rows.map(\.isShared) == [true, false, false] && rows.map(\.isVoice) == [false, false, true])
    #expect(rows.map { DashboardIdeasWords.source($0).word } == ["Shared", "Typed", "Voice"])
    #expect(rows.map { DashboardIdeasWords.source($0).glyph } == ["square.and.arrow.up", "keyboard", "waveform"])
    #expect(rows.map(DashboardIdeasWords.came) == ["Shared from the phone", "Typed on the phone", "Said by voice"])
    #expect(rows.map(DashboardIdeasWords.noTranscript) == [
        "No transcript: this idea was shared.", "No transcript: this idea was typed.", "No transcript was saved with this idea.",
    ])
    #expect(DashboardIdeasWords.from.contains("shared"))
    // Never edited: no "edited". Its link, and no photo to read.
    let shared = try #require(ideas.front)
    #expect(DashboardIdeasWords.edited(shared.idea.editedMs, in: model) == nil)
    #expect(shared.link?.site == "docs.stripe.com" && shared.link?.path == "/billing")
    hosts.sent = []
    ideas.frontShown(shared.id)
    #expect(hosts.ideaReads == [shared.id] && hosts.photoReads.isEmpty)
    var whole = a1503Idea("i-shared", "A shared link", minutesAgo: 5, source: "shared", url: "https://docs.stripe.com/billing")
    whole.body = "Read before Friday."
    try hosts.answerLast("home", .success(.idea(whole)), isReadIdea)
    #expect(ideas.current(shared)?.turns.isEmpty == true)
    #expect(try a1503Draw(model, size: NSSize(width: 1280, height: 800), name: "shared.png") > 0.01)
}

// MARK: - Each photo once

@MainActor @Test func a1503_eachPhotoIsReadOnceEvenWhenTheIdeaIsPickedTwice() throws {
    let hosts = A1503Hosts()
    let model = a1503Model(hosts)
    let ideas = DashboardIdeas.of(model)
    ideas.refresh()
    try hosts.answerLists([
        a1503Idea("a", "A", minutesAgo: 1, photos: [a1503Photo("a-1"), a1503Photo("a-2")]),
        a1503Idea("b", "B", minutesAgo: 2, photos: [a1503Photo("b-1")]),
    ])
    let a = DashboardRowKey(hostID: "home", id: "a")
    let b = DashboardRowKey(hostID: "home", id: "b")
    let a1 = DashboardRowKey(hostID: "home", id: "a-1")
    let a2 = DashboardRowKey(hostID: "home", id: "a-2")
    let b1 = DashboardRowKey(hostID: "home", id: "b-1")

    ideas.frontShown(a)
    #expect(hosts.photoReads == [a1, a2])
    // B is picked before A's photos come: B's own is read, and A's answers still count when they come.
    ideas.pick(b)
    ideas.frontShown(b)
    #expect(hosts.photoReads == [a1, a2, b1])
    try hosts.answerPhoto(a1, a1503PhotoAnswer("a-1", try a1503JPEG(width: 40, height: 30)))
    try hosts.answerPhoto(a2, .failure(DashboardCommandFailure("no connection to this host")))
    if case .shown? = ideas.photos[a1] {} else { Issue.record("a-1 is not kept: \(String(describing: ideas.photos[a1]))") }
    #expect(ideas.photos[a2] == .failed("no connection to this host"))

    // A picked again, and B again: no photo is asked for again, the one that failed neither, the one on its way neither.
    ideas.pick(a)
    ideas.frontShown(a)
    ideas.pick(b)
    ideas.frontShown(b)
    ideas.pick(a)
    ideas.frontShown(a)
    #expect(hosts.photoReads == [a1, a2, b1])
    #expect(ideas.photos[b1] == .reading)

    // Refresh asks once more for the photo of the idea in front that failed, and for it only.
    ideas.refresh(again: true)
    #expect(hosts.photoReads == [a1, a2, b1, a2])
    try hosts.answerPhoto(a2, a1503PhotoAnswer("a-2", try a1503JPEG(width: 30, height: 40)))
    if case .shown? = ideas.photos[a2] {} else { Issue.record("a-2 is not shown after Refresh") }
    ideas.refresh(again: true)
    ideas.frontShown(a)
    #expect(hosts.photoReads == [a1, a2, b1, a2])
}

@MainActor @Test func a1503_aPhotoThatIsNoImageOrAnotherAnswerSaysWhy() throws {
    let hosts = A1503Hosts()
    let model = a1503Model(hosts)
    let ideas = DashboardIdeas.of(model)
    ideas.refresh()
    try hosts.answerLists([a1503Idea("a", "A", minutesAgo: 1, photos: [a1503Photo("p-1"), a1503Photo("p-2"), a1503Photo("p-3")])])
    let row = try #require(ideas.front)
    ideas.frontShown(row.id)
    let keys = ideas.photoKeys(of: row)
    try hosts.answerPhoto(keys[0], a1503PhotoAnswer("p-1", Data("not a photo".utf8)))
    try hosts.answerPhoto(keys[1], a1503PhotoAnswer("p-other", try a1503JPEG(width: 10, height: 10)))
    try hosts.answerPhoto(keys[2], a1503Ideas([]))
    #expect(ideas.photos[keys[0]] == .failed("the photo is not an image"))
    #expect(ideas.photos[keys[1]] == .failed(DashboardCommandFailure.unexpected.text), "the bytes of another photo")
    #expect(ideas.photos[keys[2]] == .failed(DashboardCommandFailure.unexpected.text))
}

@MainActor @Test func a1503_aLaterEditInTheListReadsTheIdeaAgainWithItsNewPhotos() throws {
    let hosts = A1503Hosts()
    let model = a1503Model(hosts)
    let ideas = DashboardIdeas.of(model)
    ideas.refresh()
    let first = a1503Idea("a", "Before", minutesAgo: 30, photos: [a1503Photo("p-1")])
    try hosts.answerLists([first])
    let key = DashboardRowKey(hostID: "home", id: "a")
    ideas.frontShown(key)
    try hosts.answerLast("home", .success(.idea(first)), isReadIdea)
    try hosts.answerPhoto(DashboardRowKey(hostID: "home", id: "p-1"), a1503PhotoAnswer("p-1", try a1503JPEG(width: 20, height: 20)))
    #expect(hosts.ideaReads.count == 1 && hosts.photoReads.count == 1)

    // The owner edited it on the phone: a new title, a photo added. The list shows it at once; the whole idea is
    // older, so it is read again, and only the new photo.
    ideas.refresh(again: true)
    let edited = a1503Idea("a", "After", minutesAgo: 30, photos: [a1503Photo("p-1"), a1503Photo("p-2")], editedMinutesAgo: 2)
    try hosts.answerLists([edited])
    let row = try #require(ideas.front)
    #expect(ideas.current(row) == nil && ideas.shown(row).title == "After" && ideas.photoKeys(of: row).count == 2)
    ideas.frontShown(key)
    #expect(hosts.ideaReads == [key, key])
    #expect(hosts.photoReads.map(\.id) == ["p-1", "p-2"])
    try hosts.answerLast("home", .success(.idea(edited)), isReadIdea)
    #expect(ideas.current(row)?.idea.title == "After")
    // Read with its edit: shown again, nothing is read.
    ideas.frontShown(key)
    #expect(hosts.ideaReads.count == 2 && hosts.photoReads.count == 2)
}

// MARK: - The link and the sheet

@MainActor @Test func a1503_aLinkIsAWebLinkShownByItsSiteAndItsPath() throws {
    for refused in ["", "  ", "javascript:alert(1)", "ftp://x.com/a", "https://", "x.com/a", "mailto:a@b.c", "file:///etc/hosts"] {
        #expect(DashboardIdeaLink(refused) == nil, "\(refused)")
    }
    let bare = try #require(DashboardIdeaLink("HTTPS://WWW.Example.com/"))
    #expect(bare.site == "example.com" && bare.path.isEmpty)
    let spaced = try #require(DashboardIdeaLink(" https://x.com/a%20b?q=1 "))
    #expect(spaced.site == "x.com" && spaced.path == "/a b?q=1")
    // A line break or a hidden character in the path shows as its mark, never as itself.
    let hidden = try #require(DashboardIdeaLink("https://x.com/a%0Ab%E2%80%AEc"))
    #expect(!hidden.path.contains("\n") && !hidden.path.unicodeScalars.contains { $0.value == 0x202E })
}

@MainActor @Test func a1503_theSheetShowsThePhotoAsLargeAsThePageLetsIt() throws {
    // Larger than the page: as large as it lets, in its shape. Smaller: never past its pixels. A tiny page: a small sheet.
    #expect(DashboardIdeaPhotoSheet.box(pixels: CGSize(width: 4032, height: 3024), room: CGSize(width: 1280, height: 800)) == CGSize(width: 843, height: 632))
    #expect(DashboardIdeaPhotoSheet.box(pixels: CGSize(width: 1170, height: 2532), room: CGSize(width: 1280, height: 800)) == CGSize(width: 292, height: 632))
    #expect(DashboardIdeaPhotoSheet.box(pixels: CGSize(width: 200, height: 100), room: CGSize(width: 1280, height: 800)) == CGSize(width: 200, height: 100))
    #expect(DashboardIdeaPhotoSheet.box(pixels: CGSize(width: 2000, height: 2000), room: CGSize(width: 300, height: 200)) == CGSize(width: 240, height: 240))
    #expect(DashboardIdeasWords.photoPlace(1, of: 3, a1503Photo("p", width: 390, height: 844)) == "Photo 2 of 3 · 390 × 844")
    #expect(DashboardIdeasWords.photoPlace(0, of: 1, nil) == "Photo 1 of 1")
}

// MARK: - Through a real connection

@MainActor @Test func a1503_readIdeaPhotoReachesTheHostOnTheWire() async throws {
    let jpeg = try a1503JPEG(width: 300, height: 200)
    let idea = a1503Idea("i-wire", "With a photo", minutesAgo: 3, photos: [a1503Photo("p-wire", width: 300, height: 200)])
    try await withA35(answer: { command in
        switch command.body {
        case .listIdeas?:
            var list = PWIdeaList()
            list.ideas = [idea]
            return .ideas(list)
        case .readIdea?:
            return .idea(idea)
        case .readIdeaPhoto(let read)?:
            var photo = PWIdeaPhotoData()
            photo.photoID = read.photoID
            photo.mediaType = "image/jpeg"
            photo.data = jpeg
            return .ideaPhotoData(photo)
        default:
            return nil
        }
    }) { bench in
        let dashboard = try #require(bench.window.dock.controller.dashboard)
        let home = try #require(bench.window.shown.hosts.first { $0.id == Fixture.workHostID })
        let connection = bench.connection
        DashboardCommands.register(
            DashboardCommands(
                hosts: { [WorkHost(chip: home, work: WorkState())] }, isReady: { _ in true },
                send: { _, command, done in DashboardCommands.send(command, on: connection, done: done) }),
            for: dashboard.model)
        let ideas = DashboardIdeas.of(dashboard.model)
        ideas.refresh()
        try await a35Until("the list") { ideas.rows.count == 1 }
        let row = try #require(ideas.front)
        ideas.frontShown(row.id)
        let key = DashboardRowKey(hostID: home.id, id: "p-wire")
        try await a35Until("the photo") { if case .shown? = ideas.photos[key] { true } else { false } }
        let reads = await bench.commands { if case .readIdeaPhoto(let read) = $0 { read.photoID } else { nil } }
        #expect(reads == ["p-wire"])
        if case .shown(let image)? = ideas.photos[key] { #expect(image.data == jpeg && image.thumbnail.width == 300) }
    }
}

// MARK: - The fixture, drawn

@MainActor @Test func a1503_theFixtureShowsTheDigestWithItsTwoPhotosAndItsLink() throws {
    // The sample's photos: JPEG, within the limits, listed with their true size.
    #expect(DashboardSamples.photos.count == 2)
    for photo in DashboardSamples.photos {
        #expect(photo.data.starts(with: [0xFF, 0xD8, 0xFF]) && photo.data.count <= Limits.ideaPhotoMaxBytes && photo.mediaType == "image/jpeg")
    }
    let listed = DashboardSamples.ideas.flatMap(\.photos)
    #expect(listed.map(\.photoID) == DashboardSamples.photos.map(\.photoID))
    #expect(listed.map { Int($0.bytes) } == DashboardSamples.photos.map(\.data.count))
    #expect(listed.map { CGSize(width: Int($0.width), height: Int($0.height)) } == [CGSize(width: 390, height: 844), CGSize(width: 800, height: 600)])
    #expect(DashboardSampleHost.fixture().answer(.readIdeaPhoto(PWReadIdeaPhoto()), onHost: Fixture.workHostID) == .failure(DashboardCommandFailure("No photo has this ID.")))

    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    window.attachDashboardSample()
    let dashboard = try #require(window.dashboard)
    dashboard.model.refresh()
    let ideas = DashboardIdeas.of(dashboard.model)
    // The newest idea is in front, read at once with its two photos, its link and its edit.
    let front = try #require(ideas.front)
    #expect(front.title == "A morning digest of what the agents did overnight")
    let keys = ideas.photoKeys(of: front)
    #expect(keys.count == 2)
    let images = keys.compactMap { if case .shown(let image)? = ideas.photos[$0] { image } else { nil } }
    #expect(images.count == 2, "both photos, read at once")
    #expect(front.link?.site == "developer.apple.com" && front.link?.path == "/design/human-interface-guidelines/notifications")
    #expect(DashboardIdeasWords.edited(ideas.shown(front).editedMs, in: dashboard.model) == "edited 12m ago")
    let shared = try #require(ideas.rows.first { $0.isShared })
    #expect(DashboardIdeasWords.source(shared).word == "Shared" && shared.link?.site == "docs.stripe.com")

    try FileManager.default.createDirectory(at: a1503Shots, withIntermediateDirectories: true)
    for size in [NSSize(width: 1280, height: 800), NSSize(width: 720, height: 900)] {
        window.window?.setContentSize(size)
        window.openDashboard(page: .ideas, alone: true)
        dashboard.view.layoutSubtreeIfNeeded()
        let png = try Snapshotter.png(of: dashboard.view, size: dashboard.view.bounds.size)
        try png.write(to: a1503Shots.appendingPathComponent("fixture-ideas-\(Int(size.width)).png"))
        let ink = inkShare(of: png, background: dashboard.model.look.tokens.work.color())
        #expect(ink > 0.05, "ideas at \(Int(size.width)): \(ink)")
    }

    // The sheet of each photo, drawn alone as it shows over the window.
    let idea = ideas.shown(front)
    for index in keys.indices {
        let sheet = DashboardIdeaPhotoSheet(
            ideas: ideas, look: dashboard.model.look, title: front.title, photos: idea.photos, keys: keys, room: CGSize(width: 1280, height: 800), index: index)
        let view = NSHostingView(rootView: sheet)
        let size = view.fittingSize
        #expect(size.width >= DashboardIdeaPhotoSheet.minWidth && size.height > 300, "\(size)")
        let hosted = host(view, size: size)
        let png = try Snapshotter.png(of: view, size: size)
        hosted.close()
        try png.write(to: a1503Shots.appendingPathComponent("fixture-sheet-\(index + 1).png"))
        #expect(inkShare(of: png, background: dashboard.model.look.tokens.work.color()) > 0.05)
    }
}
