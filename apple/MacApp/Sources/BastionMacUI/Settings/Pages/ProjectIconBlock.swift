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

    weak var ground: NSView?
    @Published private(set) var saving = false
    // Drop and file picks can still be preparing an image before the write.
    @Published private var preparations = 0
    var pickerAvailable: Bool { !loading && !saving && preparations == 0 }
    @Published private(set) var receipt: ProjectSymbol.Receipt?
    @Published private(set) var symbolVisit = UUID()

    func endSymbolVisit() {
        receipt = nil
        symbolVisit = UUID()
    }

    func reconcileSymbol(_ icon: BNProjectIcon) {
        if let receipt, !receipt.matches(icon) { self.receipt = nil }
    }

    private func live(_ target: ProjectSymbolTarget, visit: UUID) -> BNProject? {
        guard symbolVisit == visit, let ground, !ground.isHiddenOrHasHiddenAncestor,
              let window = ground.window, window.attachedSheet == nil,
              let settings = (window.windowController as? SettingsWindowController)?.model,
              ProjectSymbolTarget(ref, in: settings) == target,
              let work = settings.app?.work, !work.isSaving(ref) else { return nil }
        return work.settingsHost(of: ref)?.project
    }

    func pickSymbol(_ symbol: ProjectSymbol, in project: BNProject, target: ProjectSymbolTarget, generation: Int, visit: UUID) {
        guard pickerAvailable, live(target, visit: visit) == project,
              receipt?.matches(project.icon) != false else { return }
        saving = true
        Task {
            defer { saving = false }
            guard let image = symbol.image() else { problem = Self.cannotDraw; return }
            guard await target.mac.connection.chatActionGeneration == generation, live(target, visit: visit) == project else { return }
            let pick = ProjectSymbol.Receipt(target: target, symbol: symbol, image: image)
            let answer = await set(pick: "upload", source: "upload", image: image, looked: false)
            guard await target.mac.connection.chatActionGeneration == generation,
                  let current = live(target, visit: visit), current == project || pick.matches(current.icon) else { return }
            guard case .success(.project(let saved)) = answer, saved.projectID == ref.projectID,
                  saved.createdMs == target.created, pick.matches(saved.icon)
            else { return fail(answer, command: "set_project_icon", expecting: "matching project icon") }
            // The stream and reply can arrive in either order. The picker only
            // marks this choice while the live project shows these exact bytes.
            receipt = pick
            problem = nil
        }
    }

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
        preparations += 1
        defer { preparations -= 1 }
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
        preparations += 1
        defer { preparations -= 1 }
        problem = nil
        guard let image = await image(of: icon.path) else {
            if undrawable.contains(icon.path) { problem = Self.cannotDraw }
            return
        }
        await send(pick: icon.path, source: icon.path, image: image)
    }

    /// "Choose a file…", a drop or a paste: draws the bytes and sends them as the upload.
    func upload(_ data: Data) async {
        preparations += 1
        defer { preparations -= 1 }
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
        preparations += 1
        defer { preparations -= 1 }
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
        guard !saving else { return }
        saving = true
        defer { saving = false }
        let answer = await set(pick: pick, source: source, image: image, looked: looked)
        guard case .success(.project) = answer else { return fail(answer, command: "set_project_icon", expecting: "project") }
        receipt = nil
        problem = nil
    }

    private func set(pick: String, source: String, image: Data, looked: Bool) async -> Result<BNCommandResult.OneOf_Result, CommandFailure> {
        var set = BNSetProjectIcon()
        set.projectID = ref.projectID
        set.pick = pick
        set.source = source
        set.image = image
        set.looked = looked
        return await run(.setProjectIcon(set), ref.hostID)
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
    let target: ProjectSymbolTarget?
    @StateObject private var model: ProjectIconBlockModel

    init(ref: ProjectSettingsRef, project: BNProject, connected: Bool, tokens: StyleTokens, run: @escaping ProjectIconMaker.Run,
         target: ProjectSymbolTarget? = nil) {
        self.project = project
        self.connected = connected
        self.tokens = tokens
        self.target = target
        _model = StateObject(wrappedValue: ProjectIconBlockModel(ref: ref, run: run))
    }

    var body: some View {
        ProjectIconBlock(model: model, project: project, tokens: tokens, target: target)
            .disabled(!connected || model.saving)
            .task(id: connected) {
                if connected { await model.load() }
            }
    }
}

