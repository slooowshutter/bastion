import AppKit
import BastionKit
import SwiftUI
import UniformTypeIdentifiers
import os

// Card A3203 (CONTRACTS-32.md 8.1). The Icon block of Settings → Projects, under the picker "Project": the face now
// (large, and at Sidebar size on the light and the dark window), "Choose a file…", "Use the letter", "Look again",
// "Reset", and the grid of the images found in the project, in four groups. A click makes an image the icon
// everywhere at once, with no Save.

private let projectIconLogger = Logger(subsystem: "bastion", category: "settings.projects.icon")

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
    /// The image that travels, drawn from each file read so far, by path: what its cell shows.
    @Published fileprivate private(set) var drawn: [String: Data] = [:]
    /// True once the host listed the found icons: an empty grid then means that none were found.
    @Published fileprivate private(set) var listed = false

    fileprivate nonisolated static let cannotDraw = "macOS cannot draw this file"

    private let run: ProjectIconMaker.Run
    /// The found icons in the engine's order: the candidates of "Look again".
    private var found: [BNFoundIcon] = []
    /// Raised by each read of the grid: the answers of an older one are dropped.
    private var generation = 0

    /// `run` sends a command to the project's host (`WorkController.runIcon`, or a test's).
    init(ref: ProjectSettingsRef, run: @escaping ProjectIconMaker.Run) {
        self.ref = ref
        self.run = run
    }

    /// Reads the grid (`list_project_icons`), then each file of it (`read_project_icon_file`), in the order shown.
    func load() async {
        _ = await refresh()
    }

    /// "Look again": `load`, then, when `icon` (the project's now) has no pick, sends what the first candidate that
    /// draws gives, as the Mac's look by itself does (section 5.1), so a logo added since can win.
    func lookAgain(_ icon: BNProjectIcon) async {
        guard await refresh(), icon.pick.isEmpty else { return }
        let candidates = (icon.filePick.isEmpty ? [] : [icon.filePick]) + found.filter(\.byItself).map(\.path)
        for path in candidates {
            if let image = await image(of: path) {
                return await send(pick: "", source: path, image: image, looked: true)
            }
        }
        await send(pick: "", source: "", image: Data(), looked: true)
    }

    /// A click on a cell: draws its file and sends `set_project_icon` with its path. A file that does not draw sends
    /// nothing and says "macOS cannot draw this file".
    func pick(_ icon: BNFoundIcon) async {
        problem = nil
        guard let image = await image(of: icon.path) else {
            if undrawable.contains(icon.path) { problem = Self.cannotDraw }
            return
        }
        await send(pick: icon.path, source: icon.path, image: image)
    }

    /// "Choose a file…", a drop or a paste: draws the bytes and sends them as the upload.
    func upload(_ data: Data) async {
        problem = nil
        guard let image = await Self.draw(data) else {
            problem = Self.cannotDraw
            return
        }
        await send(pick: "upload", source: "upload", image: image)
    }

    /// "Use the letter".
    func useLetter() async {
        await send(pick: "letter", source: "", image: Data())
    }

    /// "Reset": back to by itself.
    func reset() async {
        await send(pick: "", source: "", image: Data())
    }

    /// `icons` in the groups of the grid: "Favicons" for the kind `FAVICON`, then the others by format.
    nonisolated static func groups(of icons: [BNFoundIcon]) -> [(group: Group, icons: [BNFoundIcon])] {
        Group.allCases.compactMap { group in
            let inGroup = icons.filter { self.group(of: $0) == group }
            return inGroup.isEmpty ? nil : (group, inGroup)
        }
    }

    /// The grey line under a cell: its format in upper case, its size in pixels when known, and "Template" for a
    /// stock file: "SVG", "PNG · 1024×1024", "ICO · 256×256 · Template".
    nonisolated static func caption(of icon: BNFoundIcon) -> String {
        var parts = [icon.format.uppercased()]
        if icon.width > 0, icon.height > 0 { parts.append("\(icon.width)×\(icon.height)") }
        if icon.stock { parts.append("Template") }
        return parts.joined(separator: " · ")
    }

    /// The quiet line beside the face: "Looking…", "Picked by itself · public/favicon.svg", "Nothing found: the
    /// letter", "Your upload", "The letter", or the path of the owner's pick.
    nonisolated static func line(of icon: BNProjectIcon) -> String {
        switch icon.pick {
        case "":
            if icon.lookedMs == 0 { return "Looking…" }
            return icon.source.isEmpty || icon.image.isEmpty ? "Nothing found: the letter" : "Picked by itself · \(icon.source)"
        case "upload": return "Your upload"
        case "letter": return "The letter"
        default: return icon.pick
        }
    }

    /// An image dropped, pasted or chosen: the bytes of a file, read away from the main thread, else the bytes
    /// themselves.
    fileprivate func take(_ drop: ProjectIconDrop) async {
        switch drop {
        case .bytes(let data):
            await upload(data)
        case .file(let url):
            switch await Task.detached(priority: .userInitiated, operation: { Result { try Data(contentsOf: url) } }).value {
            case .success(let data):
                await upload(data)
            case .failure(let error):
                projectIconLogger.error("the image \(url.path, privacy: .private) cannot be read: \(error.localizedDescription)")
                problem = "\(url.lastPathComponent) cannot be read: \(error.localizedDescription)"
            }
        }
    }

    // MARK: The host

    private nonisolated static func group(of icon: BNFoundIcon) -> Group {
        if icon.kind == .favicon { return .favicons }
        switch icon.format.lowercased() {
        case "svg": return .svg
        case "png": return .png
        default: return .other
        }
    }

    /// Reads the grid and each of its files. False when the host gave no list, or a newer read began meanwhile.
    private func refresh() async -> Bool {
        generation += 1
        let mine = generation
        loading = true
        problem = nil
        defer { if mine == generation { loading = false } }
        var list = BNListProjectIcons()
        list.projectID = ref.projectID
        let answer = await run(.listProjectIcons(list), ref.hostID)
        guard mine == generation else { return false }
        guard case .success(.projectIcons(let icons)) = answer else {
            fail(answer, command: "list_project_icons", expecting: "icons")
            return false
        }
        found = icons.icons
        groups = Self.groups(of: icons.icons)
        listed = true
        // A file gone since keeps nothing; one still there is read again, since it may have changed.
        let paths = Set(icons.icons.map(\.path))
        files = files.filter { paths.contains($0.key) }
        drawn = drawn.filter { paths.contains($0.key) }
        undrawable.formIntersection(paths)
        for icon in groups.flatMap(\.icons) {
            let data = await fetch(icon.path)
            guard mine == generation else { return false }
            guard let data else { continue }
            let image = await Self.draw(data)
            guard mine == generation else { return false }
            keep(icon.path, data, image)
        }
        return true
    }

    /// The image that travels made from the file at `path`: drawn already, else read and drawn now. nil when the
    /// host cannot give it (its message is under the block) or macOS draws nothing from it (`undrawable`).
    private func image(of path: String) async -> Data? {
        if let image = drawn[path] { return image }
        guard !undrawable.contains(path) else { return nil }
        let data: Data
        if let file = files[path] {
            data = file
        } else {
            guard let read = await fetch(path) else { return nil }
            data = read
        }
        let image = await Self.draw(data)
        keep(path, data, image)
        return image
    }

    private func keep(_ path: String, _ data: Data, _ image: Data?) {
        files[path] = data
        if let image {
            drawn[path] = image
            undrawable.remove(path)
        } else {
            drawn[path] = nil
            undrawable.insert(path)
        }
    }

    /// The bytes of a file of the project. nil when the host refuses: its message is under the block, and the cell
    /// shows the mark of a file that does not draw.
    private func fetch(_ path: String) async -> Data? {
        var read = BNReadProjectIconFile()
        read.projectID = ref.projectID
        read.path = path
        let answer = await run(.readProjectIconFile(read), ref.hostID)
        guard case .success(.projectIconFile(let file)) = answer else {
            fail(answer, command: "read_project_icon_file", expecting: "file")
            undrawable.insert(path)
            return nil
        }
        return file.data
    }

    private func send(pick: String, source: String, image: Data, looked: Bool = false) async {
        var set = BNSetProjectIcon()
        set.projectID = ref.projectID
        set.pick = pick
        set.source = source
        set.image = image
        set.looked = looked
        let answer = await run(.setProjectIcon(set), ref.hostID)
        guard case .success(.project) = answer else { return fail(answer, command: "set_project_icon", expecting: "project") }
        problem = nil
    }

    /// The host's message under the block, or what came in its place, and in the log.
    private func fail(_ answer: Result<BNCommandResult.OneOf_Result, CommandFailure>, command: String, expecting what: String) {
        let message: String
        if case .failure(let failure) = answer { message = failure.message } else { message = "an answer with no \(what)" }
        projectIconLogger.error("\(command) of the project \(self.ref.projectID) on \(self.ref.hostID): \(message)")
        problem = message
    }

    /// The image that travels drawn from `data`, away from the main thread: an SVG or a large file takes a while.
    private nonisolated static func draw(_ data: Data) async -> Data? {
        await Task.detached(priority: .userInitiated) { ProjectIconRender.png(from: data) }.value
    }
}

