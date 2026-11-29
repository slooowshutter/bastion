import CoreGraphics
import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

#if os(macOS)
import AppKit
#endif

// Card A1501 (CONTRACTS-15.md 4.1 to 4.8): the editor's values, the pending
// file with photos and edits, the send (photos, then the idea), an older
// host, the cache of the photos, the import of the shared inbox, the
// screenshot card, the fixture host and the new screens.

/// A host for the store: it records each command, answers with what the
/// test gives it, and holds the commands that `holds` names until the test
/// lets them go. A `nil` answer throws `ConnectionError.stopped`.
@MainActor
final class A1501Host {
    var ready = true
    var commands: [BNCommand.OneOf_Body] = []
    var answer: (BNCommand.OneOf_Body) -> BNCommandResult.OneOf_Result? = A1501Host.stores
    var holds: (BNCommand.OneOf_Body) -> Bool = { _ in false }
    private var held: [CheckedContinuation<Void, Never>] = []

    var saves: [BNSaveIdea] { commands.compactMap { if case .saveIdea(let save) = $0 { save } else { nil } } }
    var puts: [BNPutIdeaPhoto] { commands.compactMap { if case .putIdeaPhoto(let put) = $0 { put } else { nil } } }
    var reads: [BNReadIdeaPhoto] { commands.compactMap { if case .readIdeaPhoto(let read) = $0 { read } else { nil } } }
    var waiting: Int { held.count }

    /// The order of the commands, as names.
    var names: [String] {
        commands.map {
            switch $0 {
            case .saveIdea: "save_idea"
            case .putIdeaPhoto(let put): "put_idea_photo \(put.photoID)"
            case .readIdeaPhoto: "read_idea_photo"
            case .listIdeas: "list_ideas"
            default: "other"
            }
        }
    }

    func release() {
        holds = { _ in false }
        for waiter in held { waiter.resume() }
        held = []
    }

    var seam: IdeasHost {
        IdeasHost(
            run: { [self] body in
                commands.append(body)
                if holds(body) { await withCheckedContinuation { held.append($0) } }
                guard let result = answer(body) else { throw ConnectionError.stopped }
                var answered = BNCommandResult()
                answered.result = result
                return answered
            },
            isReady: { [self] in ready }, name: { "Home Mac" }, wake: {})
    }

    /// Answers as a host of part 15 that keeps what it gets.
    nonisolated static func stores(_ body: BNCommand.OneOf_Body) -> BNCommandResult.OneOf_Result? {
        switch body {
        case .saveIdea(let save): return .idea(a1501_stored(save))
        case .putIdeaPhoto(let put):
            var photo = BNIdeaPhoto()
            photo.photoID = put.photoID
            photo.mediaType = put.mediaType
            photo.width = put.width
            photo.height = put.height
            photo.bytes = UInt32(put.data.count)
            return .ideaPhoto(photo)
        case .listIdeas: return .ideas(BNIdeaList())
        default: return nil
        }
    }

    nonisolated static func error(_ code: BNErrorCode, _ message: String) -> BNCommandResult.OneOf_Result {
        var error = BNError()
        error.code = code
        error.message = message
        return .error(error)
    }
}

/// The idea that a host of part 15 stores for `save`.
func a1501_stored(_ save: BNSaveIdea) -> BNIdea {
    var idea = a1001_idea(save)
    idea.editedMs = save.editedMs
    idea.url = save.url
    idea.photos = save.photoIds.map { photoID in
        var photo = BNIdeaPhoto()
        photo.photoID = photoID
        photo.mediaType = "image/jpeg"
        photo.width = 100
        photo.height = 80
        return photo
    }
    return idea
}

/// A photo of an idea, its file written in `files`.
func a1501_photo(in files: IdeaPhotoFiles, id: String = BastionID.make()) throws -> PhoneIdeaPhoto {
    let encoded = try IdeaPhotoEncoder.encode(a1501_image(width: 100, height: 80))
    try files.write(encoded.data, photoID: id)
    return PhoneIdeaPhoto(photoID: id, width: encoded.width, height: encoded.height, bytes: encoded.data.count)
}

// MARK: The editor (4.1)

@MainActor @Test func a1501_theEditorOfANewIdea() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let files = IdeaPhotoFiles(folder: temp.folder)
    let editor = IdeaEditorModel(files: files)
    var values = editor.values
    #expect(values.heading == "New idea" && !values.canSave && values.focusTitle && !values.hasChanges)
    #expect(values.titleCount == nil && values.voiceNote == nil && values.link == nil && values.photosLeft == Limits.ideaPhotosMax)
    #expect(editor.saved(now: Date()) == nil, "Save is off while the title is empty")

    // Return in the title moves to the body, with what followed it.
    #expect(editor.setTitle("Leagues on the gym TV\nwith a QR code") == true)
    #expect(editor.title == "Leagues on the gym TV" && editor.body == "with a QR code")
    #expect(editor.setTitle("Leagues on the gym TV") == false)
    values = editor.values
    #expect(values.canSave && values.hasChanges)

    let now = Date(timeIntervalSince1970: 1_795_300_000)
    let idea = try #require(editor.saved(now: now))
    #expect(idea.ideaID == editor.ideaID && BastionID.isValid(idea.ideaID))
    #expect(idea.source == "typed" && idea.editedMs == 0 && idea.createdMs == 1_795_300_000_000)
    #expect(idea.title == "Leagues on the gym TV" && idea.body == "with a QR code" && idea.summary == "" && idea.photos.isEmpty)

    // The quick field's text: its first line is the title, the rest the body.
    let quick = IdeaEditorModel(newTitle: "Ask three gyms\nwhat a screen costs", files: files)
    #expect(quick.title == "Ask three gyms" && quick.body == "what a screen costs" && quick.values.hasChanges)
}

