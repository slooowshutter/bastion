import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Card A1502 (CONTRACTS-15.md 5.4, 5.5): the shared inbox and the shared host
// records, in a temp folder in place of the App Group.

func a1502_item(_ title: String, photos: [SharedPhoto] = [], url: String = "") -> SharedItem {
    SharedItem(ideaID: PitwallID.make(), title: title, body: "", url: url, createdMs: 1_763_900_000_000, photos: photos)
}

func a1502_photo(_ bytes: Int = 4) -> (SharedPhoto, Data) {
    let data = Data([0xFF, 0xD8, 0xFF] + Array(repeating: UInt8(0x42), count: max(0, bytes - 3)))
    return (SharedPhoto(photoID: PitwallID.make(), width: 40, height: 30, bytes: data.count), data)
}

@Test func a1502_inboxAddsMarksListsAndRemoves() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let inbox = SharedFolder(url: temp.url).inbox
    #expect(try inbox.items() == [])

    let (first, firstBytes) = a1502_photo(10)
    let (second, secondBytes) = a1502_photo(20)
    let photos = a1502_item("Two photos", photos: [first, second])
    let link = a1502_item("Shared link: github.com", url: "https://github.com/openai/codex")
    try inbox.add(photos, photos: [first.photoID: firstBytes, second.photoID: secondBytes])
    try inbox.add(link, photos: [:])

    #expect(try inbox.items() == [photos, link])
    #expect(try Data(contentsOf: inbox.photoURL(first.photoID)) == firstBytes)
    #expect(try Data(contentsOf: inbox.photoURL(second.photoID)) == secondBytes)

    // Sent: only that item changes; an unknown ID changes nothing.
    try inbox.markSent(link.ideaID)
    try inbox.markSent(PitwallID.make())
    var sentLink = link
    sentLink.sent = true
    #expect(try inbox.items() == [photos, sentLink])

    // The same ID again takes the place of the first, at the end.
    var retitled = photos
    retitled.title = "Two photos, retitled"
    try inbox.add(retitled, photos: [:])
    #expect(try inbox.items() == [sentLink, retitled])

    // The app moved one photo away first: the other file goes with the item.
    try FileManager.default.removeItem(at: inbox.photoURL(first.photoID))
    try inbox.remove([retitled.ideaID])
    #expect(try inbox.items() == [sentLink])
    #expect(!FileManager.default.fileExists(atPath: inbox.photoURL(second.photoID).path))

    try inbox.remove([sentLink.ideaID, PitwallID.make()])
    #expect(try inbox.items() == [])
    #expect(!FileManager.default.fileExists(atPath: inbox.fileURL.path))
}

@Test func a1502_inboxTwoWritersLoseNothing() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    // Two inboxes on one folder, as the app and the extension: each its own coordinator.
    let app = SharedFolder(url: temp.url).inbox
    let extensionInbox = SharedFolder(url: temp.url).inbox
    let count = 40
    let made = (0..<count).map { a1502_item("Idea \($0)") }
    try await withThrowingTaskGroup(of: Void.self) { group in
        for (index, item) in made.enumerated() {
            let inbox = index.isMultiple(of: 2) ? app : extensionInbox
            group.addTask {
                try inbox.add(item, photos: [:])
                if index.isMultiple(of: 3) { try inbox.markSent(item.ideaID) }
            }
        }
        try await group.waitForAll()
    }
    let items = try app.items()
    #expect(items.count == count)
    #expect(Set(items.map(\.ideaID)) == Set(made.map(\.ideaID)))
    let sent = Set(made.enumerated().filter { $0.offset.isMultiple(of: 3) }.map(\.element.ideaID))
    #expect(Set(items.filter(\.sent).map(\.ideaID)) == sent)
}

@Test func a1502_inboxBrokenFileIsMovedAsideAndAShareStillLands() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let inbox = SharedFolder(url: temp.url).inbox
    try Data("{ not json".utf8).write(to: inbox.fileURL)

    #expect(throws: (any Error).self) { try inbox.items() }
    let aside = try FileManager.default.contentsOfDirectory(atPath: temp.url.path).filter { $0.hasPrefix("shared-inbox.json.broken-") }
    #expect(aside.count == 1)
    #expect(!FileManager.default.fileExists(atPath: inbox.fileURL.path))

    // A share that comes onto a broken file is kept in a new one.
    try Data("[1, 2".utf8).write(to: inbox.fileURL)
    let item = a1502_item("Kept anyway")
    try inbox.add(item, photos: [:])
    #expect(try inbox.items() == [item])
}

@Test func a1502_inboxFileFormIsTheOneOfTheContract() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let inbox = SharedFolder(url: temp.url).inbox
    let (photo, bytes) = a1502_photo()
    try inbox.add(a1502_item("Form", photos: [photo], url: "https://x.com/a"), photos: [photo.photoID: bytes])
    let json = try #require(String(data: Data(contentsOf: temp.url.appendingPathComponent("shared-inbox.json")), encoding: .utf8))
    for key in ["\"items\"", "\"idea_id\"", "\"created_ms\"", "\"photo_id\"", "\"sent\" : false", "\"url\" : \"https:\\/\\/x.com\\/a\""] {
        #expect(json.contains(key), "\(key) in \(json)")
    }
    #expect(inbox.photoURL(photo.photoID).path.hasSuffix("/shared-photos/\(photo.photoID).jpg"))
}

@Test func a1502_sharedHostsWriteAndRead() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let hosts = SharedFolder(url: temp.url).hosts
    #expect(try hosts.read() == [])
    var record = HostRecord(
        id: PitwallID.make(), name: "charlot", shortName: "charlot", colorHex: "#4ade80",
        endpoint: .webSocket(url: try #require(URL(string: "ws://100.101.102.103:7433/v1/socket"))), deviceID: PitwallID.make())
    record.firstHostID = PitwallID.make()
    record.hostKey = String(repeating: "ab", count: 65)
    try hosts.write([record])
    #expect(try hosts.read() == [record])
    // The same form as the app's own `hosts.json`.
    #expect(try HostRecordFile(url: hosts.fileURL).load() == [record])
    try hosts.write([])
    #expect(try hosts.read() == [])
}

@Test func a1502_sharedFolderHasNoGroupOnTheMac() {
    #if os(macOS)
    #expect(SharedFolder.standard() == nil)
    #endif
    #expect(SharedFolder.appGroup == "group.com.marclamy.bastion")
}
