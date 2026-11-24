import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import PitwallKit
@testable import PitwallPhoneUI

#if os(macOS)
import AppKit
#endif

// Card A1502 (CONTRACTS-15.md 5.2, 5.3, 5.5): the clean link, the title
// order, the reading of what came, the idea of a share, the flow of Save, the
// send on a fake transport, the encoder, and the pictures of the card.

// MARK: The clean link

private func a1502_url(_ text: String) throws -> URL { try #require(URL(string: text)) }

@Test func a1502_cleanLinkOfXDropsSAndT() throws {
    let cases = [
        ("https://x.com/marclou/status/1859?s=46&t=AbC", "https://x.com/marclou/status/1859"),
        ("https://twitter.com/marclou/status/1859?t=AbC&s=20", "https://x.com/marclou/status/1859"),
        ("https://mobile.twitter.com/marclou/status/1859?s=19&lang=fr", "https://x.com/marclou/status/1859?lang=fr"),
        ("https://www.x.com/marclou?s=09", "https://x.com/marclou"),
        ("https://x.com/i/status/1859?s=46&utm_source=share&ref=a%20b", "https://x.com/i/status/1859?ref=a%20b"),
    ]
    for (shared, clean) in cases {
        #expect(SharedLink.clean(try a1502_url(shared)).absoluteString == clean, "\(shared)")
    }
}

@Test func a1502_cleanLinkDropsUtmEverywhereAndNothingElse() throws {
    #expect(
        SharedLink.clean(try a1502_url("https://blog.example.com/post?utm_source=x&id=7&utm_medium=social#part-2")).absoluteString
            == "https://blog.example.com/post?id=7#part-2")
    #expect(SharedLink.clean(try a1502_url("https://example.com/a?utm_campaign=b")).absoluteString == "https://example.com/a")
    // `s` and `t` stay on another site.
    #expect(SharedLink.clean(try a1502_url("https://example.com/?s=1&t=2")).absoluteString == "https://example.com/?s=1&t=2")
    // Nothing to clean: the link comes back byte for byte.
    for same in ["https://github.com/openai/codex", "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s", "https://a.com/p%C3%A9?q=%E2%9C%93"] {
        #expect(SharedLink.clean(try a1502_url(same)).absoluteString == same)
    }
}

@Test func a1502_siteIsTheHostAndThePath() throws {
    #expect(SharedLink.site(of: try a1502_url("https://x.com/marclou/status/1859?s=1")) == "x.com/marclou/status/1859")
    #expect(SharedLink.site(of: try a1502_url("https://www.github.com/openai/codex/")) == "github.com/openai/codex")
    #expect(SharedLink.site(of: try a1502_url("https://github.com")) == "github.com")
    #expect(SharedLink.host(of: try a1502_url("https://www.github.com/openai")) == "github.com")
}

// MARK: The title order

@Test func a1502_titleOrder() throws {
    let link = try a1502_url("https://www.github.com/openai/codex")
    #expect(ShareContent.title(given: "  Given\nmore", pageTitle: "Page", text: "Text", link: link) == "Given")
    #expect(ShareContent.title(given: nil, pageTitle: "Page title", text: "Text", link: link) == "Page title")
    #expect(ShareContent.title(given: " ", pageTitle: nil, text: "\n  First line \nsecond", link: link) == "First line")
    #expect(ShareContent.title(given: nil, pageTitle: "", text: nil, link: link) == "Shared link: github.com")
    #expect(ShareContent.title(given: nil, pageTitle: nil, text: nil, link: nil) == "Shared photo")
}

// MARK: Reading what came

/// A JPEG of `width` by `height`, drawn with a gradient.
func a1502_jpeg(width: Int = 300, height: Int = 200) throws -> Data {
    let context = try #require(
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    for x in stride(from: 0, to: width, by: 10) {
        context.setFillColor(CGColor(srgbRed: Double(x) / Double(width), green: 0.4, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: x, y: 0, width: 10, height: height))
    }
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
}