@MainActor @Test func a1501_theEditorOfAnIdeaKeptByTheHost() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    var stored = a1001_sample("Weekly leagues")
    stored.summary = "Small weekly leagues."
    stored.url = "https://x.com/fitfight/status/1859302214567890123"
    stored.editedMs = 5
    stored.source = "shared"
    let editor = IdeaEditorModel(editing: stored, files: IdeaPhotoFiles(folder: temp.folder))
    #expect(editor.values.heading == "Edit idea" && !editor.values.focusTitle && !editor.values.hasChanges)
    #expect(
        editor.values.link
            == IdeaLinkValues(url: stored.url, site: "x.com", path: "/fitfight/status/1859302214567890123", opens: URL(string: stored.url)))
    #expect(editor.values.voiceNote == nil)

    editor.body = "Leagues of eight."
    editor.removeLink()
    let now = Date(timeIntervalSince1970: 1_795_400_000)
    let edit = try #require(editor.saved(now: now))
    #expect(edit.ideaID == stored.ideaID && edit.createdMs == stored.createdMs && edit.source == "shared")
    #expect(edit.summary == stored.summary && edit.transcript == stored.transcript)
    #expect(edit.body == "Leagues of eight." && edit.url == "" && edit.editedMs == 1_795_400_000_000)
}

@MainActor @Test func a1501_aVoiceIdeaSaysItsTalkStays() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let editor = IdeaEditorModel(editing: a1001_sample(), files: IdeaPhotoFiles(folder: temp.folder))
    #expect(editor.values.voiceNote == "The summary and the talk stay as they are.")
    let edit = try #require(editor.saved(now: Date()))
    #expect(edit.source == "voice" && edit.summary == a1001_sample().summary && edit.transcript == "Owner: hi")
}

@MainActor @Test func a1501_theTitleTakesNoMoreThanItsLimit() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let editor = IdeaEditorModel(files: IdeaPhotoFiles(folder: temp.folder))
    editor.setTitle(String(repeating: "a", count: 239))
    #expect(editor.values.titleCount == nil, "no count below 80 %")
    editor.setTitle(String(repeating: "a", count: 240))
    #expect(editor.values.titleCount == "240/300" && !editor.values.titleFull)
    // Accents take two bytes: the title stops between two characters at the limit.
    editor.setTitle(String(repeating: "é", count: 200))
    #expect(editor.title.utf8.count == 300 && editor.title.count == 150)
    #expect(editor.values.titleCount == "300/300" && editor.values.titleFull)
}

@MainActor @Test func a1501_photosAreAddedWrittenAndDiscarded() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let files = IdeaPhotoFiles(folder: temp.folder)
    let editor = IdeaEditorModel(files: files)
    await editor.add(files: [a1501_file(a1501_image(width: 300, height: 200)), Data("not a photo".utf8)])
    #expect(editor.photos.count == 1)
    #expect(editor.values.photoError == "This photo could not be added.")
    let added = try #require(editor.photos.first)
    #expect(BastionID.isValid(added.photoID) && added.width == 300 && added.height == 200)
    #expect(files.has(added.photoID), "written at once to idea-photos/")
    #expect(try files.file(added.photoID).path == temp.url.appendingPathComponent("idea-photos/\(added.photoID).jpg").path)
    #expect(editor.values.photos.first?.picture != nil && editor.values.photosLeft == Limits.ideaPhotosMax - 1)

    // A screenshot, drawn: at the end.
    await editor.add(image: a1501_image(width: 393, height: 852))
    #expect(editor.photos.count == 2 && editor.photos[1].height == 852)
    #expect(editor.values.hasChanges)

    // Discard: the files of the photos added here go.
    editor.discard()
    #expect(!files.has(added.photoID) && !files.has(editor.photos[1].photoID))

    // A photo the idea had keeps its file when the editor takes it out: the
    // host still lists it until the edit is saved.
    var stored = a1001_sample()
    let kept = try a1501_photo(in: files)
    stored.photos = [kept]
    let edit = IdeaEditorModel(editing: stored, files: files)
    edit.remove(kept.photoID)
    #expect(edit.photos.isEmpty && files.has(kept.photoID) && edit.values.hasChanges)

    // Full: no more than the photos left.
    let full = IdeaEditorModel(files: files)
    await full.add(files: Array(repeating: a1501_file(a1501_image(width: 40, height: 30)), count: Limits.ideaPhotosMax + 2))
    #expect(full.photos.count == Limits.ideaPhotosMax && !full.values.canAddPhoto)
}

// MARK: The pending file (4.2, 4.3)

@Test func a1501_thePendingFileHoldsTheLinkTheEditAndThePhotosButNoBytes() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let file = PendingIdeasFile(folder: temp.folder)
    var idea = a1001_sample()
    idea.url = "https://x.com/a/status/1"
    idea.editedMs = 1_795_000_000_500
    idea.photos = [PhoneIdeaPhoto(photoID: BastionID.make(), width: 2560, height: 1920, bytes: 812_000)]
    try file.write([idea])
    let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file.url)) as? [String: Any])
    let stored = try #require((json["ideas"] as? [[String: Any]])?.first)
    #expect(stored["url"] as? String == idea.url && (stored["edited_ms"] as? NSNumber)?.int64Value == idea.editedMs)
    let photo = try #require((stored["photos"] as? [[String: Any]])?.first)
    #expect(Set(photo.keys) == ["photo_id", "width", "height", "bytes"], "the bytes stay in idea-photos/")
    #expect(try file.load() == [idea])
    #expect(idea.command.photoIds == [idea.photos[0].photoID] && idea.command.url == idea.url && idea.command.editedMs == idea.editedMs)

    // A file of part 11 has none of them.
    let old = #"{"ideas":[{"idea_id":"8a0b2c4d-1e2f-4a3b-8c4d-5e6f7a8b9c0d","title":"T","body":"","summary":"","transcript":"","source":"typed","created_ms":42}]}"#
    try Data(old.utf8).write(to: file.url)
    let read = try #require(try file.load().first)
    #expect(read.url == "" && read.editedMs == 0 && read.photos.isEmpty)
}