/// The block of the project the page shows, with a model of its own: the page gives it the project's `.id`, so that
/// another project gets a new one. It reads the grid when it shows, and when the project's machine connects; while
/// that machine is not connected, nothing in it can change.
struct ProjectIconSlot: View {
    let project: BNProject
    let connected: Bool
    let tokens: StyleTokens
    @StateObject private var model: ProjectIconBlockModel

    init(ref: ProjectSettingsRef, project: BNProject, connected: Bool, tokens: StyleTokens, run: @escaping ProjectIconMaker.Run) {
        self.project = project
        self.connected = connected
        self.tokens = tokens
        _model = StateObject(wrappedValue: ProjectIconBlockModel(ref: ref, run: run))
    }

    var body: some View {
        ProjectIconBlock(model: model, project: project, tokens: tokens)
            .disabled(!connected)
            .task(id: connected) {
                if connected { await model.load() }
            }
    }
}

/// The block in the page, for the project the page shows.
struct ProjectIconBlock: View {
    @ObservedObject var model: ProjectIconBlockModel
    /// The project now, as the host sent it last.
    let project: BNProject
    let tokens: StyleTokens

    /// False while the project's machine is not connected.
    @Environment(\.isEnabled) private var isEnabled
    /// The block has the keyboard (a click on it gives it): ⌘V pastes an image into it.
    @State private var focused = false
    /// An image is dragged over the block.
    @State private var targeted = false

