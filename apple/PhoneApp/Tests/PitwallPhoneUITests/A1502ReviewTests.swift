import Foundation
import Testing
import UniformTypeIdentifiers

@testable import PitwallKit
@testable import PitwallPhoneUI

// Card A1502, the fixes of the review: Save waits for all that came, a send
// that ends on time whatever its commands do, a dial that cannot start, the
// sweep of the shared photos, and the shared host records out of backups.

// MARK: Save waits for what is still read

@MainActor @Test func a1502_saveWaitsForALinkThatComesAfterThePhoto() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let inbox = SharedFolder(url: temp.url).inbox
    var sent: [SharedItem] = []
    let flow = ShareFlow(
        inbox: inbox, hosts: [a1502_reviewRecord()],
        send: { item, _, _ in
            sent.append(item)
            var idea = PWIdea()
            idea.ideaID = item.ideaID
            return .sent(idea)
        },
        pageTitle: { _ in nil }, finish: { _ in })
    #expect(!flow.values.ready)

    // The image first, then a link that answers after a second.
    let link = try #require(URL(string: "https://github.com/openai/codex"))
    let slow = NSItemProvider()
    slow.registerObject(ofClass: NSURL.self, visibility: .all) { completion in
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { completion(link as NSURL, nil) }
        return nil
    }
    let shared = NSExtensionItem()
    shared.attachments = [NSItemProvider(item: try a1502_jpeg() as NSData, typeIdentifier: UTType.jpeg.identifier), slow]
    let loading = Task { await flow.load([shared]) }

    await phoneEventually("the photo shows") { flow.values.photos.count == 1 && flow.values.photosComing == 0 }
    // Every photo is in, but the link is not: Save stays off and does nothing.
    #expect(!flow.values.ready)
    flow.save(title: "Shared photo", note: "")
    try await Task.sleep(for: .milliseconds(100))
    #expect(flow.values.phase == .editing)
    #expect(sent.isEmpty)

    await loading.value
    #expect(flow.values.ready)
    #expect(flow.values.link?.url == link.absoluteString)
    flow.save(title: flow.values.title, note: "")
    await phoneEventually("saved") { flow.values.phase == .saved }
    let item = try #require(sent.first)
    #expect(item.photos.count == 1)
    #expect(item.url == link.absoluteString)
}

private func a1502_reviewRecord() -> HostRecord {
    HostRecord(
        id: PitwallID.make(), name: "charlot", shortName: "charlot", colorHex: "#4ade80", endpoint: .local(socketPath: "/nowhere"),
        deviceID: PitwallID.make())
}

// MARK: A send that ends on time

/// Opens once: what waits on it goes on.
private actor A1502Gate {
    private var open = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if open { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func openNow() {
        open = true
        for waiter in waiters { waiter.resume() }
        waiters = []
    }
}

@Test func a1502_sendEndsOnTimeWhenTheTimerFiresBetweenTwoCommands() async throws {
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    let ideas = A1502Ideas(answer: A1502Ideas.stores)
    let url = try #require(phoneTestURL)
    let hex = try #require(record.hostKey)
    let hostKey = try #require(KeyProofs.bytes(hex: hex))
    let credentials = KeyedCredentials(
        deviceID: record.deviceID, build: "test", hostRecordID: record.id, account: record.id, hostID: phoneTestHostID, hostKey: hostKey,
        keys: keys, hasTailnet: { true })
    let connection = Connection(dialer: A1502ReviewDialer(host: host, ideas: ideas, url: url), keyed: credentials, timing: phoneTestTiming)
    await connection.start()
    let between = A1502Gate()
    let ideaID = PitwallID.make()

    let clock = ContinuousClock()
    let start = clock.now
    // The first photo is answered; the timer fires before the second command,
    // which is made only after the connection stopped, and so never returns.
    let outcome = await ShareSender.race(timeout: 0.5) {
        do {
            _ = try await connection.run(.putIdeaPhoto(a1502_put(ideaID)))
            await between.wait()
            _ = try await connection.run(.putIdeaPhoto(a1502_put(ideaID)))
            return .kept("answered after the stop")
        } catch {
            return .kept("\(error)")
        }
    }
    await connection.stop()
    await between.openNow()

    #expect(outcome == .kept("no answer within 0.5 seconds"))
    #expect(clock.now - start < .seconds(5))
    #expect(await ideas.steps.count == 1)
    #expect(await host.openConnections() == 0)
}

private func a1502_put(_ ideaID: String) -> PWPutIdeaPhoto {
    var put = PWPutIdeaPhoto()
    put.photoID = PitwallID.make()
    put.ideaID = ideaID
    put.mediaType = "image/jpeg"
    put.width = 4
    put.height = 3
    put.data = Data([0xFF, 0xD8, 0xFF, 0])
    return put
}

/// `A1502Ideas` on `PhoneTestHost`, as in `A1502ShareTests.swift`, at any URL.
private struct A1502ReviewDialer: TransportDialer {
    let host: PhoneTestHost
    let ideas: A1502Ideas
    let url: URL
    var endpoint: URL? { url }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return A1502ReviewTransport(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), ideas: ideas)
    }
}

private struct A1502ReviewTransport: Transport {
    let inner: PhoneTestTransport
    let ideas: A1502Ideas