@MainActor @Test func a1501_anEditTakesThePlaceOfTheVersionThatWaits() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let file = PendingIdeasFile(folder: temp.folder)
    let host = A1501Host()
    host.ready = false
    host.answer = { _ in nil }
    let store = IdeasStore(file: file, host: host.seam)
    let first = a1001_sample("First")
    store.save(first)
    var edit = first
    edit.title = "Second"
    edit.editedMs = first.createdMs + 1_000
    store.save(edit)
    #expect(store.pending == [edit], "one version for each idea")
    #expect(try file.load() == [edit])
    #expect(store.all.first { $0.ideaID == first.ideaID }?.title == "Second", "the list shows the version that waits")
}

@MainActor @Test func a1501_anEditWhileASaveIsOnItsWayGoesNext() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let file = PendingIdeasFile(folder: temp.folder)
    let host = A1501Host()
    host.holds = { if case .saveIdea = $0 { true } else { false } }
    let store = IdeasStore(file: file, host: host.seam)
    let first = a1001_sample("Leagues")
    store.save(first)
    await a1001_until("the first save is on its way") { host.waiting == 1 }

    // The owner edits it while the first save waits for its answer.
    var edit = first
    edit.title = "Leagues of eight"
    edit.editedMs = first.createdMs + 60_000
    store.save(edit)
    #expect(host.saves.count == 1, "one save at a time for each idea")

    // The answer of the first version does not take the edit out of the file.
    host.holds = { _ in false }
    host.release()
    await a1001_until("the edit goes next") { host.saves.count == 2 }
    #expect(host.saves[1].editedMs == edit.editedMs && host.saves[1].title == "Leagues of eight")
    await a1001_until("the answer of the edit") { store.pending.isEmpty }
    #expect(try file.load() == [])
    #expect(store.saved.first { $0.ideaID == first.ideaID }?.title == "Leagues of eight")

    // An answer of an older version, coming while a newer one waits, keeps it.
    host.holds = { if case .saveIdea = $0 { true } else { false } }
    var third = edit
    third.title = "Leagues of eight, by level"
    third.editedMs = edit.editedMs + 1
    store.save(third)
    await a1001_until("the third save waits") { host.waiting == 1 }
    var fourth = third
    fourth.editedMs = third.editedMs + 1
    fourth.body = "Matched by level."
    store.save(fourth)
    // The answer of the third version comes while the fourth waits.
    host.holds = { _ in false }
    host.release()
    await a1001_until("the fourth version is answered") { store.pending.isEmpty }
    #expect(host.saves.suffix(2).map(\.editedMs) == [third.editedMs, fourth.editedMs])
    #expect(store.saved.first { $0.ideaID == first.ideaID }?.body == "Matched by level.")
}

@MainActor @Test func a1501_anOlderHostKeepsTheEditOnThePhone() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let file = PendingIdeasFile(folder: temp.folder)
    let host = A1501Host()
    // A host of part 11 answers an edit with the stored idea, `edited_ms` 0.
    host.answer = { body in
        guard case .saveIdea(let save) = body else { return A1501Host.stores(body) }
        return .idea(a1001_idea(save))
    }
    let store = IdeasStore(file: file, host: host.seam)
    var edit = a1001_sample()
    edit.editedMs = edit.createdMs + 5
    store.save(edit)
    await a1001_until("the reason") { store.refused[edit.ideaID] != nil }
    #expect(store.refused[edit.ideaID] == "Your Mac runs an older Bastion. Update it to save this change.")
    #expect(IdeaScreen.notSent(IdeasStore.olderHost) == "Not sent yet. Your Mac runs an older Bastion. Update it to save this change.")
    #expect(try file.load() == [edit], "nothing is lost")

    // And a photo: `put_idea_photo` is a command it does not know.
    host.answer = { body in
        if case .putIdeaPhoto = body { return A1501Host.error(.invalidArgument, "the command has no body") }
        return A1501Host.stores(body)
    }
    var withPhoto = a1001_sample("With a photo")
    withPhoto.photos = [try a1501_photo(in: store.photos)]
    store.save(withPhoto)
    await a1001_until("the photo is refused") { store.refused[withPhoto.ideaID] != nil }
    #expect(store.refused[withPhoto.ideaID] == IdeasStore.olderHost)
    #expect(!host.saves.contains { $0.ideaID == withPhoto.ideaID }, "no save without its photos")
    #expect(store.isPending(withPhoto.ideaID))
}

// MARK: The send (4.2)