    private typealias M = ProjectIconMetrics

    var body: some View {
        let icon = project.icon
        VStack(alignment: .leading, spacing: 0) {
            now(icon)
                .padding(.vertical, SettingsMetrics.rowPadding)
                .background {
                    // Where the keyboard is, and where a drop goes: as wide as a row's wash.
                    RoundedRectangle(cornerRadius: SettingsMetrics.flashRadius)
                        .strokeBorder(focused || targeted ? Color(tokens.accent) : .clear, lineWidth: SettingsMetrics.cardOutlineOn)
                        .padding(.horizontal, -SettingsMetrics.flashOutset)
                }
            found(icon)
            if let problem = model.problem {
                Text(problem)
                    .foregroundStyle(AgentsMetrics.red(tokens))
                    .fixedSize(horizontal: false, vertical: true)
                    .text(tokens, SettingsMetrics.descriptionFont)
                    .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                    .padding(.top, M.problemTop)
            }
        }
        .padding(.bottom, SettingsMetrics.rowPadding)
        .background {
            ProjectIconGround(focused: $focused, targeted: $targeted, isEnabled: isEnabled) { drop in
                Task { await model.take(drop) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Icon")
    }

    // MARK: Now

    /// "Icon", where the face comes from, the buttons; on the right, the face now, large and in a Sidebar's row.
    private func now(_ icon: BNProjectIcon) -> some View {
        let face = ProjectFace.of(project) ?? ProjectFace.letter(of: project.name)
        return HStack(alignment: .center, spacing: SettingsMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Icon")
                    .foregroundStyle(Color(tokens.text))
                    .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                line(icon)
                    .foregroundStyle(Color(tokens.soft))
                    .fixedSize(horizontal: false, vertical: true)
                    .text(tokens, SettingsMetrics.descriptionFont)
                    .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                    .padding(.top, SettingsMetrics.descriptionGap)
                HStack(spacing: AgentsMetrics.buttonSpacing) {
                    AgentsButton(title: "Choose a file…", small: true, isEnabled: isEnabled, tokens: tokens, action: choose)
                    AgentsButton(title: "Use the letter", small: true, isEnabled: isEnabled && icon.pick != "letter", tokens: tokens) {
                        Task { await model.useLetter() }
                    }
                    AgentsButton(title: "Look again", small: true, isEnabled: isEnabled && !model.loading, tokens: tokens) {
                        Task { await model.lookAgain(icon) }
                    }
                    if !icon.pick.isEmpty {
                        AgentsButton(title: "Reset", small: true, isEnabled: isEnabled, tokens: tokens) {
                            Task { await model.reset() }
                        }
                    }
                }
                .padding(.top, M.buttonsTop)
                Text("Or drop or paste an image here.")
                    .foregroundStyle(Color(tokens.soft))
                    .text(tokens, M.hintFont)
                    .padding(.top, M.hintTop)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: M.previewSpacing) {
                Image(nsImage: ProjectIconRender.image(of: face, side: M.face))
                    .frame(width: M.face, height: M.face)
                    .accessibilityLabel("The icon now")
                VStack(spacing: M.chipSpacing) {
                    ForEach(Array(windows.enumerated()), id: \.offset) { _, window in
                        chip(face, ground: window.ground, ink: window.ink)
                            .accessibilityLabel(window.label)
                    }
                }
            }
        }
    }

    /// The line, a path in the code font.
    private func line(_ icon: BNProjectIcon) -> Text {
        let line = ProjectIconBlockModel.line(of: icon)
        let path = icon.pick.isEmpty ? icon.source : icon.pick
        guard !["", "upload", "letter"].contains(path), line.hasSuffix(path) else { return Text(line) }
        return Text(line.dropLast(path.count)) + Text(path).font(tokens.mono(ProjectsMetrics.codeFont))
    }

    /// The Sidebar's ground on the light and on the dark window, and the name's color on each: the theme's panel
    /// and its text, each the ground of one; the light one first.
    private var windows: [(ground: RGB, ink: RGB, label: String)] {
        let own = (ground: tokens.frame, ink: tokens.text)
        let other = (ground: tokens.text, ink: tokens.frame)
        let (light, dark) = AgentsMetrics.isLight(tokens) ? (own, other) : (other, own)
        return [(light.ground, light.ink, "In the Sidebar of a light window"), (dark.ground, dark.ink, "In the Sidebar of a dark window")]
    }

    /// A row of the Sidebar: the face at its size, then the project's name, as the Sidebar draws them.
    private func chip(_ face: ProjectFace, ground: RGB, ink: RGB) -> some View {
        HStack(spacing: SidebarMetrics.rowInnerGap) {
            Image(nsImage: ProjectIconRender.image(of: face, side: SidebarMetrics.iconBox))
                .frame(width: SidebarMetrics.iconBox, height: SidebarMetrics.iconBox)
            Text(project.name)
                .font(tokens.ui(SidebarMetrics.nameSize, .medium))
                .foregroundStyle(Color(ink))
                .lineLimit(1)
        }
        .padding(.horizontal, SidebarMetrics.rowPaddingX)
        .frame(width: M.chipWidth, height: SidebarMetrics.rowHeight, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: M.chipRadius).fill(Color(ground)))
        .innerRing(tokens.lineShade, radius: M.chipRadius)
    }

    /// "Choose a file…": an image of the contract's types, as the upload.
    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = M.types
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "An image for \(project.name): PNG, SVG, JPEG, ICO, ICNS or WebP."
        panel.prompt = "Use"
        Task {
            guard await panel.begin() == .OK, let url = panel.url else { return }
            await model.take(.file(url))
        }
    }

