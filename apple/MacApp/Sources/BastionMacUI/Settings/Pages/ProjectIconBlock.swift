import AppKit
import BastionKit
import SwiftUI

// Card A3203 (CONTRACTS-32.md 8.1). The Icon block of Settings → Projects, under the picker "Project": the face now
// (large, and at Sidebar size on the light and the dark window), "Choose a file…", "Use the letter", "Look again",
// "Reset", and the grid of the images found in the project, in four groups. A click makes an image the icon
// everywhere at once, with no Save.

/// What the block shows of one project, and what its buttons send. Bound to the project where it began: an answer
/// for another one changes nothing.
@MainActor
final class ProjectIconBlockModel: ObservableObject {
    /// A group of the grid, in this order, each shown only when it has an image.
    enum Group: String, CaseIterable, Sendable {
        case favicons = "Favicons"
        case svg = "SVG"
        case png = "PNG"
        case other = "Other"
    }

    /// The project the block is for.
    let ref: ProjectSettingsRef
    /// The found icons, by group, in the engine's order inside each. Empty until `load` answers.
    @Published private(set) var groups: [(group: Group, icons: [BNFoundIcon])] = []
    /// The bytes of each found icon read so far, by path, for its cell.
    @Published private(set) var files: [String: Data] = [:]
    /// The paths whose file macOS cannot draw: their cell shows a mark.
    @Published private(set) var undrawable: Set<String> = []
    /// True while the grid is read (at the start, and on "Look again").
    @Published private(set) var loading = false
    /// The host's message, or "macOS cannot draw this file", under the block. nil: none.
    @Published private(set) var problem: String?

    /// `run` sends a command to the project's host (`WorkController.runIcon`, or a test's).
    init(ref: ProjectSettingsRef, run: @escaping ProjectIconMaker.Run) {
        self.ref = ref
        notBuilt("A3203")
    }

    /// Reads the grid (`list_project_icons`), then each file of it (`read_project_icon_file`), in the order shown.
    func load() async {
        notBuilt("A3203")
    }

    /// "Look again": `load`, then, when `icon` (the project's now) has no pick, sends what the first candidate that
    /// draws gives, as the Mac's look by itself does (section 5.1), so a logo added since can win.
    func lookAgain(_ icon: BNProjectIcon) async {
        notBuilt("A3203")
    }

    /// A click on a cell: draws its file and sends `set_project_icon` with its path. A file that does not draw sends
    /// nothing and says "macOS cannot draw this file".
    func pick(_ icon: BNFoundIcon) async {
        notBuilt("A3203")
    }

    /// "Choose a file…", a drop or a paste: draws the bytes and sends them as the upload.
    func upload(_ data: Data) async {
        notBuilt("A3203")
    }

    /// "Use the letter".
    func useLetter() async {
        notBuilt("A3203")
    }

    /// "Reset": back to by itself.
    func reset() async {
        notBuilt("A3203")
    }

    /// `icons` in the groups of the grid: "Favicons" for the kind `FAVICON`, then the others by format.
    nonisolated static func groups(of icons: [BNFoundIcon]) -> [(group: Group, icons: [BNFoundIcon])] {
        notBuilt("A3203")
    }

    /// The grey line under a cell: its format in upper case, its size in pixels when known, and "Template" for a
    /// stock file: "SVG", "PNG · 1024×1024", "ICO · 256×256 · Template".
    nonisolated static func caption(of icon: BNFoundIcon) -> String {
        notBuilt("A3203")
    }

    /// The quiet line beside the face: "Looking…", "Picked by itself · public/favicon.svg", "Nothing found: the
    /// letter", "Your upload", "The letter", or the path of the owner's pick.
    nonisolated static func line(of icon: BNProjectIcon) -> String {
        notBuilt("A3203")
    }
}

/// The block in the page, for the project the page shows.
struct ProjectIconBlock: View {
    @ObservedObject var model: ProjectIconBlockModel
    /// The project now, as the host sent it last.
    let project: BNProject
    let tokens: StyleTokens

    var body: some View {
        notBuilt("A3203")
    }
}