@MainActor @Test func a1501_thePhotosGoFirstThenTheIdea() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1501Host()
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    let first = try a1501_photo(in: store.photos)
    let second = try a1501_photo(in: store.photos)
    var idea = a1001_sample()
    idea.photos = [first, second]
    // The host lost the second photo once (its unplaced photos go after 7 days).
    var lost = true
    host.answer = { body in
        if case .saveIdea = body, lost {
            lost = false
            return A1501Host.error(.failedPrecondition, "Photo \(second.photoID) is not on this host. Send it first.")
        }
        return A1501Host.stores(body)
    }
    store.save(idea)
    await a1001_until("the idea is answered") { !store.isPending(idea.ideaID) }
    // Every photo of the idea goes again once, then the save.
    #expect(
        host.names == [
            "put_idea_photo \(first.photoID)", "put_idea_photo \(second.photoID)", "save_idea",
            "put_idea_photo \(first.photoID)", "put_idea_photo \(second.photoID)", "save_idea",
        ])
    let put = try #require(host.puts.first)
    #expect(put.ideaID == idea.ideaID && put.mediaType == "image/jpeg" && put.width == UInt32(first.width))
    #expect(put.data == (try store.photos.read(first.photoID)))
    #expect(host.saves.last?.photoIds == [first.photoID, second.photoID])

    // An edit that takes a photo out: its file goes after the answer; a
    // photo this run sent is not sent again.
    var edit = idea
    edit.photos = [second]
    edit.editedMs = idea.createdMs + 10
    store.save(edit)
    await a1001_until("the edit is answered") { !store.isPending(idea.ideaID) }
    #expect(host.names.suffix(1) == ["save_idea"], "no photo sent twice in a run")
    #expect(!store.photos.has(first.photoID) && store.photos.has(second.photoID))
}

// MARK: The cache (4.2)

@MainActor @Test func a1501_aPhotoOnThePhoneIsNeverReadFromTheHost() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1501Host()
    let bytes = a1501_file(a1501_image(width: 120, height: 90))
    host.answer = { body in
        guard case .readIdeaPhoto(let read) = body else { return A1501Host.stores(body) }
        var data = BNIdeaPhotoData()
        data.photoID = read.photoID
        data.mediaType = "image/jpeg"
        data.data = bytes
        return .ideaPhotoData(data)
    }
    host.holds = { if case .readIdeaPhoto = $0 { true } else { false } }
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)

    // On the phone: no command.
    let mine = try a1501_photo(in: store.photos)
    #expect(try await store.photoData(mine.photoID) == (try store.photos.read(mine.photoID)))
    #expect(host.commands.isEmpty)

    // Not on the phone: one read, even for two screens at once, then the file.
    let theirs = BastionID.make()
    async let one = store.photoData(theirs)
    async let two = store.photoData(theirs)
    await a1001_until("the read waits") { host.waiting == 1 }
    host.release()
    #expect(try await one == bytes)
    #expect(try await two == bytes)
    #expect(host.reads.count == 1 && host.reads.first?.photoID == theirs)
    #expect(try store.photos.read(theirs) == bytes)
    _ = try await store.photoData(theirs)
    #expect(host.reads.count == 1, "kept: never read again")

    // The pictures of the screens come through it.
    let cache = IdeaPhotoCache(store: store)
    await cache.load(theirs, .thumb)
    #expect(cache.picture(theirs, .thumb)?.width == 120)
    #expect(host.reads.count == 1)
}

// MARK: The shared inbox (4.7)

@MainActor @Test func a1501_whatTheShareExtensionLeftComesIn() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let shared = SharedFolder(url: temp.url.appendingPathComponent("group", isDirectory: true))
    try FileManager.default.createDirectory(at: shared.url, withIntermediateDirectories: true)
    let photo = a1501_file(a1501_image(width: 64, height: 48))
    let waiting = SharedItem(
        ideaID: BastionID.make(), title: "Streak freeze", body: "One day a week.", url: "https://x.com/a/status/1", createdMs: 1_795_000_000_000,
        photos: [SharedPhoto(photoID: BastionID.make(), width: 64, height: 48, bytes: photo.count)])
    var sent = SharedItem(
        ideaID: BastionID.make(), title: "Gym TV", body: "", url: "", createdMs: 1_795_000_100_000,
        photos: [SharedPhoto(photoID: BastionID.make(), width: 64, height: 48, bytes: photo.count)])
    try shared.inbox.add(waiting, photos: [waiting.photos[0].photoID: photo])
    try shared.inbox.add(sent, photos: [sent.photos[0].photoID: photo])
    try shared.inbox.markSent(sent.ideaID)
    sent.sent = true

    let host = A1501Host()
    host.holds = { _ in true }
    let file = PendingIdeasFile(folder: temp.folder)
    let store = IdeasStore(file: file, host: host.seam, inbox: shared.inbox)
    store.takeShared()

    // In the pending file before it leaves the inbox; the sent one in the list only.
    let pending = try #require(try file.load().first)
    #expect(try file.load().count == 1)
    #expect(pending.ideaID == waiting.ideaID && pending.source == "shared" && pending.url == waiting.url && pending.photos.count == 1)
    #expect(store.saved.map(\.ideaID) == [sent.ideaID] && !store.isPending(sent.ideaID))
    #expect(try shared.inbox.items().isEmpty)
    // Every photo moved into idea-photos/: none is read from the host.
    #expect(store.photos.has(waiting.photos[0].photoID) && store.photos.has(sent.photos[0].photoID))
    #expect(!FileManager.default.fileExists(atPath: shared.inbox.photoURL(waiting.photos[0].photoID).path))

    // The one not sent goes as any idea: its photo, then the idea.
    await a1001_until("the photo is sent") { host.waiting == 1 }
    host.release()
    await a1001_until("the idea is answered") { store.pending.isEmpty }
    #expect(host.names == ["put_idea_photo \(waiting.photos[0].photoID)", "save_idea"])
    #expect(host.saves.first?.source == "shared")

    // An empty inbox: nothing.
    store.takeShared()
    #expect(host.commands.count == 2)
}

