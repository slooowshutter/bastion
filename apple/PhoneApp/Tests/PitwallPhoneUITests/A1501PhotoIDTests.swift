import Foundation
import PitwallKit
import Testing

@testable import PitwallPhoneUI

@MainActor @Test func a1501_aTitleEditKeepsHostPhotoIDsOfDifferentUUIDVersions() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let files = IdeaPhotoFiles(folder: temp.folder)
    let ids = [PitwallID.make(), "019467ad-cabe-7239-8da1-0ca39306cada"]
    var original = PWSaveIdea()
    original.ideaID = PitwallID.make()
    original.title = "Original"
    original.source = "typed"
    original.photoIds = ids

    let editor = IdeaEditorModel(editing: PhoneIdea(a1501_stored(original)), files: files)
    editor.setTitle("Renamed")
    let edited = try #require(editor.saved(now: Date()))
    let pending = PendingIdeasFile(folder: temp.folder)
    try pending.write([edited])
    let reloaded = try #require(try pending.load().first)

    #expect(reloaded.cutToLimits.command.title == "Renamed")
    #expect(reloaded.cutToLimits.command.photoIds == ids)
}

@Test func a1501_aSharedVersionSevenPhotoMovesToTheIdeaCacheWithItsBytes() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let shared = SharedFolder(url: temp.url.appendingPathComponent("group", isDirectory: true))
    let photoID = "019467ad-cabe-7239-8da1-0ca39306cada"
    let data = Data([0xff, 0xd8, 0xff, 0xd9])
    let item = SharedItem(
        ideaID: PitwallID.make(), title: "Photo", body: "", url: "", createdMs: 1,
        photos: [SharedPhoto(photoID: photoID, width: 1, height: 1, bytes: data.count)])
    try shared.inbox.add(item, photos: [photoID: data])
    let saved = try #require(try shared.inbox.items().first)
    #expect(PhoneIdea(shared: saved).command.photoIds == [photoID])
    let files = IdeaPhotoFiles(folder: temp.folder)
    try files.take(shared.inbox.photoURL(photoID), photoID: photoID)
    #expect(files.has(photoID))
    #expect(try files.read(photoID) == data)
}
