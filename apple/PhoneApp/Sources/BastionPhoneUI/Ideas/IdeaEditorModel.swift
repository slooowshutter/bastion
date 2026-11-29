import CoreGraphics
import Foundation
import Observation
import BastionKit

// Card A1501 (CONTRACTS-15.md 4.1). What the editor holds while it is open:
// the title, the body, the link and the photos of one idea, new or kept by
// the host already. A photo is encoded and written to `idea-photos/` the
// moment it is added; Save gives the idea to `IdeasStore.save`.

/// The link of an idea as a screen shows it: the site, then the path.
struct IdeaLinkValues: Equatable, Sendable {
    var url: String
    /// "x.com", "github.com": no scheme, no `www.`. For a link that does
    /// not open, the text as it is.
    var site: String
    /// "/fitfight/status/1859302214567890123", or empty.
    var path: String
    /// What a tap opens: only an `http` or `https` link with a host. Nil for
    /// any other (`javascript:`, `file:`, an app's own scheme, no host),
    /// which shows as plain grey text and does nothing on a tap.
    var opens: URL?

    /// The link of `url`, or nil for an empty one. The one check of what
    /// may open: the screens only follow `opens`.
    static func of(_ url: String) -> IdeaLinkValues? {
        guard !url.isEmpty else { return nil }
        guard let parts = URLComponents(string: url), let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let host = parts.host, !host.isEmpty, let opens = parts.url
        else {
            return IdeaLinkValues(url: url, site: url, path: "", opens: nil)
        }
        let site = host.lowercased().hasPrefix("www.") ? String(host.dropFirst(4)) : host.lowercased()
        let path = parts.percentEncodedPath == "/" ? "" : (parts.path.isEmpty ? parts.percentEncodedPath : parts.path)
        return IdeaLinkValues(url: url, site: site, path: path, opens: opens)
    }
}

/// What the editor shows (4.1).
struct IdeaEditorValues: Equatable, Sendable {
    /// "New idea" or "Edit idea".
    var heading: String
    /// Save is on: the title holds more than spaces, and no photo is being
    /// added (its tile spins).
    var canSave: Bool
    /// "247/300", from 80 % of the limit of the title; nil below.
    var titleCount: String?
    /// The title is at its limit: it takes no more.
    var titleFull = false
    var link: IdeaLinkValues?
    /// The photos, the first one first.
    var photos: [IdeaPhotoTile]
    /// Photos that are being read and encoded: a tile with a spinner each.
    var adding: Int
    /// How many more photos the idea can take.
    var photosLeft: Int
    /// "This photo could not be added." under the row, or nil.
    var photoError: String?
    /// The grey line of a voice idea: its summary and talk do not change.
    var voiceNote: String?
    /// Something changed since the editor opened: Cancel asks first.
    var hasChanges: Bool
    /// A new idea opens with the keyboard in the title.
    var focusTitle: Bool

    var canAddPhoto: Bool { photosLeft > 0 }

    nonisolated static let voiceLine = "The summary and the talk stay as they are."
}

@MainActor
@Observable
final class IdeaEditorModel: Identifiable {
    /// The idea as it was when the editor opened; nil for a new one.
    let original: PhoneIdea?
    let ideaID: String
    private(set) var title: String
    var body: String
    private(set) var url: String
    private(set) var photos: [PhoneIdeaPhoto]
    private(set) var adding = 0
    private(set) var photoError: String?

    /// The title and body that the editor opened with: a new idea from the
    /// quick field starts with its text, and that text is a change.
    @ObservationIgnored private let startTitle: String
    @ObservationIgnored private let startBody: String
    @ObservationIgnored let files: IdeaPhotoFiles
    /// The pictures of the photos added here, and the screen's cache for the
    /// photos the idea had.
    @ObservationIgnored let cache: IdeaPhotoCache?
    private var pictures: [String: PhotoPicture] = [:]
    /// Photos added in this editor: Discard removes their files.
    @ObservationIgnored private var addedHere: Set<String> = []
    /// Saved or discarded: an add that ends later writes no file.
    @ObservationIgnored private var closed = false

    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    /// The editor of a new idea, with the text of the quick field: its
    /// first line is the title, the lines after it the body.
    init(newTitle: String = "", files: IdeaPhotoFiles, cache: IdeaPhotoCache? = nil, id: String = BastionID.make()) {
        original = nil
        ideaID = id
        let typed = PhoneIdea.typed(newTitle, id: id, now: Date())
        title = PhoneIdea.start(of: typed?.title ?? "", maxBytes: Limits.ideaTitleMaxBytes)
        body = typed?.body ?? ""
        url = ""
        photos = []
        startTitle = ""
        startBody = ""
        self.files = files
        self.cache = cache
    }

    /// The editor of `idea`, as the phone has it now.
    init(editing idea: PhoneIdea, files: IdeaPhotoFiles, cache: IdeaPhotoCache? = nil) {
        original = idea
        ideaID = idea.ideaID
        title = idea.title
        body = idea.body
        url = idea.url
        photos = idea.photos
        startTitle = idea.title
        startBody = idea.body
        self.files = files
        self.cache = cache
    }