@MainActor @Test func a1502_readsALinkWithTheTitleThatTheAppGave() async throws {
    let item = NSExtensionItem()
    item.attributedContentText = NSAttributedString(string: "A coding agent in the terminal\nworth a look")
    item.attachments = [NSItemProvider(object: try a1502_url("https://twitter.com/openai/status/1?s=46&t=x") as NSURL)]
    let content = await ShareContent.read([item])
    #expect(content.link?.absoluteString == "https://x.com/openai/status/1")
    #expect(content.givenTitle == "A coding agent in the terminal")
    #expect(content.text == "A coding agent in the terminal\nworth a look")
    #expect(content.photos.isEmpty)
}

@MainActor @Test func a1502_readsALinkSharedAsATextAndAText() async throws {
    let linkAsText = NSExtensionItem()
    linkAsText.attachments = [NSItemProvider(object: "  https://example.com/post?utm_source=x  " as NSString)]
    let link = await ShareContent.read([linkAsText])
    #expect(link.link?.absoluteString == "https://example.com/post")
    #expect(link.text == nil)
    #expect(link.givenTitle == nil)

    let note = NSExtensionItem()
    note.attachments = [NSItemProvider(object: "Weekly digest\nOne page per workspace." as NSString)]
    let text = await ShareContent.read([note])
    #expect(text.link == nil)
    #expect(text.text == "Weekly digest\nOne page per workspace.")
    #expect(ShareContent.title(given: text.givenTitle, pageTitle: nil, text: text.text, link: text.link) == "Weekly digest")
}

@MainActor @Test func a1502_readsPhotosOneAtATimeAndSaysWhichFailed() async throws {
    let item = NSExtensionItem()
    item.attachments = [
        NSItemProvider(item: try a1502_jpeg() as NSData, typeIdentifier: UTType.jpeg.identifier),
        NSItemProvider(item: Data("not an image".utf8) as NSData, typeIdentifier: UTType.png.identifier),
        NSItemProvider(item: try a1502_jpeg(width: 120, height: 400) as NSData, typeIdentifier: UTType.jpeg.identifier),
    ]
    #expect(ShareContent.imageCount([item]) == 3)
    var seen: [Int] = []
    let content = await ShareContent.read([item]) { seen.append($0.photos.count + $0.failedPhotos.count) }
    #expect(seen == [1, 2, 3])
    #expect(content.photos.map { [$0.photo.width, $0.photo.height] } == [[300, 200], [120, 400]])
    #expect(content.failedPhotos == [.unreadable])
    for photo in content.photos {
        #expect(PitwallID.isValid(photo.photoID))
        #expect(photo.photo.data.starts(with: [0xFF, 0xD8, 0xFF]))
        #expect(max(photo.thumb.image.width, photo.thumb.image.height) <= ShareContent.thumbEdge)
    }
}

// MARK: The idea of a share