    // MARK: Found in the project

    /// The grid of the found icons in its groups, in a box of a line; a quiet line while it has none.
    private func found(_ icon: BNProjectIcon) -> some View {
        let shown = Self.shown(icon)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: M.titleSpacing) {
                Text("Found in the project")
                    .foregroundStyle(Color(tokens.text))
                    .text(tokens, M.titleFont, .medium)
                if model.loading { AgentLoadsSpinner(tokens: tokens, size: M.spinner) }
            }
            if let empty = emptyLine {
                Text(empty)
                    .foregroundStyle(Color(tokens.soft))
                    .text(tokens, SettingsMetrics.descriptionFont)
                    .padding(.top, M.emptyTop)
            }
            ForEach(Array(model.groups.enumerated()), id: \.offset) { _, entry in
                Text(entry.group.rawValue)
                    .foregroundStyle(Color(tokens.soft))
                    .text(tokens, M.groupFont, .medium)
                    .padding(.top, M.groupTop)
                    .padding(.bottom, M.groupBottom)
                    .accessibilityAddTraits(.isHeader)
                grid(entry.icons, shown: shown, byItself: icon.pick.isEmpty)
            }
        }
        .padding(M.boxPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .innerRing(tokens.lineShade, radius: M.boxRadius)
    }

    /// What the box says while it has no image.
    private var emptyLine: String? {
        guard model.groups.isEmpty else { return nil }
        if !isEnabled, !model.listed { return "Read when its machine is connected." }
        if model.loading { return "Reading its files…" }
        return model.listed ? "No favicon, app icon or logo in its files." : nil
    }

    /// The cells of a group, `columns` across.
    private func grid(_ icons: [BNFoundIcon], shown: String?, byItself: Bool) -> some View {
        let rows = stride(from: 0, to: icons.count, by: M.columns).map { Array(icons[$0..<min($0 + M.columns, icons.count)]) }
        let loading = ProjectFace.letter(of: project.name)
        return VStack(alignment: .leading, spacing: M.rowSpacing) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: M.columnSpacing) {
                    ForEach(row, id: \.path) { found in
                        ProjectIconCell(
                            icon: found, face: model.drawn[found.path].map(ProjectFace.image) ?? loading,
                            undrawable: model.undrawable.contains(found.path), shown: found.path == shown,
                            byItself: byItself && found.path == shown, tokens: tokens
                        ) {
                            Task { await model.pick(found) }
                        }
                    }
                }
            }
        }
    }

    /// The path of the found icon whose image the project shows now; nil for an upload, the letter, or none.
    private static func shown(_ icon: BNProjectIcon) -> String? {
        guard icon.pick != "letter", !icon.image.isEmpty, !icon.source.isEmpty, icon.source != "upload" else { return nil }
        return icon.source
    }
}