@MainActor @Test func a1501_theHostRecordsAreSharedWithTheExtension() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let shared = SharedFolder(url: temp.url.appendingPathComponent("group", isDirectory: true))
    try FileManager.default.createDirectory(at: shared.url, withIntermediateDirectories: true)
    let record = HostRecord(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#4ade80", endpoint: .local(socketPath: "/tmp/x"), deviceID: "phone")
    try temp.records.save([record])
    let model = PhoneModel(
        records: temp.records, pairing: temp.pairing, keys: MemoryDeviceKeys(), life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test")
    _ = PhoneRoot.ideasParts(model: model, folder: temp.folder, shared: shared)
    model.start()
    #expect(try shared.hosts.read() == [record])
}

// MARK: The screenshot card (4.6)

@MainActor @Test func a1501_theScreenshotCardShowsAndHidesByItself() async throws {
    var asked: [TimeInterval] = []
    let gate = AsyncStream<Void>.makeStream()
    let watch = ScreenshotWatch(wait: { seconds in
        await MainActor.run { asked.append(seconds) }
        for await _ in gate.stream { return }
    })
    let shot = PhotoPicture(image: a1501_image(width: 40, height: 80))
    watch.taken(shot)
    #expect(watch.shown?.picture == shot)
    await a1001_until("the card waits its time") { asked.count == 1 }
    #expect(asked == [Limits.screenshotCardShown])
    gate.continuation.yield()
    await a1001_until("the card hides by itself") { watch.shown == nil }

    // Touched, it stays; a second screenshot takes the place of the first.
    watch.taken(shot)
    let first = try #require(watch.shown?.id)
    watch.touch()
    gate.continuation.yield()
    try await Task.sleep(for: .milliseconds(50))
    #expect(watch.shown?.id == first)
    let second = PhotoPicture(image: a1501_image(width: 40, height: 80))
    watch.taken(second)
    #expect(watch.shown?.id != first && watch.shown?.picture == second && !watch.touched)
    watch.close()
    #expect(watch.shown == nil)
}

@MainActor @Test func a1501_noCardWhileTheEditorIsOpenOrATalkRuns() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: A1501Host().seam)
    var talking = false
    let flow = IdeaFlow(ideas: store, talking: { talking }, screenshots: ScreenshotWatch(wait: { _ in try await Task.sleep(for: .seconds(60)) }))
    let shot = PhotoPicture(image: a1501_image(width: 40, height: 80))

    flow.compose("")
    flow.screenshots.taken(shot)
    #expect(flow.screenshots.shown == nil, "not while the editor is open")
    flow.closeSheet()
    flow.open([PhoneIdeaPhoto(photoID: BastionID.make(), width: 1, height: 1, bytes: 1)], at: 0)
    flow.screenshots.taken(shot)
    #expect(flow.screenshots.shown == nil, "not while the viewer is open")
    flow.viewing = nil
    talking = true
    flow.screenshots.taken(shot)
    #expect(flow.screenshots.shown == nil, "not while a talk runs")
    talking = false
    flow.screenshots.taken(shot)
    #expect(flow.screenshots.shown != nil)

    // New idea: the editor, the screenshot as its first photo.
    flow.newIdea(with: shot)
    #expect(flow.screenshots.shown == nil)
    guard case .editor(let editor)? = flow.sheet else {
        Issue.record("no editor")
        return
    }
    await a1001_until("the screenshot is added") { editor.photos.count == 1 }
    #expect(editor.values.heading == "New idea" && editor.values.focusTitle && editor.photos[0].height == 80)
}

@MainActor @Test func a1501_addToAnIdeaThatIsFullCannotBePicked() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1501Host()
    var full = BNIdea()
    full.ideaID = BastionID.make()
    full.title = "Front desks"
    full.source = "typed"
    full.createdMs = 1_795_000_000_000
    full.photos = (0..<Limits.ideaPhotosMax).map { _ in
        var photo = BNIdeaPhoto()
        photo.photoID = BastionID.make()
        photo.width = 10
        photo.height = 10
        return photo
    }
    var open = full
    open.ideaID = BastionID.make()
    open.title = "Gym TV"
    open.photos = Array(full.photos.prefix(2))
    host.answer = { body in
        if case .listIdeas = body {
            var list = BNIdeaList()
            list.ideas = [full, open]
            return .ideas(list)
        }
        return A1501Host.stores(body)
    }
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    await store.refresh()
    let flow = IdeaFlow(ideas: store, talking: { false })
    let shot = PhotoPicture(image: a1501_image(width: 40, height: 80))
    flow.addTo(with: shot)
    guard case .addTo? = flow.sheet else {
        Issue.record("no sheet")
        return
    }
    let values = AddToIdeaValues.of(store.all, now: Date(), shot: shot)
    #expect(values.rows.first { $0.id == full.ideaID }?.full == true)
    #expect(values.rows.first { $0.id == open.ideaID }?.full == false)
    #expect(AddToIdeaSheet.filter(values.rows, "gym tv").map(\.id) == [open.ideaID])
    #expect(AddToIdeaSheet.filter(values.rows, "FRONT").map(\.id) == [full.ideaID])

    flow.picked(full.ideaID)
    guard case .addTo? = flow.sheet else {
        Issue.record("a full idea opened its editor")
        return
    }
    flow.picked(open.ideaID)
    guard case .editor(let editor)? = flow.sheet else {
        Issue.record("no editor")
        return
    }
    #expect(editor.values.heading == "Edit idea" && editor.ideaID == open.ideaID)
    await a1001_until("the screenshot goes at the end") { editor.photos.count == 3 }
    #expect(editor.photos.prefix(2).map(\.photoID) == open.photos.map(\.photoID))
}