@Test func a1502_itemOfAShare() throws {
    let photo = SharePhoto(
        photoID: PitwallID.make(), photo: EncodedPhoto(data: Data([0xFF, 0xD8, 0xFF, 1, 2]), width: 30, height: 20),
        thumb: try #require(ShareThumb.of(EncodedPhoto(data: try a1502_jpeg(), width: 300, height: 200), id: "t", edge: 40)))
    var content = ShareContent(givenTitle: nil, link: try a1502_url("https://github.com/openai/codex"), text: "First line\nthe rest\nand more")
    content.photos = [photo]
    let now = Date(timeIntervalSince1970: 1_763_900_000.123)
    let item = ShareFlow.item(of: content, title: "  First line ", note: " My note ", id: "id-1", now: now)
    #expect(item.ideaID == "id-1")
    #expect(item.title == "First line")
    // The note, then the text without the line that became the title.
    #expect(item.body == "My note\n\nthe rest\nand more")
    #expect(item.url == "https://github.com/openai/codex")
    #expect(item.createdMs == 1_763_900_000_123)
    #expect(item.photos == [SharedPhoto(photoID: photo.photoID, width: 30, height: 20, bytes: 5)])
    #expect(!item.sent)

    // A title of the owner's own keeps the whole text; an emptied one gets the suggested title.
    #expect(ShareFlow.item(of: content, title: "Mine", note: "", id: "a", now: now).body == "First line\nthe rest\nand more")
    #expect(ShareFlow.item(of: content, title: "  ", note: "", id: "a", now: now).title == "First line")

    // Over the limits of a host: the title is cut, and a long link goes into the body.
    let long = try a1502_url("https://example.com/" + String(repeating: "a", count: Limits.ideaURLMaxBytes))
    let cut = ShareFlow.item(
        of: ShareContent(link: long), title: String(repeating: "é", count: Limits.ideaTitleMaxBytes), note: "", id: "b", now: now)
    #expect(cut.title.utf8.count <= Limits.ideaTitleMaxBytes)
    #expect(cut.url.isEmpty)
    #expect(cut.body == long.absoluteString)
}

// MARK: The flow of Save

@MainActor
private final class A1502Ends {
    var ends: [Bool] = []
    var sends: [(SharedItem, [String: Data], HostRecord)] = []
}

@MainActor
private func a1502_flow(
    _ temp: PhoneTempFolder, hosts: [HostRecord], ends: A1502Ends, withInbox: Bool = true, pageTitle: String? = nil,
    outcome: @escaping @MainActor (SharedItem, SharedInbox) throws -> ShareSendOutcome
) -> ShareFlow {
    let inbox = SharedFolder(url: temp.url).inbox
    return ShareFlow(
        inbox: withInbox ? inbox : nil, hosts: hosts,
        send: { item, photos, record in
            ends.sends.append((item, photos, record))
            do { return try outcome(item, inbox) } catch { return .kept("\(error)") }
        },
        pageTitle: { _ in pageTitle }, finish: { ends.ends.append($0) })
}

private func a1502_record(name: String = "charlot") -> HostRecord {
    HostRecord(
        id: PitwallID.make(), name: name, shortName: name, colorHex: "#4ade80", endpoint: .local(socketPath: "/nowhere"),
        deviceID: PitwallID.make())
}

@MainActor @Test func a1502_saveKeepsInTheInboxFirstThenSendsAndCloses() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let ends = A1502Ends()
    let record = a1502_record()
    let flow = a1502_flow(temp, hosts: [record], ends: ends, pageTitle: "GitHub - openai/codex") { item, inbox in
        // The idea and its photo are in the inbox before anything is sent.
        let kept = try inbox.items()
        #expect(kept.map(\.ideaID) == [item.ideaID])
        #expect(kept.first?.sent == false)
        for photo in item.photos { #expect(FileManager.default.fileExists(atPath: inbox.photoURL(photo.photoID).path)) }
        var idea = PWIdea()
        idea.ideaID = item.ideaID
        return .sent(idea)
    }
    let shared = NSExtensionItem()
    shared.attachments = [
        NSItemProvider(object: try a1502_url("https://github.com/openai/codex?utm_source=x") as NSURL),
        NSItemProvider(item: try a1502_jpeg() as NSData, typeIdentifier: UTType.jpeg.identifier),
    ]
    await flow.load([shared])
    #expect(flow.values.host == "charlot")
    #expect(flow.values.destination == "To charlot")
    #expect(flow.values.link == ShareLinkValues(pageTitle: "GitHub - openai/codex", site: "github.com", url: "https://github.com/openai/codex"))
    #expect(flow.values.title == "GitHub - openai/codex")
    #expect(flow.values.photos.count == 1)
    #expect(flow.values.ready)

    await flow.keep(title: flow.values.title, note: "Try it")
    #expect(ends.sends.count == 1)
    #expect(ends.sends.first?.2 == record)
    let item = try #require(ends.sends.first?.0)
    #expect(item.body == "Try it")
    #expect(item.url == "https://github.com/openai/codex")
    #expect(ends.sends.first?.1.keys.sorted() == item.photos.map(\.photoID))
    #expect(flow.values.phase == .saved)
    #expect(flow.values.savedText == "Saved to charlot")
    #expect(try SharedFolder(url: temp.url).inbox.items().map(\.sent) == [true])
    // The card closed 0.6 s after "Saved to charlot".
    #expect(ends.ends == [true])
}

@MainActor @Test func a1502_saveWithNoAnswerKeepsItForTheApp() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let ends = A1502Ends()
    let flow = a1502_flow(temp, hosts: [a1502_record()], ends: ends) { _, _ in .kept("no answer within 20 seconds") }
    let shared = NSExtensionItem()
    shared.attachments = [NSItemProvider(object: "Weekly digest\nOne page per workspace." as NSString)]
    await flow.load([shared])
    #expect(flow.values.title == "Weekly digest")
    await flow.keep(title: "Weekly digest", note: "")
    #expect(flow.values.phase == .keptForLater)
    #expect(flow.values.keptText == "Saved on this iPhone. It goes to charlot when Bastion opens.")
    #expect(try SharedFolder(url: temp.url).inbox.items().map(\.sent) == [false])
    #expect(ends.ends.isEmpty)
    flow.done()
    #expect(ends.ends == [true])
}