/// A cell of the grid: the image at 40 points on a tile (the project's letter tile while its file is read, a mark
/// when it does not draw), its path cut in the middle, and its caption in the soft text. The image shown now has the
/// accent's ring, and "By itself" when the engine chose it.
private struct ProjectIconCell: View {
    let icon: BNFoundIcon
    let face: ProjectFace
    let undrawable: Bool
    let shown: Bool
    let byItself: Bool
    let tokens: StyleTokens
    let action: () -> Void

    @State private var hovered = false

    private typealias M = ProjectIconMetrics

    var body: some View {
        let caption = ProjectIconBlockModel.caption(of: icon)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                tile
                Text(icon.path)
                    .font(tokens.mono(M.pathFont))
                    .foregroundStyle(Color(tokens.text))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.top, M.pathTop)
                    .padding(.horizontal, M.textInset)
                Text(caption)
                    .font(tokens.ui(M.captionFont))
                    .foregroundStyle(Color(tokens.soft))
                    .lineLimit(1)
                    .padding(.top, M.captionTop)
                    .padding(.horizontal, M.textInset)
            }
            .frame(width: M.cellWidth, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(AgentsAsDrawn())
        .onHover { hovered = $0 }
        .help(undrawable ? "\(icon.path): \(ProjectIconBlockModel.cannotDraw)" : icon.path)
        .accessibilityLabel(icon.path)
        .accessibilityValue(byItself ? "\(caption), by itself" : caption)
        .accessibilityAddTraits(shown ? .isSelected : [])
    }

    private var tile: some View {
        ZStack {
            RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius).fill(hovered ? tokens.pressShade : tokens.tintShade)
            if undrawable {
                Image(systemName: "questionmark.square.dashed")
                    .font(tokens.ui(M.mark, .light))
                    .foregroundStyle(Color(tokens.soft))
            } else {
                Image(nsImage: ProjectIconRender.image(of: face, side: M.image))
                    .frame(width: M.image, height: M.image)
            }
        }
        .frame(width: M.cellWidth, height: M.tileHeight)
        .innerRing(
            shown ? Color(tokens.accent) : tokens.lineShade, width: shown ? SettingsMetrics.cardOutlineOn : SettingsMetrics.cardOutline,
            radius: SettingsMetrics.cardRadius
        )
        .overlay(alignment: .top) {
            if byItself {
                Text("By itself")
                    .font(tokens.ui(M.markFont, .semibold))
                    .foregroundStyle(Color(tokens.sheet))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, M.markPadding)
                    .frame(height: M.markHeight)
                    .background(Capsule().fill(Color(tokens.accent)))
                    .offset(y: -M.markHeight / 2)
            }
        }
    }
}

/// What an image dropped or pasted on the block is: a file of one of the contract's types, or the bytes of a picture.
enum ProjectIconDrop: Sendable, Equatable {
    case file(URL)
    case bytes(Data)