// MARK: The fixture host

@Test func a1501_theFixtureHostKeepsPhotosEditsAndLinks() async throws {
    let world = FixtureWorld()
    let listed = await world.listIdeas()
    let tv = try #require(listed.first { $0.ideaID == PhoneIdeaPhotosSample.tvID })
    #expect(tv.photos.count == 3 && tv.url.hasPrefix("https://x.com/") && tv.source == "shared" && tv.editedMs > 0)
    #expect(listed.contains { $0.ideaID == PhoneIdeaPhotosSample.streakID && $0.photos.isEmpty && !$0.url.isEmpty })
    let sample = try #require(await world.readPhoto(tv.photos[0].photoID))
    #expect(Array(sample.data.prefix(3)) == [0xFF, 0xD8, 0xFF])
    #expect(await world.readPhoto(BastionID.make()) == nil)

    // A photo, then the idea that lists it.
    let ideaID = BastionID.make()
    var put = BNPutIdeaPhoto()
    put.photoID = BastionID.make()
    put.ideaID = ideaID
    put.mediaType = "image/jpeg"
    put.width = 100
    put.height = 80
    put.data = try IdeaPhotoEncoder.encode(a1501_image(width: 100, height: 80)).data
    guard case .success = await world.putPhoto(put) else {
        Issue.record("the photo was refused")
        return
    }
    var bad = put
    bad.data = Data("not a jpeg".utf8)
    bad.photoID = BastionID.make()
    #expect(await a1501_code(world.putPhoto(bad)) == .invalidArgument)

    var save = BNSaveIdea()
    save.ideaID = ideaID
    save.title = "Gym TV"
    save.source = "typed"
    save.createdMs = 1_795_000_000_000
    save.photoIds = [BastionID.make()]
    #expect(await a1501_code(world.save(save, now: Date())) == .failedPrecondition)
    save.photoIds = [put.photoID]
    guard case .success(let stored) = await world.save(save, now: Date()) else {
        Issue.record("the idea was refused")
        return
    }
    #expect(stored.photos.map(\.photoID) == [put.photoID])

    // An edit: newer wins, a retry changes nothing.
    var edit = save
    edit.title = "Gym TV, by level"
    edit.editedMs = 10
    edit.photoIds = []
    edit.url = "https://x.com/a/status/2"
    guard case .success(let edited) = await world.save(edit, now: Date()) else {
        Issue.record("the edit was refused")
        return
    }
    #expect(edited.title == "Gym TV, by level" && edited.photos.isEmpty && edited.url == edit.url && edited.editedMs == 10)
    #expect(await world.readPhoto(put.photoID) == nil, "the photo the edit left out is gone")
    var older = edit
    older.title = "Older"
    guard case .success(let kept) = await world.save(older, now: Date()) else { return }
    #expect(kept.title == "Gym TV, by level")
}

private func a1501_code<T>(_ result: Result<T, FixtureRefusal>) -> BNErrorCode? {
    if case .failure(let refusal) = result { return refusal.code }
    return nil
}

// MARK: The screens

@MainActor @Test func a1501_theNewScreensOpenByNameAndDraw() throws {
    let screens: [PhoneScreen] = [.editorNew, .editorPhotos, .ideaPhotos, .photoViewer, .ideasPhotos, .screenshotCard, .addToIdea]
    for screen in screens {
        #expect(PhoneRoot.ideasScreen(for: ["--screen", screen.rawValue]) == screen)
        #expect(PhoneRoot.path(for: ["--screen", screen.rawValue]) == [])
    }
    #expect(PhoneIdeaPhotosSample.idea.photos.count == 3 && PhoneIdeaPhotosSample.idea.photos.allSatisfy { $0.picture != nil })
    #expect(PhoneIdeaPhotosSample.idea.link?.site == "x.com" && PhoneIdeaPhotosSample.idea.source == "Shared")
    #expect(PhoneIdeaPhotosSample.idea.edited == "edited\u{00A0}25m\u{00A0}ago")
    let rows = PhoneIdeaPhotosSample.list.sections.flatMap(\.rows)
    #expect(rows.first { $0.id == PhoneIdeaPhotosSample.tvID }?.thumb?.picture != nil)
    #expect(rows.first { $0.id == PhoneIdeaPhotosSample.streakID }?.site == "x.com")
    #expect(PhoneIdeaPhotosSample.addToIdea.rows.first { $0.id == PhoneIdeaPhotosSample.fullID }?.full == true)
    #if os(macOS)
    for screen in screens {
        let bitmap = try #require(NSBitmapImageRep(data: try PhoneSnapshot.png(of: screen)))
        expectThemePicture(bitmap, screen.rawValue, colors: 40)
    }
    #endif
}

@Test func a1501_theLinkOfAnIdeaReadsAsSiteAndPath() {
    let github = "https://www.github.com/openai/codex?tab=readme"
    #expect(IdeaLinkValues.of(github) == IdeaLinkValues(url: github, site: "github.com", path: "/openai/codex", opens: URL(string: github)))
    #expect(IdeaLinkValues.of("https://x.com/")?.path == "")
    #expect(IdeaLinkValues.of("HTTP://example.com/a")?.opens != nil)
    #expect(IdeaLinkValues.of("") == nil)
    #expect(IdeaValues.sourceName("shared") == "Shared" && IdeaValues.sourceName("typed") == "Typed")
    #expect(IdeaValues.edited(0, now: Date()) == nil)
    #expect(IdeaValues.edited(1_000_000, now: Date(timeIntervalSince1970: 1_000 + 3 * 3_600)) == "edited\u{00A0}3h\u{00A0}ago")
}