@MainActor @Test func a1502_saveWithNoHostRecordSendsNothing() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let ends = A1502Ends()
    let flow = a1502_flow(temp, hosts: [], ends: ends) { _, _ in .kept("never") }
    #expect(flow.values.destination == "To your Mac")
    await flow.keep(title: "Shared photo", note: "")
    #expect(ends.sends.isEmpty)
    #expect(flow.values.phase == .keptNoHost)
    #expect(flow.values.keptText == "Saved on this iPhone. Pair Bastion with your Mac to send it.")
    #expect(try SharedFolder(url: temp.url).inbox.items().count == 1)
    flow.cancel()
    #expect(ends.ends == [false])
}

@MainActor @Test func a1502_saveWithNoSharedFolderSendsNothing() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let ends = A1502Ends()
    let flow = a1502_flow(temp, hosts: [a1502_record()], ends: ends, withInbox: false) { _, _ in .kept("never") }
    await flow.keep(title: "A title", note: "")
    #expect(ends.sends.isEmpty)
    #expect(flow.values.phase == .editing)
    #expect(flow.values.failure != nil)
}

// MARK: The send, on a fake transport

/// The idea commands of a host of part 15, on top of `PhoneTestHost` (the
/// handshake, the streams): each is recorded, and answered by `answer`; a
/// nil answer is no answer at all, as a host that is slow.
actor A1502Ideas {
    private(set) var commands: [PWCommand.OneOf_Body] = []
    private var answer: @Sendable (PWCommand.OneOf_Body, Int) -> PWCommandResult.OneOf_Result?

    init(answer: @escaping @Sendable (PWCommand.OneOf_Body, Int) -> PWCommandResult.OneOf_Result?) {
        self.answer = answer
    }

    func take(_ body: PWCommand.OneOf_Body) -> PWCommandResult.OneOf_Result? {
        commands.append(body)
        return answer(body, commands.count)
    }

    /// "put <photo>" and "save <photos>", in order.
    var steps: [String] {
        commands.map {
            switch $0 {
            case .putIdeaPhoto(let put): "put \(put.photoID)"
            case .saveIdea(let save): "save \(save.photoIds.joined(separator: ","))"
            default: "other"
            }
        }
    }

    /// Answers as a host of part 15 that stores what it gets.
    static let stores: @Sendable (PWCommand.OneOf_Body, Int) -> PWCommandResult.OneOf_Result? = { body, _ in
        switch body {
        case .putIdeaPhoto(let put):
            var photo = PWIdeaPhoto()
            photo.photoID = put.photoID
            photo.mediaType = put.mediaType
            photo.width = put.width
            photo.height = put.height
            photo.bytes = UInt32(put.data.count)
            return .ideaPhoto(photo)
        case .saveIdea(let save):
            var idea = PWIdea()
            idea.ideaID = save.ideaID
            idea.title = save.title
            idea.body = save.body
            idea.source = save.source
            idea.url = save.url
            idea.createdMs = save.createdMs
            return .idea(idea)
        default: return nil
        }
    }

    static func refused(_ code: PWErrorCode, _ message: String) -> PWCommandResult.OneOf_Result {
        var error = PWError()
        error.code = code
        error.message = message
        return .error(error)
    }
}

private struct A1502Transport: Transport {
    let inner: PhoneTestTransport
    let ideas: A1502Ideas

    func send(_ frame: Data) async throws {
        guard await inner.wire.open else { throw TransportError.notConnected("closed") }
        if case .message(let message) = try FrameCodec.decodeFromClient(frame), case .command(let command)? = message.body, let body = command.body {
            switch body {
            case .putIdeaPhoto, .saveIdea:
                guard let result = await ideas.take(body) else { return }
                var reply = PWHostMessage()
                reply.commandResult.commandID = command.commandID
                reply.commandResult.result = result
                await inner.wire.push(try FrameCodec.encode(reply))
                return
            default:
                break
            }
        }
        try await inner.send(frame)
    }