    func send(_ frame: Data) async throws {
        guard await inner.wire.open else { throw TransportError.notConnected("closed") }
        if case .message(let message) = try FrameCodec.decodeFromClient(frame), case .command(let command)? = message.body, let body = command.body,
            case .putIdeaPhoto = body
        {
            guard let result = await ideas.take(body) else { return }
            var reply = PWHostMessage()
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = result
            await inner.wire.push(try FrameCodec.encode(reply))
            return
        }
        try await inner.send(frame)
    }

    func receive() async throws -> Data? { try await inner.receive() }
    func close() async { await inner.close() }
}

// MARK: A dial that cannot start

@Test func a1502_sendThatCannotDialEndsAtOnce() async throws {
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let ideas = A1502Ideas(answer: A1502Ideas.stores)
    let item = SharedItem(ideaID: PitwallID.make(), title: "T", body: "", url: "", createdMs: 1, photos: [])
    for (address, hasTailnet, cause) in [
        ("ws://100.101.102.103:7433/v1/socket", false, "tailnet"),
        ("ws://charlot:7433/v1/socket", true, "IP literal"),
    ] {
        let record = try await pairedRecord(url: URL(string: address), host: host, keys: keys)
        let sender = ShareSender(
            keys: keys, build: "test", makeDialer: { A1502ReviewDialer(host: host, ideas: ideas, url: $0) }, hasTailnet: { hasTailnet },
            timing: phoneTestTiming, timeout: 10)
        let clock = ContinuousClock()
        let start = clock.now
        let outcome = await sender.send(item, photos: [:], to: record)
        #expect(clock.now - start < .seconds(1), "\(address)")
        guard case .kept(let reason) = outcome else {
            Issue.record("\(address) sent: \(outcome)")
            continue
        }
        #expect(reason.contains(cause), "\(reason)")
    }
    #expect(await host.dials == 0)
}

// MARK: The shared photos

@Test func a1502_removeSweepsPhotosThatNoItemLists() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let inbox = SharedFolder(url: temp.url).inbox
    // A photo left by a crash between its write and its item.
    let orphan = inbox.photoURL(PitwallID.make())
    try FileManager.default.createDirectory(at: orphan.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data([0xFF, 0xD8, 0xFF]).write(to: orphan)

    let (kept, keptBytes) = a1502_photo()
    let (gone, goneBytes) = a1502_photo()
    let stays = a1502_item("Stays", photos: [kept])
    let leaves = a1502_item("Leaves", photos: [gone])
    try inbox.add(stays, photos: [kept.photoID: keptBytes])
    try inbox.add(leaves, photos: [gone.photoID: goneBytes])

    try inbox.remove([leaves.ideaID])
    #expect(try inbox.items() == [stays])
    #expect(FileManager.default.fileExists(atPath: inbox.photoURL(kept.photoID).path))
    #expect(!FileManager.default.fileExists(atPath: inbox.photoURL(gone.photoID).path))
    #expect(!FileManager.default.fileExists(atPath: orphan.path))

    // A sweep with nothing to remove keeps what is listed.
    try inbox.remove([])
    #expect(try Data(contentsOf: inbox.photoURL(kept.photoID)) == keptBytes)
}

// MARK: The shared host records

@Test func a1502_sharedHostsStayOutOfBackups() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let hosts = SharedFolder(url: temp.url).hosts
    for _ in 0..<2 {
        // Each write makes a new file: the mark is set again each time.
        try hosts.write([a1502_reviewRecord()])
        #expect(try hosts.fileURL.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }
}

// MARK: Photo IDs that are not IDs

@Test func a1502_photoIDThatIsAPathTouchesNothingOutside() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    // The group folder one level down, so "../../x" points at `<temp>/x.jpg`.
    let inbox = SharedFolder(url: temp.url.appendingPathComponent("group", isDirectory: true)).inbox
    let outside = temp.url.appendingPathComponent("x.jpg")
    try Data("keep me".utf8).write(to: outside)

    // `shared-photos/` exists, with a photo of a real item.
    let (photo, bytes) = a1502_photo()
    try inbox.add(a1502_item("Real", photos: [photo]), photos: [photo.photoID: bytes])

    let bad = SharedPhoto(photoID: "../../x", width: 1, height: 1, bytes: 3)
    #expect(!inbox.photoURL(bad.photoID).standardizedFileURL.path.hasSuffix("/x.jpg"))
    #expect(inbox.photoURL(bad.photoID).deletingLastPathComponent().lastPathComponent == "shared-photos")
    #expect(!inbox.photoURL("ABCDEF00-0000-4000-8000-000000000000").path.hasSuffix("ABCDEF00-0000-4000-8000-000000000000.jpg"))

    // Written by an add, then listed and removed: the file outside never changes.
    let item = a1502_item("Bad", photos: [bad])
    try inbox.add(item, photos: [bad.photoID: Data([0xFF, 0xD8, 0xFF])])
    #expect(try Data(contentsOf: outside) == Data("keep me".utf8))
    try inbox.remove([item.ideaID])
    try inbox.remove([])
    #expect(try Data(contentsOf: outside) == Data("keep me".utf8))
    #expect(FileManager.default.fileExists(atPath: inbox.photoURL(photo.photoID).path))
}