// MARK: Defense in depth (the lead's security review)

@Test func a1501_aPhotoIDThatIsNoUUIDNeverBecomesAPath() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let files = IdeaPhotoFiles(folder: temp.folder)
    // A file beside the folder that a path out of it would reach.
    let outside = temp.url.appendingPathComponent("x.jpg")
    try Data("keep".utf8).write(to: outside)
    let bad = ["../x", "../../x", "a/b", "/tmp/x", "", "..", "8A0B2C4D-1E2F-4A3B-8C4D-5E6F7A8B9C0D", "8a0b2c4d-1e2f-4a3b-8c4d-5e6f7a8b9c0d.jpg"]
    for photoID in bad {
        #expect(throws: IdeaPhotoFilesError.invalidID, "\(photoID)") { try files.file(photoID) }
        #expect(throws: IdeaPhotoFilesError.invalidID, "\(photoID)") { try files.read(photoID) }
        #expect(throws: IdeaPhotoFilesError.invalidID, "\(photoID)") { try files.write(Data([0xFF, 0xD8, 0xFF]), photoID: photoID) }
        #expect(throws: IdeaPhotoFilesError.invalidID, "\(photoID)") { try files.take(outside, photoID: photoID) }
        #expect(!files.has(photoID))
        files.remove(photoID)
    }
    #expect(try Data(contentsOf: outside) == Data("keep".utf8), "nothing outside idea-photos/ is touched")
    let made = (try? FileManager.default.contentsOfDirectory(atPath: files.url.path)) ?? []
    #expect(made.isEmpty, "no file was written: \(made)")

    // Ideas that come in lose such photos, and keep the others.
    let good = BastionID.make()
    var idea = BNIdea()
    idea.ideaID = BastionID.make()
    idea.title = "T"
    idea.photos = ["../../x", good, "a/b"].map { photoID in
        var photo = BNIdeaPhoto()
        photo.photoID = photoID
        return photo
    }
    #expect(PhoneIdea(idea).photos.map(\.photoID) == [good])
    let item = SharedItem(
        ideaID: BastionID.make(), title: "T", body: "", url: "", createdMs: 1,
        photos: [SharedPhoto(photoID: "../x", width: 1, height: 1, bytes: 1), SharedPhoto(photoID: good, width: 1, height: 1, bytes: 1)])
    #expect(PhoneIdea(shared: item).photos.map(\.photoID) == [good])
    let file = PendingIdeasFile(folder: temp.folder)
    let pending = #"{"ideas":[{"idea_id":"8a0b2c4d-1e2f-4a3b-8c4d-5e6f7a8b9c0d","title":"T","body":"","summary":"","transcript":"","source":"typed","created_ms":42,"photos":[{"photo_id":"../x","width":1,"height":1,"bytes":1}]}]}"#
    try Data(pending.utf8).write(to: file.url)
    #expect(try file.load().first?.photos.isEmpty == true)
}

@MainActor @Test func a1501_aSharedItemWithABadPhotoIDMovesNoFileOutOfItsFolder() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let shared = SharedFolder(url: temp.url.appendingPathComponent("group", isDirectory: true))
    try FileManager.default.createDirectory(at: shared.url, withIntermediateDirectories: true)
    let secret = temp.url.appendingPathComponent("secret.jpg")
    try Data("secret".utf8).write(to: secret)
    let item = SharedItem(
        ideaID: BastionID.make(), title: "Shared", body: "", url: "", createdMs: 1_795_000_000_000,
        photos: [SharedPhoto(photoID: "../../secret", width: 1, height: 1, bytes: 6)])
    try shared.inbox.add(item, photos: [:])
    let host = A1501Host()
    host.ready = false
    host.answer = { _ in nil }
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam, inbox: shared.inbox)
    store.takeShared()
    #expect(try Data(contentsOf: secret) == Data("secret".utf8))
    #expect(store.pending.first?.photos.isEmpty == true, "the idea goes without the photo")
}

@Test func a1501_onlyAWebLinkOpens() {
    for text in ["javascript:alert(1)", "file:///etc/passwd", "bastion://pair?code=1", "mailto:a@b.c", "https://", "https:///path", "x.com/a/status/1"] {
        let link = IdeaLinkValues.of(text)
        #expect(link?.opens == nil, "\(text) must not open")
        #expect(link?.site == text && link?.path == "", "\(text) shows as its text")
    }
    #expect(IdeaLinkValues.of("https://x.com/a/status/1")?.opens == URL(string: "https://x.com/a/status/1"))
    #expect(IdeaLinkValues.of("http://example.com")?.opens == URL(string: "http://example.com"))
}

// MARK: The review of the lead

/// A load of a photo that waits until the test lets it go.
actor A1501Gate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var open = false
    var count: Int { waiting.count }

    func pass() async {
        if open { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        open = true
        for waiter in waiting { waiter.resume() }
        waiting = []
    }
}

