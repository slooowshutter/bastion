import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Card A1501 (CONTRACTS-15.md 3, 4.2): the host takes a photo ID that is a
// lower-case UUID of any version (`is_lower_uuid`). The phone keeps such a
// photo when it reads an idea, edits it, writes the pending file and takes
// the shared inbox, so that a title edit never leaves a photo out of
// `photo_ids`: the host would delete it.

private let v4Photo = "3f8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4b"
private let v7Photo = "0190a5c8-3b2e-7d4f-9a1b-2c3d4e5f6a7b"

private func a1501_listed(_ photoIDs: [String], ideaID: String = PitwallID.make()) -> PWIdea {
    var idea = PWIdea()
    idea.ideaID = ideaID
    idea.title = "Gym TV"
    idea.source = "typed"
    idea.createdMs = 1_795_000_000_000
    idea.editedMs = 5
    idea.photos = photoIDs.map { photoID in
        var photo = PWIdeaPhoto()
        photo.photoID = photoID
        photo.mediaType = "image/jpeg"
        photo.width = 100
        photo.height = 80
        return photo
    }
    return idea
}

@MainActor @Test func a1501_aTitleEditSendsAPhotoOfAnyUUIDVersion() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let idea = PhoneIdea(a1501_listed([v4Photo, v7Photo]))
    #expect(idea.photos.map(\.photoID) == [v4Photo, v7Photo], "a read keeps both")

    let host = A1501Host()
    let file = PendingIdeasFile(folder: temp.folder)
    let store = IdeasStore(file: file, host: host.seam)
    let editor = IdeaEditorModel(editing: idea, files: store.photos)
    #expect(editor.setTitle("Gym TV, by level") == false)
    let edit = try #require(editor.saved(now: Date(timeIntervalSince1970: 1_795_400_000)))
    #expect(edit.photos.map(\.photoID) == [v4Photo, v7Photo])

    // The pending file keeps both too: the edit may wait for a connection.
    try file.write([edit])
    #expect(try file.load().first?.photos.map(\.photoID) == [v4Photo, v7Photo])
    try file.write([])

    store.save(edit)
    await a1001_until("the edit is answered") { !store.isPending(idea.ideaID) }
    let save = try #require(host.saves.last)
    #expect(save.title == "Gym TV, by level")
    #expect(save.photoIds == [v4Photo, v7Photo], "both photos, in their order")
    #expect(host.puts.isEmpty, "a photo with no file here is the host's already")
    #expect(store.refused[idea.ideaID] == nil)
}

@Test func a1501_theFixtureHostKeepsAPhotoOfAnyUUIDVersionThroughATitleEdit() async throws {
    let world = FixtureWorld()
    let ideaID = PitwallID.make()
    let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
    for photoID in [v4Photo, v7Photo] {
        var put = PWPutIdeaPhoto()
        put.photoID = photoID
        put.ideaID = ideaID
        put.mediaType = "image/jpeg"
        put.width = 100
        put.height = 80
        put.data = jpeg
        guard case .success = await world.putPhoto(put) else {
            Issue.record("photo \(photoID) was refused")
            return
        }
    }
    var first = PhoneIdea(a1501_listed([v4Photo, v7Photo], ideaID: ideaID)).command
    first.editedMs = 0
    guard case .success = await world.save(first, now: Date()) else {
        Issue.record("the idea was refused")
        return
    }

    // The phone reads the idea back, the owner edits its title only.
    let listed = try #require(await world.listIdeas().first { $0.ideaID == ideaID })
    var edit = PhoneIdea(listed)
    edit.title = "Gym TV, by level"
    edit.editedMs = 10
    guard case .success(let stored) = await world.save(edit.command, now: Date()) else {
        Issue.record("the edit was refused")
        return
    }
    #expect(stored.title == "Gym TV, by level")
    #expect(stored.photos.map(\.photoID) == [v4Photo, v7Photo])
    #expect(await world.readPhoto(v4Photo)?.data == jpeg)
    #expect(await world.readPhoto(v7Photo)?.data == jpeg)
}

@Test func a1501_photoFilesTakeAnyUUIDVersionAndStillNoPath() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let files = IdeaPhotoFiles(folder: temp.folder)
    let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0])
    try files.write(jpeg, photoID: v7Photo)
    #expect(files.has(v7Photo))
    #expect(try files.read(v7Photo) == jpeg)
    #expect(try files.file(v7Photo) == files.url.appendingPathComponent("\(v7Photo).jpg"))

    // A slash where a hyphen goes keeps the length of a UUID.
    let slash = "0190a5c8-3b2e-7d4f-9a1b/2c3d4e5f6a7b"
    for bad in ["../x", v7Photo.uppercased(), slash] {
        #expect(throws: IdeaPhotoFilesError.invalidID, "\(bad)") { try files.file(bad) }
        #expect(!files.has(bad), "\(bad)")
        #expect(!SharedInbox.isPhotoID(bad), "\(bad)")
    }

    // The shared inbox writes such a photo, and the idea it makes keeps it.
    let shared = SharedFolder(url: temp.url.appendingPathComponent("group", isDirectory: true))
    try FileManager.default.createDirectory(at: shared.url, withIntermediateDirectories: true)
    let item = SharedItem(
        ideaID: PitwallID.make(), title: "Shared", body: "", url: "", createdMs: 1_795_000_000_000,
        photos: [SharedPhoto(photoID: v7Photo, width: 1, height: 1, bytes: jpeg.count)])
    try shared.inbox.add(item, photos: [v7Photo: jpeg])
    #expect(try Data(contentsOf: shared.inbox.photoURL(v7Photo)) == jpeg)
    #expect(PhoneIdea(shared: item).photos.map(\.photoID) == [v7Photo])
}