    var values: IdeaEditorValues {
        let bytes = title.utf8.count
        let limit = Limits.ideaTitleMaxBytes
        return IdeaEditorValues(
            heading: original == nil ? "New idea" : "Edit idea",
            canSave: !Self.trimmed(title).isEmpty && adding == 0,
            titleCount: bytes * 5 >= limit * 4 ? "\(bytes)/\(limit)" : nil,
            titleFull: bytes >= limit,
            link: IdeaLinkValues.of(url),
            photos: photos.map { photo in
                if let picture = pictures[photo.photoID] {
                    return IdeaPhotoTile(id: photo.photoID, width: photo.width, height: photo.height, picture: picture)
                }
                return cache?.tile(photo, .thumb) ?? IdeaPhotoTile(id: photo.photoID, width: photo.width, height: photo.height)
            },
            adding: adding,
            photosLeft: photosLeft,
            photoError: photoError,
            voiceNote: original?.source == PhoneIdea.Source.voice ? IdeaEditorValues.voiceLine : nil,
            hasChanges: hasChanges,
            focusTitle: original == nil)
    }

    var photosLeft: Int { max(0, Limits.ideaPhotosMax - photos.count - adding) }

    var hasChanges: Bool {
        title != startTitle || body != startBody || url != (original?.url ?? "")
            || photos.map(\.photoID) != (original?.photos.map(\.photoID) ?? []) || adding > 0
    }

    // MARK: Text

    /// The title as typed. At `Limits.ideaTitleMaxBytes` it takes no more.
    /// Return moves to the body: the part after a new line goes to the start
    /// of the body, and the answer is true (the keyboard moves there).
    @discardableResult
    func setTitle(_ text: String) -> Bool {
        guard let newline = text.firstIndex(where: \.isNewline) else {
            title = PhoneIdea.start(of: text, maxBytes: Limits.ideaTitleMaxBytes)
            return false
        }
        title = PhoneIdea.start(of: String(text[..<newline]), maxBytes: Limits.ideaTitleMaxBytes)
        let rest = String(text[text.index(after: newline)...]).trimmingCharacters(in: .newlines)
        if !rest.isEmpty { body = body.isEmpty ? rest : rest + "\n" + body }
        return true
    }

    /// The link goes; the editor never asks for one.
    func removeLink() {
        url = ""
    }

    // MARK: Photos

    /// Adds photos (from the library or the camera), in order, up to the
    /// photos left: each file is read by its `load`, encoded off the main
    /// actor, written to `idea-photos/`, then shown, and a tile with a
    /// spinner holds its place meanwhile. One that fails says why under the
    /// row.
    func add(_ loads: [@Sendable () async throws -> Data]) async {
        let taken = Array(loads.prefix(photosLeft))
        guard !taken.isEmpty else { return }
        photoError = nil
        adding += taken.count
        for load in taken {
            let encoded: Result<EncodedPhoto, any Error>
            do {
                let file = try await load()
                encoded = await Task.detached(priority: .userInitiated) { Result { try IdeaPhotoEncoder.encode(file) } }.value
            } catch {
                encoded = .failure(error)
            }
            adding -= 1
            place(encoded)
        }
    }

    /// Adds image files that the phone holds already (the camera, a test).
    func add(files images: [Data]) async {
        await add(images.map { file in { file } })
    }

    /// Adds a picture already drawn: the window of a screenshot (4.6).
    func add(image: CGImage) async {
        guard photosLeft > 0 else { return }
        photoError = nil
        adding += 1
        let encoded = await Task.detached(priority: .userInitiated) { Result { try IdeaPhotoEncoder.encode(image) } }.value
        adding -= 1
        place(encoded)
    }

    /// A photo that could not be read or encoded: the line under the row.
    func failed(_ error: any Error) {
        ideasLog.error("a photo could not be added: \(String(describing: error), privacy: .public)")
        photoError = (error as? IdeaPhotoError)?.description ?? IdeaPhotoError.unreadable.description
    }

    private func place(_ encoded: Result<EncodedPhoto, any Error>) {
        // The editor closed while this photo was encoded: no file is left behind.
        guard !closed else { return }
        do {
            let photo = try encoded.get()
            let photoID = BastionID.make()
            try files.write(photo.data, photoID: photoID)
            addedHere.insert(photoID)
            photos.append(PhoneIdeaPhoto(photoID: photoID, width: photo.width, height: photo.height, bytes: photo.data.count))
            if let picture = PhotoPicture.decode(photo.data, edge: PhotoSize.thumb.rawValue) {
                pictures[photoID] = picture
                cache?.keep(picture, photoID, .thumb)
            }
        } catch {
            failed(error)
        }
    }

    /// Takes a photo out of the idea. A photo added in this editor loses its
    /// file at once; one the idea had keeps it until the host has the edit.
    func remove(_ photoID: String) {
        photos.removeAll { $0.photoID == photoID }
        if addedHere.remove(photoID) != nil {
            pictures[photoID] = nil
            files.remove(photoID)
        }
    }

    // MARK: Save and Cancel

    /// The idea to save at `now` (4.1, "Save"), or nil while the title is
    /// empty. A new one is `typed` with `edited_ms` 0; an edit keeps its ID,
    /// source, summary, transcript and date, with `edited_ms` now.
    func saved(now: Date) -> PhoneIdea? {
        let title = Self.trimmed(title)
        // A photo on its way would be left out: Save waits for it.
        guard !title.isEmpty, adding == 0 else { return nil }
        let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        addedHere = []
        closed = true
        guard var idea = original else {
            return PhoneIdea(
                ideaID: ideaID, title: title, body: body, summary: "", transcript: "", source: PhoneIdea.Source.typed,
                createdMs: PhoneIdea.milliseconds(now), url: url, photos: photos)
        }
        idea.title = title
        idea.body = body
        idea.url = url
        idea.photos = photos
        idea.editedMs = max(PhoneIdea.milliseconds(now), idea.editedMs + 1)
        return idea
    }

    /// Discard: the files of the photos added here go, and a photo still
    /// being added writes none when it ends.
    func discard() {
        closed = true
        for photoID in addedHere { files.remove(photoID) }
        addedHere = []
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