@MainActor @Test func a1501_saveWaitsForAPhotoOnItsWayAndDiscardLeavesNoFile() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let files = IdeaPhotoFiles(folder: temp.folder)
    let bytes = a1501_file(a1501_image(width: 120, height: 90))

    // Save is off while a photo is being added, and the idea waits for it.
    let gate = A1501Gate()
    let editor = IdeaEditorModel(newTitle: "Gym TV", files: files)
    let adding = Task { await editor.add([{ await gate.pass(); return bytes }]) }
    await a1001_until("the photo is on its way") { editor.values.adding == 1 }
    #expect(!editor.values.canSave && editor.saved(now: Date()) == nil)
    await gate.release()
    await adding.value
    #expect(editor.values.canSave && editor.photos.count == 1)
    #expect(try #require(editor.saved(now: Date())).photos.count == 1)

    // Discard while a photo is on its way: when it ends, it writes no file.
    let late = A1501Gate()
    let discarded = IdeaEditorModel(newTitle: "Gym TV", files: files)
    let ending = Task { await discarded.add([{ await late.pass(); return bytes }]) }
    await a1001_until("the photo is on its way") { discarded.values.adding == 1 }
    #expect(discarded.values.hasChanges, "Cancel asks first")
    discarded.discard()
    await late.release()
    await ending.value
    #expect(discarded.photos.isEmpty)
    let names = try FileManager.default.contentsOfDirectory(atPath: files.url.path)
    #expect(names == ["\(editor.photos[0].photoID).jpg"], "only the saved photo has a file: \(names)")
}

@MainActor @Test func a1501_aSharedItemWhosePhotoDidNotMoveStaysInTheInbox() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let shared = SharedFolder(url: temp.url.appendingPathComponent("group", isDirectory: true))
    try FileManager.default.createDirectory(at: shared.url, withIntermediateDirectories: true)
    let photo = a1501_file(a1501_image(width: 64, height: 48))
    let present = BastionID.make()
    let absent = BastionID.make()
    let item = SharedItem(
        ideaID: BastionID.make(), title: "Two photos", body: "", url: "", createdMs: 1_795_000_000_000,
        photos: [SharedPhoto(photoID: present, width: 64, height: 48, bytes: photo.count), SharedPhoto(photoID: absent, width: 64, height: 48, bytes: photo.count)])
    // The file of the second photo is not there yet: its move fails.
    try shared.inbox.add(item, photos: [present: photo])
    let host = A1501Host()
    host.ready = false
    host.answer = { _ in nil }
    let file = PendingIdeasFile(folder: temp.folder)
    let store = IdeasStore(file: file, host: host.seam, inbox: shared.inbox)
    store.takeShared()
    #expect(try shared.inbox.items().map(\.ideaID) == [item.ideaID], "it stays, to be tried again")
    #expect(try !store.isPending(item.ideaID) && file.load().isEmpty)

    // Next time the file is there: the idea comes in whole.
    try photo.write(to: shared.inbox.photoURL(absent))
    store.takeShared()
    #expect(try shared.inbox.items().isEmpty)
    #expect(store.pending.first { $0.ideaID == item.ideaID }?.photos.map(\.photoID) == [present, absent])
    #expect(store.photos.has(present) && store.photos.has(absent))
}

@MainActor @Test func a1501_aSharedIdeaEditedOfflineIsNotReplacedByItsFirstVersion() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let shared = SharedFolder(url: temp.url.appendingPathComponent("group", isDirectory: true))
    try FileManager.default.createDirectory(at: shared.url, withIntermediateDirectories: true)
    let item = SharedItem(ideaID: BastionID.make(), title: "First", body: "", url: "https://x.com/a/status/1", createdMs: 1_795_000_000_000, photos: [])
    try shared.inbox.add(item, photos: [:])
    let host = A1501Host()
    host.ready = false
    host.answer = { _ in nil }
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam, inbox: shared.inbox)
    store.takeShared()
    var edit = try #require(store.version(item.ideaID))
    edit.title = "Edited on the train"
    edit.editedMs = item.createdMs + 1
    store.save(edit)

    // The item is in the inbox again (a remove that did not happen): it only leaves.
    try shared.inbox.add(item, photos: [:])
    store.takeShared()
    #expect(try shared.inbox.items().isEmpty)
    #expect(store.version(item.ideaID)?.title == "Edited on the train")
    #expect(store.pending.count == 1)
}

@MainActor @Test func a1501_aNewerEditOnTheHostThatRemovedTheLinkIsNoOlderHost() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1501Host()
    // The host holds a newer edit, with no link.
    host.answer = { body in
        guard case .saveIdea(let save) = body else { return A1501Host.stores(body) }
        var stored = a1501_stored(save)
        stored.editedMs = save.editedMs + 1_000
        stored.url = ""
        return .idea(stored)
    }
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    var edit = a1001_sample()
    edit.url = "https://x.com/a/status/1"
    edit.editedMs = edit.createdMs + 5
    store.save(edit)
    await a1001_until("the answer") { !store.isPending(edit.ideaID) }
    #expect(store.refused[edit.ideaID] == nil)
    #expect(store.saved.first { $0.ideaID == edit.ideaID }?.url == "")
}

@Test func a1501_theFixtureAnswersARetryBeforeItChecksThePhotos() async throws {
    let world = FixtureWorld()
    var save = BNSaveIdea()
    save.ideaID = BastionID.make()
    save.title = "Gym TV"
    save.source = "typed"
    save.createdMs = 1_795_000_000_000
    save.editedMs = 20
    guard case .success = await world.save(save, now: Date()) else {
        Issue.record("the idea was refused")
        return
    }
    // A retry, and an older edit, that list a photo the host does not have.
    var retry = save
    retry.photoIds = [BastionID.make()]
    guard case .success(let stored) = await world.save(retry, now: Date()) else {
        Issue.record("a retry was refused for its photo")
        return
    }
    #expect(stored.photos.isEmpty && stored.editedMs == 20)
    retry.editedMs = 10
    guard case .success = await world.save(retry, now: Date()) else {
        Issue.record("an older edit was refused for its photo")
        return
    }
    // A newer edit with that photo: refused.
    retry.editedMs = 30
    #expect(await a1501_code(world.save(retry, now: Date())) == .failedPrecondition)
}