    /// The image on `pasteboard`: its first file when it is of the contract's types, else its PNG, else its TIFF.
    /// nil: none (a file of another type, or no picture).
    @MainActor static func of(_ pasteboard: NSPasteboard) -> ProjectIconDrop? {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], let url = urls.first {
            let type = UTType(filenameExtension: url.pathExtension)
            return ProjectIconMetrics.types.contains { type?.conforms(to: $0) == true } ? .file(url) : nil
        }
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pasteboard.data(forType: type) { return .bytes(data) }
        }
        return nil
    }
}

/// The ground of the block, under its controls: it takes an image dragged onto the block, and ⌘V while it has the
/// keyboard, which a click on the block gives it.
private struct ProjectIconGround: NSViewRepresentable {
    @Binding var focused: Bool
    @Binding var targeted: Bool
    let isEnabled: Bool
    let take: @MainActor (ProjectIconDrop) -> Void

    func makeNSView(context: Context) -> ProjectIconGroundView {
        let view = ProjectIconGroundView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: ProjectIconGroundView, context: Context) {
        view.isEnabled = isEnabled
        view.onFocus = { focused = $0 }
        view.onTarget = { targeted = $0 }
        view.onTake = take
    }
}

private final class ProjectIconGroundView: NSView {
    var isEnabled = true
    var onFocus: (@MainActor (Bool) -> Void)?
    var onTarget: (@MainActor (Bool) -> Void)?
    var onTake: (@MainActor (ProjectIconDrop) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ProjectIconGroundView is made in code")
    }

    override var acceptsFirstResponder: Bool { isEnabled }

    override func mouseDown(with event: NSEvent) {
        if isEnabled { window?.makeFirstResponder(self) }
    }

    override func becomeFirstResponder() -> Bool {
        onFocus?(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        onFocus?(false)
        return true
    }

    /// ⌘V: the image on the pasteboard, else a beep.
    @objc func paste(_ sender: Any?) {
        guard isEnabled, let drop = ProjectIconDrop.of(NSPasteboard.general) else { return NSSound.beep() }
        onTake?(drop)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard isEnabled, ProjectIconDrop.of(sender.draggingPasteboard) != nil else { return [] }
        onTarget?(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onTarget?(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTarget?(false)
        guard isEnabled, let drop = ProjectIconDrop.of(sender.draggingPasteboard) else { return false }
        onTake?(drop)
        return true
    }
}

/// The numbers of the block.
private enum ProjectIconMetrics {
    /// The face now, and the room between it and the Sidebar's rows beside it.
    static let face: CGFloat = 48
    static let previewSpacing: CGFloat = 16
    /// A row of the Sidebar on the light and on the dark window: this wide, this far apart.
    static let chipWidth: CGFloat = 160
    static let chipSpacing: CGFloat = 6
    static let chipRadius: CGFloat = 8
    /// The buttons under the line, and the hint under them.
    static let buttonsTop: CGFloat = 10
    static let hintFont: CGFloat = 12
    static let hintTop: CGFloat = 8
    /// "Found in the project": its box, its title, the line it shows while it has no image, a group's heading.
    static let boxPadding: CGFloat = 16
    static let boxRadius: CGFloat = 12
    static let titleFont: CGFloat = 12.5
    static let titleSpacing: CGFloat = 8
    static let spinner: CGFloat = 11
    static let emptyTop: CGFloat = 6
    static let groupFont: CGFloat = 12
    static let groupTop: CGFloat = 16
    /// Room for "By itself", which stands half above its tile.
    static let groupBottom: CGFloat = 12
    /// The grid: cells of one width, `columns` across.
    static let columns = 5
    static let cellWidth: CGFloat = 116
    static let columnSpacing: CGFloat = 15
    static let rowSpacing: CGFloat = 20
    static let tileHeight: CGFloat = 68
    static let image: CGFloat = 40
    /// The mark of a file that does not draw.
    static let mark: CGFloat = 22
    static let pathFont: CGFloat = 11.5
    static let pathTop: CGFloat = 8
    static let captionFont: CGFloat = 11.5
    static let captionTop: CGFloat = 2
    static let textInset: CGFloat = 2
    /// "By itself": a pill of the accent on the top edge of its tile.
    static let markFont: CGFloat = 10
    static let markHeight: CGFloat = 16
    static let markPadding: CGFloat = 7
    static let problemTop: CGFloat = 10
    /// The files "Choose a file…" offers, and a drop or a paste takes: the contract's image types.
    static let types: [UTType] = [.png, .svg, .jpeg, .ico, .icns, .webP]
}