    func receive() async throws -> Data? { try await inner.receive() }
    func close() async { await inner.close() }
}

private struct A1502Dialer: TransportDialer {
    let host: PhoneTestHost
    let ideas: A1502Ideas
    var endpoint: URL? { phoneTestURL }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return A1502Transport(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), ideas: ideas)
    }
}

private func a1502_sender(_ host: PhoneTestHost, _ ideas: A1502Ideas, keys: MemoryDeviceKeys, timeout: TimeInterval = 10) -> ShareSender {
    ShareSender(
        keys: keys, build: "test", makeDialer: { _ in A1502Dialer(host: host, ideas: ideas) }, hasTailnet: { true }, timing: phoneTestTiming,
        timeout: timeout)
}

private func a1502_sharedItem(photos count: Int) -> (SharedItem, [String: Data]) {
    let photos = (0..<count).map { index in
        SharedPhoto(photoID: PitwallID.make(), width: 40 + index, height: 30, bytes: 4)
    }
    let item = SharedItem(
        ideaID: PitwallID.make(), title: "Shared link: github.com", body: "A note", url: "https://github.com/openai/codex",
        createdMs: 1_763_900_000_000, photos: photos)
    return (item, Dictionary(uniqueKeysWithValues: photos.map { ($0.photoID, Data([0xFF, 0xD8, 0xFF, UInt8($0.width)])) }))
}

@Test func a1502_sendPutsEachPhotoThenTheIdeaAndCloses() async throws {
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(name: "charlot", host: host, keys: keys)
    let ideas = A1502Ideas(answer: A1502Ideas.stores)
    let (item, photos) = a1502_sharedItem(photos: 3)

    let outcome = await a1502_sender(host, ideas, keys: keys).send(item, photos: photos, to: record)

    guard case .sent(let stored) = outcome else {
        Issue.record("not sent: \(outcome)")
        return
    }
    #expect(stored.ideaID == item.ideaID)
    let ids = item.photos.map(\.photoID)
    #expect(await ideas.steps == ids.map { "put \($0)" } + ["save \(ids.joined(separator: ","))"])
    let commands = await ideas.commands
    if case .putIdeaPhoto(let put)? = commands.first {
        #expect(put.ideaID == item.ideaID)
        #expect(put.mediaType == "image/jpeg")
        #expect(put.width == 40 && put.height == 30)
        #expect(put.data == photos[ids[0]])
    }
    if case .saveIdea(let save)? = commands.last {
        #expect(save.source == "shared")
        #expect(save.editedMs == 0)
        #expect(save.title == item.title && save.body == item.body && save.url == item.url && save.createdMs == item.createdMs)
        #expect(save.summary.isEmpty && save.transcript.isEmpty)
    }
    // The connection is closed after the answer.
    #expect(await host.openConnections() == 0)
}

@Test func a1502_sendWithNoAnswerInTimeLeavesItWaiting() async throws {
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    // The photo goes; the save never gets an answer.
    let ideas = A1502Ideas { body, _ in
        if case .saveIdea = body { return nil }
        return A1502Ideas.stores(body, 0)
    }
    let (item, photos) = a1502_sharedItem(photos: 1)
    let clock = ContinuousClock()
    let start = clock.now
    let outcome = await a1502_sender(host, ideas, keys: keys, timeout: 0.5).send(item, photos: photos, to: record)
    #expect(clock.now - start < .seconds(5))
    guard case .kept = outcome else {
        Issue.record("sent with no answer: \(outcome)")
        return
    }
    #expect(await ideas.steps.count == 2)
    #expect(await host.openConnections() == 0)
}

@Test func a1502_sendToAnOlderHostLeavesItWaiting() async throws {
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    let ideas = A1502Ideas { body, _ in
        if case .putIdeaPhoto = body { return A1502Ideas.refused(.invalidArgument, "unknown command") }
        return A1502Ideas.stores(body, 0)
    }
    let (item, photos) = a1502_sharedItem(photos: 2)
    let outcome = await a1502_sender(host, ideas, keys: keys).send(item, photos: photos, to: record)
    guard case .kept(let reason) = outcome else {
        Issue.record("sent to a host that refused: \(outcome)")
        return
    }
    #expect(reason.contains("unknown command"))
    // Nothing more after the refusal.
    #expect(await ideas.steps.count == 1)
    #expect(await host.openConnections() == 0)
}