/// Unified, compact Icon section for the project shown: the live face, micro light/dark Sidebar swatches, actions,
/// and the dense type-grouped found icons in a single card. Accepts drag-and-drop and ⌘V paste anywhere on the card.
struct ProjectIconBlock: View {
    @ObservedObject var model: ProjectIconBlockModel
    /// The project now, as the host sent it last.
    let project: BNProject
    let tokens: StyleTokens
    var target: ProjectSymbolTarget?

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
                .padding(.horizontal, M.cardPadX)
                .padding(.vertical, M.cardPadY)
            ProjectSymbolPicker(model: model, project: project, target: target, tokens: tokens)
                .padding(.horizontal, M.cardPadX)
                .padding(.bottom, M.cardPadY)
            Rectangle()
                .fill(tokens.lineShade)
                .frame(height: SettingsMetrics.line)
            found(icon)
                .padding(.horizontal, M.cardPadX)
                .padding(.vertical, M.cardPadY)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(tokens.tintShade))
        .innerRing(
            focused || targeted ? Color(tokens.accent) : tokens.lineShade,
            width: focused || targeted ? SettingsMetrics.cardOutlineOn : SettingsMetrics.cardOutline,
            radius: M.cardRadius
        )
        .background {
            ProjectIconGround(model: model, focused: $focused, targeted: $targeted, isEnabled: isEnabled) { drop in
                Task { await model.take(drop) }
            }
        }
        .padding(.vertical, M.outerPadY)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Icon")
    }

    // MARK: Top strip (live icon, status, light/dark swatches, compact actions)

    private func now(_ icon: BNProjectIcon) -> some View {
        let face = ProjectFace.of(project) ?? ProjectFace.letter(of: project.name)
        let identity = HStack(alignment: .center, spacing: M.faceGap) {
            Image(nsImage: ProjectIconRender.image(of: face, side: M.face))
                .frame(width: M.face, height: M.face)
                .accessibilityLabel("The icon now")
            VStack(alignment: .leading, spacing: M.statusGap) {
                HStack(spacing: M.titleRowGap) {
                    Text("Icon")
                        .font(tokens.ui(M.titleFont, .medium))
                        .foregroundStyle(Color(tokens.text))
                    HStack(spacing: M.swatchGap) {
                        ForEach(Array(windows.enumerated()), id: \.offset) { _, window in
                            swatch(face, ground: window.ground)
                                .accessibilityLabel(window.label)
                        }
                    }
                    if model.loading { AgentLoadsSpinner(tokens: tokens, size: M.spinner) }
                }
                line(icon)
                    .foregroundStyle(Color(tokens.soft))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .font(tokens.ui(M.statusFont))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        let actions = HStack(spacing: M.buttonGap) {
            ProjectIconActionButton(title: "Upload…", symbol: "arrow.up.circle", isEnabled: isEnabled, tokens: tokens, action: choose)
            ProjectIconActionButton(
                title: "Letter", symbol: "textformat", isEnabled: isEnabled && icon.pick != "letter", tokens: tokens
            ) {
                Task { await model.useLetter() }
            }
            ProjectIconActionButton(
                title: "Rescan", symbol: "arrow.clockwise", isEnabled: isEnabled && !model.loading, tokens: tokens
            ) {
                Task { await model.lookAgain(icon) }
            }
            if !icon.pick.isEmpty {
                ProjectIconActionButton(title: "Reset", symbol: nil, quiet: true, isEnabled: isEnabled, tokens: tokens) {
                    Task { await model.reset() }
                }
            }
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: M.headerSpacing) {
                identity
                actions.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: M.groupRowGap) {
                identity
                actions
            }
        }
    }

    /// The line, a path in the code font.
    private func line(_ icon: BNProjectIcon) -> Text {
        let line = ProjectIconBlockModel.line(of: icon)
        let path = icon.pick.isEmpty ? icon.source : icon.pick
        guard !["", "upload", "letter"].contains(path), line.hasSuffix(path) else { return Text(line) }
        return Text(line.dropLast(path.count)) + Text(path).font(tokens.mono(M.statusFont))
    }

    /// Light and dark Sidebar swatch backgrounds derived from the theme's own panel and text colors.
    private var windows: [(ground: RGB, label: String)] {
        let (light, dark) = AgentsMetrics.isLight(tokens) ? (tokens.frame, tokens.text) : (tokens.text, tokens.frame)
        return [(light, "In the Sidebar of a light window"), (dark, "In the Sidebar of a dark window")]
    }

    private func swatch(_ face: ProjectFace, ground: RGB) -> some View {
        Image(nsImage: ProjectIconRender.image(of: face, side: M.swatchIcon))
            .frame(width: M.swatchSide, height: M.swatchSide)
            .background(RoundedRectangle(cornerRadius: M.swatchRadius).fill(Color(ground)))
            .innerRing(tokens.lineShade, radius: M.swatchRadius)
    }

    /// "Upload…": an image of the contract's types, as the upload.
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

    // MARK: Bottom half (compact type-grouped found icons inside the same card)

    private func found(_ icon: BNProjectIcon) -> some View {
        let shown = Self.shown(icon)
        let loadingFace = ProjectFace.letter(of: project.name)
        return VStack(alignment: .leading, spacing: M.groupRowGap) {
            if let empty = emptyLine {
                Text(empty)
                    .font(tokens.ui(M.statusFont))
                    .foregroundStyle(Color(tokens.soft))
            } else {
                ForEach(Array(model.groups.enumerated()), id: \.offset) { _, entry in
                    HStack(alignment: .top, spacing: M.groupLabelGap) {
                        Text(entry.group.rawValue)
                            .font(tokens.ui(M.groupFont, .medium))
                            .foregroundStyle(Color(tokens.soft))
                            .frame(width: M.groupLabelWidth, alignment: .leading)
                            .padding(.top, M.groupLabelTop)
                            .accessibilityAddTraits(.isHeader)
                        ProjectIconFlow(spacingX: M.pillGap, spacingY: M.pillGap) {
                            ForEach(entry.icons, id: \.path) { found in
                                ProjectIconPill(
                                    icon: found,
                                    face: model.drawn[found.path].map(ProjectFace.image) ?? loadingFace,
                                    undrawable: model.undrawable.contains(found.path),
                                    shown: found.path == shown,
                                    byItself: icon.pick.isEmpty && found.path == shown,
                                    tokens: tokens
                                ) {
                                    Task { await model.pick(found) }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if !model.groups.isEmpty {
                    Text("Click any icon to apply, or drop or paste (⌘V) here.")
                        .font(tokens.ui(M.hintFont))
                        .foregroundStyle(Color(tokens.faint))
                        .padding(.top, M.hintTop)
                }
            }
            if let problem = model.problem {
                Text(problem)
                    .foregroundStyle(AgentsMetrics.red(tokens))
                    .fixedSize(horizontal: false, vertical: true)
                    .font(tokens.ui(M.statusFont))
                    .padding(.top, M.problemTop)
            }
        }
    }

    /// What the lower half says while it has no image.
    private var emptyLine: String? {
        guard model.groups.isEmpty else { return nil }
        if !isEnabled, !model.listed { return "Read when its machine is connected." }
        if model.loading { return "Reading its files…" }
        return model.listed ? "No favicon, app icon or logo found. Drop or paste (⌘V) an image to upload one." : nil
    }

    /// The path of the found icon whose image the project shows now; nil for an upload, the letter, or none.
    private static func shown(_ icon: BNProjectIcon) -> String? {
        guard icon.pick != "letter", !icon.image.isEmpty, !icon.source.isEmpty, icon.source != "upload" else { return nil }
        return icon.source
    }
}

/// Compact inline action button inside the Icon card header.
private struct ProjectIconActionButton: View {
    let title: String
    let symbol: String?
    var quiet = false
    let isEnabled: Bool
    let tokens: StyleTokens
    let action: () -> Void

    @State private var hovered = false

    private typealias M = ProjectIconMetrics

    var body: some View {
        Button(action: action) {
            HStack(spacing: M.buttonIconGap) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(tokens.ui(M.buttonIconFont, .medium))
                }
                Text(title)
                    .font(tokens.ui(M.buttonFont, .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(Color(quiet ? tokens.soft : tokens.text))
            .padding(.horizontal, M.buttonPadX)
            .frame(height: M.buttonHeight)
            .background(
                RoundedRectangle(cornerRadius: M.buttonRadius)
                    .fill(quiet ? (hovered ? tokens.pressShade : .clear) : (hovered ? tokens.pressShade : tokens.tintShade))
            )
            .innerRing(quiet ? .clear : tokens.lineShade, radius: M.buttonRadius)
            .contentShape(Rectangle())
        }
        .buttonStyle(AgentsAsDrawn())
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : SettingsMetrics.offAlpha)
        .onHover { hovered = $0 }
    }
}

/// One compact 28-point pill for a found icon: 18pt image (or dashed mark when undrawable), basename, compact size
/// or "Template", and an "Auto" tag when picked by itself.
private struct ProjectIconPill: View {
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
        let name = URL(fileURLWithPath: icon.path).lastPathComponent
        let sizeText = icon.width > 0 && icon.height > 0
            ? (icon.width == icon.height ? "\(icon.width)" : "\(icon.width)×\(icon.height)")
            : ""
        Button(action: action) {
            HStack(spacing: M.pillInnerGap) {
                if undrawable {
                    Image(systemName: "questionmark.square.dashed")
                        .font(tokens.ui(M.pillMark, .regular))
                        .foregroundStyle(Color(tokens.soft))
                        .frame(width: M.pillIcon, height: M.pillIcon)
                } else {
                    Image(nsImage: ProjectIconRender.image(of: face, side: M.pillIcon))
                        .frame(width: M.pillIcon, height: M.pillIcon)
                }
                Text(name)
                    .font(tokens.mono(M.pillNameFont))
                    .foregroundStyle(Color(tokens.text))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: M.pillNameMaxWidth, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
                if icon.stock {
                    Text("Template")
                        .font(tokens.ui(M.tagFont, .medium))
                        .foregroundStyle(Color(tokens.soft))
                        .padding(.horizontal, M.tagPadX)
                        .frame(height: M.tagHeight)
                        .background(RoundedRectangle(cornerRadius: M.tagRadius).fill(tokens.pressShade))
                } else if !sizeText.isEmpty {
                    Text(sizeText)
                        .font(tokens.ui(M.pillSizeFont))
                        .foregroundStyle(Color(tokens.faint))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                if byItself {
                    Text("Auto")
                        .font(tokens.ui(M.tagFont, .semibold))
                        .foregroundStyle(Color(tokens.sheet))
                        .padding(.horizontal, M.autoPadX)
                        .frame(height: M.tagHeight)
                        .background(Capsule().fill(Color(tokens.accent)))
                }
            }
            .padding(.horizontal, M.pillPadX)
            .frame(height: M.pillHeight)
            .background(
                RoundedRectangle(cornerRadius: M.pillRadius)
                    .fill(shown ? Color(tokens.accent).opacity(M.activeTintAlpha) : hovered ? tokens.pressShade : Color(tokens.sheet))
            )
            .innerRing(
                shown ? Color(tokens.accent) : tokens.lineShade,
                width: shown ? SettingsMetrics.cardOutlineOn : SettingsMetrics.cardOutline,
                radius: M.pillRadius
            )
            .opacity(undrawable ? M.undrawableAlpha : (icon.stock && !shown ? M.stockAlpha : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(AgentsAsDrawn())
        .onHover { hovered = $0 }
        .help(undrawable ? "\(icon.path) (\(caption)) — \(ProjectIconBlockModel.cannotDraw)" : "\(icon.path) (\(caption))")
        .accessibilityLabel(icon.path)
        .accessibilityValue(byItself ? "\(caption), by itself" : caption)
        .accessibilityAddTraits(shown ? .isSelected : [])
    }
}

/// Simple wrapping row layout for the dense icon pills of each type group.
struct ProjectIconFlow: Layout {
    let spacingX: CGFloat
    let spacingY: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacingY
                rowHeight = 0
            }
            usedWidth = max(usedWidth, x + size.width)
            x += size.width + spacingX
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxWidth, usedWidth), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacingY
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacingX
            rowHeight = max(rowHeight, size.height)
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
    let model: ProjectIconBlockModel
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
        model.ground = view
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

/// The numbers of the unified compact Icon card.
enum ProjectIconMetrics {
    static let outerPadY: CGFloat = 8
    static let cardRadius: CGFloat = 10
    static let cardPadX: CGFloat = 12
    static let cardPadY: CGFloat = 10
    static let headerSpacing: CGFloat = 12
    static let face: CGFloat = 32
    static let faceGap: CGFloat = 10
    static let statusGap: CGFloat = 2
    static let titleRowGap: CGFloat = 8
    static let titleFont: CGFloat = 13
    static let statusFont: CGFloat = 11.5
    static let spinner: CGFloat = 11
    /// Micro light & dark sidebar swatches beside the title.
    static let swatchSide: CGFloat = 20
    static let swatchIcon: CGFloat = 14
    static let swatchRadius: CGFloat = 5
    static let swatchGap: CGFloat = 4
    /// Compact inline header buttons.
    static let buttonGap: CGFloat = 6
    static let buttonHeight: CGFloat = 24
    static let buttonRadius: CGFloat = 6
    static let buttonPadX: CGFloat = 8
    static let buttonIconGap: CGFloat = 4
    static let buttonIconFont: CGFloat = 11
    static let buttonFont: CGFloat = 11.5
    /// Dense type-grouped found icons.
    static let groupRowGap: CGFloat = 8
    static let groupLabelGap: CGFloat = 10
    static let groupLabelWidth: CGFloat = 56
    static let groupLabelTop: CGFloat = 5
    static let groupFont: CGFloat = 11
    static let pillGap: CGFloat = 6
    static let pillHeight: CGFloat = 28
    static let pillRadius: CGFloat = 7
    static let pillPadX: CGFloat = 6
    static let pillInnerGap: CGFloat = 6
    static let pillIcon: CGFloat = 18
    static let pillMark: CGFloat = 15
    static let pillNameFont: CGFloat = 11
    static let pillNameMaxWidth: CGFloat = 130
    static let pillSizeFont: CGFloat = 10.5
    static let tagFont: CGFloat = 9.5
    static let tagHeight: CGFloat = 14
    static let tagPadX: CGFloat = 4
    static let tagRadius: CGFloat = 4
    static let autoPadX: CGFloat = 6
    static let activeTintAlpha: Double = 0.14
    static let undrawableAlpha: Double = 0.60
    static let stockAlpha: Double = 0.72
    static let hintFont: CGFloat = 10.5
    static let hintTop: CGFloat = 2
    static let problemTop: CGFloat = 6
    /// The files "Upload…" offers, and a drop or a paste takes: the contract's image types.
    static let types: [UTType] = [.png, .svg, .jpeg, .ico, .icns, .webP]
}
