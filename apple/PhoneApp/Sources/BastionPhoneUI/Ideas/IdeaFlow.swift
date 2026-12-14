import Foundation
import Observation
import BastionKit

// Card A1501 (CONTRACTS-15.md 4.1, 4.4, 4.6). What opens over the screens of
// the ideas in the live app: the editor, the Add to an idea sheet, the photo
// viewer, and the card of a screenshot, with the cache of the pictures. The
// root presents them; the screens ask for them through it.

/// The one sheet of the ideas: the editor, or the Add to an idea sheet with
/// its screenshot. One sheet, so that a pick in the sheet becomes the editor.
enum IdeaSheet: Identifiable {
    case editor(IdeaEditorModel)
    case addTo(PhotoPicture)

    var id: String {
        switch self {
        case .editor(let model): "editor-\(model.ideaID)"
        case .addTo: "add-to"
        }
    }
}

/// The photos that the viewer shows, from `start`.
struct IdeaViewing: Identifiable, Equatable, Sendable {
    var photos: [PhoneIdeaPhoto]
    var start: Int
    var id: String { photos.map(\.photoID).joined(separator: ",") + "@\(start)" }
}

@MainActor
@Observable
final class IdeaFlow {
    let pictures: IdeaPhotoCache
    let screenshots: ScreenshotWatch
    var sheet: IdeaSheet? {
        didSet { if sheet != nil { ideas.presenting = self } }
    }
    var viewing: IdeaViewing? {
        didSet { if viewing != nil { ideas.presenting = self } }
    }

    @ObservationIgnored let ideas: IdeasStore

    /// No side effect: SwiftUI may make it again and keep the first.
    init(ideas: IdeasStore, talking: @escaping @MainActor () -> Bool, screenshots: ScreenshotWatch = ScreenshotWatch()) {
        self.ideas = ideas
        pictures = ideas.pictures
        self.screenshots = screenshots
        screenshots.blocked = { [weak self] in
            guard let self else { return true }
            return self.editorOpen || self.viewing != nil || talking()
        }
    }

    var editorOpen: Bool {
        if case .editor? = sheet { return true }
        return false
    }

    /// The editor of a new idea, with the text of the quick field (4.1).
    func compose(_ text: String) {
        sheet = .editor(IdeaEditorModel(newTitle: text, files: ideas.photos, cache: pictures))
    }

    /// The editor of an idea, as the phone has it now.
    func edit(_ ideaID: String, base: PhoneIdea? = nil) {
        guard let idea = Self.newest(ideas.version(ideaID), base) else { return }
        sheet = .editor(IdeaEditorModel(editing: idea, files: ideas.photos, cache: pictures))
    }

    /// The card's New idea: the editor with the screenshot as its first
    /// photo and the keyboard in the title (4.6).
    func newIdea(with shot: PhotoPicture) {
        screenshots.close()
        let model = IdeaEditorModel(files: ideas.photos, cache: pictures)
        sheet = .editor(model)
        Task { await model.add(image: shot.image) }
    }

    /// The card's Add to an idea: the sheet of the ideas.
    func addTo(with shot: PhotoPicture) {
        screenshots.close()
        sheet = .addTo(shot)
    }

    /// An idea picked in the sheet: its editor, the screenshot at the end.
    func picked(_ ideaID: String) {
        guard case .addTo(let shot)? = sheet, let idea = ideas.version(ideaID), idea.photos.count < Limits.ideaPhotosMax else { return }
        let model = IdeaEditorModel(editing: idea, files: ideas.photos, cache: pictures)
        sheet = .editor(model)
        Task { await model.add(image: shot.image) }
    }

    func closeSheet() {
        sheet = nil
    }

    /// A photo of an idea full screen (4.4).
    func open(_ photos: [PhoneIdeaPhoto], at index: Int) {
        guard photos.indices.contains(index) else { return }
        viewing = IdeaViewing(photos: photos, start: index)
    }

    /// Of two versions of one idea, the one edited last; the whole one (with
    /// its transcript) when both are the same edit.
    static func newest(_ listed: PhoneIdea?, _ whole: PhoneIdea?) -> PhoneIdea? {
        guard let listed else { return whole }
        guard let whole, whole.ideaID == listed.ideaID else { return listed }
        if whole.editedMs > listed.editedMs { return whole }
        var merged = listed
        if merged.transcript.isEmpty { merged.transcript = whole.transcript }
        return merged
    }
}