@Test func a1502_sendAgainAfterAPhotoTheHostLacks() async throws {
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    // The first save says a photo is not there; the second takes it.
    let ideas = A1502Ideas { body, count in
        if case .saveIdea = body, count == 2 { return A1502Ideas.refused(.failedPrecondition, "Photo is not on this host. Send it first.") }
        return A1502Ideas.stores(body, count)
    }
    let (item, photos) = a1502_sharedItem(photos: 1)
    let outcome = await a1502_sender(host, ideas, keys: keys).send(item, photos: photos, to: record)
    guard case .sent = outcome else {
        Issue.record("not sent: \(outcome)")
        return
    }
    let id = item.photos[0].photoID
    #expect(await ideas.steps == ["put \(id)", "save \(id)", "put \(id)", "save \(id)"])
}

@Test func a1502_sendWithNoHostKeyDialsNothing() async throws {
    let host = PhoneTestHost()
    let ideas = A1502Ideas(answer: A1502Ideas.stores)
    let (item, photos) = a1502_sharedItem(photos: 0)
    let outcome = await a1502_sender(host, ideas, keys: MemoryDeviceKeys()).send(item, photos: photos, to: a1502_record())
    guard case .kept = outcome else {
        Issue.record("sent with no key: \(outcome)")
        return
    }
    #expect(await host.dials == 0)
}

// MARK: The encoder, as the extension uses it

@Test func a1502_encoderMakesALargePhotoFit() throws {
    // A PNG of 4000 by 3000 with noise, which JPEG cannot make small.
    let width = 4000
    let height = 3000
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    var seed: UInt32 = 0x1502
    for index in pixels.indices where index % 4 != 3 {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        pixels[index] = UInt8(truncatingIfNeeded: seed >> 24)
    }
    let image = try pixels.withUnsafeMutableBytes { buffer in
        let context = try #require(
            CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        return try #require(context.makeImage())
    }
    let file = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(file, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))

    let photo = try IdeaPhotoEncoder.encode(file as Data)
    #expect(photo.data.starts(with: [0xFF, 0xD8, 0xFF]))
    #expect(photo.data.count <= Limits.ideaPhotoMaxBytes)
    #expect(max(photo.width, photo.height) <= Limits.ideaPhotoEdge)
    #expect(max(photo.width, photo.height) >= IdeaPhotoEncoder.smallestEdge)
    // The shape stays.
    #expect(abs(Double(photo.width) / Double(photo.height) - 4.0 / 3.0) < 0.01)
    #expect(throws: IdeaPhotoError.unreadable) { try IdeaPhotoEncoder.encode(Data("no image".utf8)) }
}

// MARK: The pictures

#if os(macOS)
@MainActor @Test func a1502_cardPicturesAreInTheTheme() throws {
    for shot in ShareCardShot.allCases {
        let bitmap = try #require(NSBitmapImageRep(data: try shot.png()), "\(shot.rawValue)")
        #expect(bitmap.pixelsWide == Int(PhoneSnapshot.points.width * PhoneSnapshot.scale))
        expectThemePicture(bitmap, shot.rawValue)
    }
}

@MainActor @Test func a1502_cardValuesSayWhereItGoes() {
    var values = ShareCardValues(host: "charlot", hostColor: "#4ade80", title: "T")
    #expect(values.destination == "To charlot")
    #expect(values.savingText == "Saving to charlot…")
    #expect(values.savedText == "Saved to charlot")
    #expect(values.keptText == nil)
    values.phase = .keptForLater
    #expect(values.keptText == "Saved on this iPhone. It goes to charlot when Bastion opens.")
    values.host = ""
    values.phase = .keptNoHost
    #expect(values.destination == "To your Mac")
    #expect(values.keptText == "Saved on this iPhone. Pair Bastion with your Mac to send it.")
    values.photosComing = 2
    #expect(!values.ready)
}
#endif
