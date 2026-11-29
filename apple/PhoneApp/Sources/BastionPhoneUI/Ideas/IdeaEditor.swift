import PhotosUI
import SwiftUI

#if os(iOS)
import UIKit
#endif

// Card A1501 (CONTRACTS-15.md 4.1). One editor for a new idea and for one
// that the host keeps: the title in the size of the screen of an idea, the
// body under it, the link, and the photos in a row over the keyboard. It
// opens as a sheet at full height. Save closes it at once: the save never
// fails (CONTRACTS-10.md 5.2).

private typealias C = PhoneTheme.Color
private typealias I = PhoneTheme.Ideas
private typealias N = PhoneTheme.NewWorkspace
private typealias E = PhoneTheme.Editor

extension PhoneTheme {
    /// Card A1501: the editor of an idea, its photos, the photo viewer and
    /// the screenshot card, on the scale of the Ideas tab.
    enum Editor {
        static let headSize: CGFloat = 17
        static let buttonSize: CGFloat = 16
        static let titleTop: CGFloat = 10
        static let countSize: CGFloat = 12
        static let countTop: CGFloat = 4
        static let bodyTop: CGFloat = 16
        static let bodyMinHeight: CGFloat = 120
        // The link.
        static let linkTop: CGFloat = 16
        static let linkRadius: CGFloat = 14
        static let linkInside: CGFloat = 12
        static let linkBox: CGFloat = 36
        static let linkBoxRadius: CGFloat = 10
        static let linkIcon: CGFloat = 15
        static let linkGap: CGFloat = 12
        static let linkSiteSize: CGFloat = 15
        static let linkPathSize: CGFloat = 13
        static let linkLineGap: CGFloat = 2
        // The line of a voice idea.
        static let noteTop: CGFloat = 26
        static let noteSize: CGFloat = 13
        static let bottom: CGFloat = 24
        // The row of photos.
        static let trayTop: CGFloat = 12
        static let trayBottom: CGFloat = 10
        static let tile: CGFloat = 72
        static let tileRadius: CGFloat = 12
        static let tileGap: CGFloat = 10
        static let removeSize: CGFloat = 22
        static let removeIcon: CGFloat = 9
        /// How far the cross sits in from the corner of its tile.
        static let removeIn: CGFloat = 5
        static let addIcon: CGFloat = 18
        static let addLabel: CGFloat = 11
        static let addGap: CGFloat = 5
        static let hintTitleSize: CGFloat = 15
        static let hintSize: CGFloat = 13
        static let errorSize: CGFloat = 13
        static let errorGap: CGFloat = 10
        // The list: the first photo of a row, and the button beside the field.
        static let thumb: CGFloat = 44
        static let thumbRadius: CGFloat = 9
        static let thumbGap: CGFloat = 12
        static let composeIcon: CGFloat = 17
    }
}

/// The two fields of the editor.
enum IdeaEditorField: Hashable, Sendable {
    case title, body
}

struct IdeaEditor: View {
    let model: IdeaEditorModel
    /// Save: the idea goes to `IdeasStore.save`.
    var save: @MainActor (PhoneIdea) -> Void = { _ in }
    /// The editor closes, saved or not.
    var close: @MainActor () -> Void = {}
    /// The photos of the cache at full size, for the viewer, and their load.
    var fullTile: @MainActor (PhoneIdeaPhoto) -> IdeaPhotoTile = { IdeaPhotoTile(id: $0.photoID, width: $0.width, height: $0.height) }
    var loadPhoto: @MainActor (_ photoID: String, _ size: PhotoSize) async -> Void = { _, _ in }

    @FocusState private var focus: IdeaEditorField?
    @State private var asking = false
    @State private var picking: IdeaPhotoSource?
    @State private var picked: [PhotosPickerItem] = []
    @State private var viewing: Int?
    @State private var moved = false
    @Environment(\.phoneStillPicture) private var still

    var body: some View {
        let values = model.values
        VStack(spacing: 0) {
            head(values)
                .overlay(alignment: .bottom) { PhoneHairline().opacity(moved ? 1 : 0) }
            ScrollViewReader { proxy in
                ScrollView {
                    fields(values)
                        .background(
                            GeometryReader { geometry in
                                Color.clear.preference(key: EditorOffsetKey.self, value: geometry.frame(in: .named(Self.space)).minY)
                            }
                        )
                }
                .coordinateSpace(name: Self.space)
                .onPreferenceChange(EditorOffsetKey.self) { moved = $0 < -PhoneTheme.Metric.moved }
                .scrollDismissesKeyboard(.interactively)
                // Text added at the end of the body stays in sight above the keyboard.
                .onChange(of: model.body) { old, new in
                    guard focus == .body, new.hasPrefix(old), new.count > old.count else { return }
                    proxy.scrollTo(Self.bodyEnd, anchor: .bottom)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                IdeaPhotoRow(
                    photos: values.photos, adding: values.adding, canAdd: values.canAddPhoto, error: values.photoError,
                    sources: Self.sources, add: { picking = $0 }, open: { viewing = $0 }, remove: { model.remove($0) },
                    load: { await loadPhoto($0, .thumb) })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.surface.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .presentationBackground(C.surface)
        .presentationCornerRadius(N.radius)
        // A change is not lost to a swipe: Cancel asks first.
        .interactiveDismissDisabled(values.hasChanges)
        .confirmationDialog("Discard changes?", isPresented: $asking, titleVisibility: .visible) {
            Button("Discard", role: .destructive) {
                model.discard()
                close()
            }
            .accessibilityIdentifier("editor.discard")
            Button("Keep editing", role: .cancel) {}
                .accessibilityIdentifier("editor.keepEditing")
        }
        .photosPicker(
            isPresented: Binding(get: { picking == .library || picking == .screenshots }, set: { if !$0 { picking = nil } }),
            selection: $picked, maxSelectionCount: max(1, values.photosLeft), selectionBehavior: .ordered,
            matching: picking == .screenshots ? .screenshots : .images, preferredItemEncoding: .current)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            let loads: [@Sendable () async throws -> Data] = items.map { item in
                {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw IdeaPhotoError.unreadable }
                    return data
                }
            }
            Task { await model.add(loads) }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: Binding(get: { picking == .camera }, set: { if !$0 { picking = nil } })) {
            IdeaCamera(
                taken: { image in
                    picking = nil
                    // The JPEG of a 48 MP photo takes a while: off the main actor, with its tile spinning.
                    Task {
                        await model.add([{ try await Task.detached(priority: .userInitiated) { try IdeaCamera.jpeg(image) }.value }])
                    }
                },
                canceled: { picking = nil }
            )
            .ignoresSafeArea()
        }
        .fullScreenCover(isPresented: Binding(get: { viewing != nil }, set: { if !$0 { viewing = nil } })) {
            viewer
        }
        #endif
        .task {
            // A focus set while the sheet still slides in is lost on iOS:
            // the keyboard comes with the end of its animation. A still
            // picture has no keyboard.
            guard values.focusTitle, !still else { return }
            do {
                try await Task.sleep(for: .milliseconds(350))
            } catch {
                return  // The editor closed first: no keyboard to bring.
            }
            focus = .title
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.editor")
    }

    private static let space = "editor.fields"
    private static let bodyEnd = "editor.bodyEnd"

    /// The camera is offered where the phone has one.
    private static var sources: [IdeaPhotoSource] {
        #if os(iOS)
        UIImagePickerController.isSourceTypeAvailable(.camera) ? IdeaPhotoSource.allCases : [.library, .screenshots]
        #else
        IdeaPhotoSource.allCases
        #endif
    }

    // MARK: Head

    private func head(_ values: IdeaEditorValues) -> some View {
        ZStack {
            Text(values.heading)
                .phoneFont(E.headSize, .semibold)
                .foregroundStyle(C.text)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("editor.heading")
            HStack(spacing: 0) {
                Button {
                    if values.hasChanges { asking = true } else { close() }
                } label: {
                    Text("Cancel")
                        .phoneFont(E.buttonSize)
                        .foregroundStyle(C.soft)
                        .frame(minHeight: PhoneTheme.Metric.tap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityIdentifier("editor.cancel")
                Spacer(minLength: N.gap)
                Button {
                    guard let idea = model.saved(now: Date()) else { return }
                    save(idea)
                    close()
                } label: {
                    Text("Save")
                        .phoneFont(E.buttonSize, .semibold)
                        .foregroundStyle(values.canSave ? C.text : C.faint)
                        .frame(minHeight: PhoneTheme.Metric.tap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .disabled(!values.canSave)
                .accessibilityIdentifier("editor.save")
            }
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, N.headTop)
        .frame(minHeight: N.headHeight)
    }

    // MARK: Fields

    private func fields(_ values: IdeaEditorValues) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                if model.title.isEmpty {
                    Text("Title")
                        .phoneFont(I.titleSize, .semibold, lineHeight: I.titleLine)
                        .foregroundStyle(C.placeholder)
                        .accessibilityHidden(true)
                }
                TextField("", text: Binding(get: { model.title }, set: { if model.setTitle($0) { focus = .body } }), axis: .vertical)
                    .textFieldStyle(.plain)
                    .phoneFont(I.titleSize, .semibold, lineHeight: I.titleLine)
                    .foregroundStyle(C.text)
                    .tint(C.text)
                    .focused($focus, equals: .title)
                    .submitLabel(.next)
                    .accessibilityLabel("Title")
                    .accessibilityIdentifier("editor.title")
            }
            .padding(.top, E.titleTop)
            if let count = values.titleCount {
                Text(count)
                    .phoneFont(E.countSize, .medium)
                    .monospacedDigit()
                    .foregroundStyle(values.titleFull ? C.amber : C.mute)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, E.countTop)
                    .accessibilityLabel("\(count) of the title used")
                    .accessibilityIdentifier("editor.titleCount")
            }
            ZStack(alignment: .topLeading) {
                if model.body.isEmpty {
                    Text("Add details")
                        .phoneFont(I.bodySize, lineHeight: I.bodyLine)
                        .foregroundStyle(C.placeholder)
                        .accessibilityHidden(true)
                }
                TextField("", text: Binding(get: { model.body }, set: { model.body = $0 }), axis: .vertical)
                    .textFieldStyle(.plain)
                    .phoneFont(I.bodySize, lineHeight: I.bodyLine)
                    .foregroundStyle(C.body)
                    .tint(C.text)
                    .focused($focus, equals: .body)
                    .accessibilityLabel("Details")
                    .accessibilityIdentifier("editor.body")
            }
            .padding(.top, E.bodyTop)
            Color.clear.frame(height: 1).id(Self.bodyEnd)
            if let link = values.link {
                IdeaLinkRow(link: link, remove: { model.removeLink() })
                    .padding(.top, E.linkTop)
            }
            if let note = values.voiceNote {
                HStack(alignment: .firstTextBaseline, spacing: I.metaGap) {
                    Image(systemName: "waveform")
                        .accessibilityHidden(true)
                    Text(note)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .phoneFont(E.noteSize)
                .foregroundStyle(C.mute)
                .padding(.top, E.noteTop)
                .accessibilityIdentifier("editor.voiceNote")
            }
            // A tap in the room under the text puts the keyboard in the body.
            Color.clear
                .frame(maxWidth: .infinity, minHeight: E.bodyMinHeight)
                .contentShape(Rectangle())
                .onTapGesture { focus = .body }
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.bottom, E.bottom)
    }

    // MARK: The viewer of the editor's photos

    @ViewBuilder private var viewer: some View {
        let tiles = model.photos.map { photo in
            var tile = fullTile(photo)
            if tile.picture == nil, let small = model.values.photos.first(where: { $0.id == photo.photoID })?.picture {
                tile.picture = small
            }
            return tile
        }
        IdeaPhotoViewer(
            values: IdeaPhotoViewerValues(photos: tiles, start: viewing ?? 0),
            close: { viewing = nil }, load: { await loadPhoto($0, .full) })
    }
}

/// The link of an idea in the editor: the site, the path in grey, and a
/// cross that removes it.
struct IdeaLinkRow: View {
    var link: IdeaLinkValues
    var remove: @MainActor () -> Void

    var body: some View {
        HStack(spacing: E.linkGap) {
            IdeaLinkMark()
            IdeaLinkText(link: link)
            Spacer(minLength: 0)
            Button { remove() } label: {
                Image(systemName: "xmark")
                    .phoneFont(E.linkIcon - 2, .semibold)
                    .foregroundStyle(C.mute)
                    .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel("Remove the link")
            .accessibilityIdentifier("editor.removeLink")
        }
        .padding(.leading, E.linkInside)
        .padding(.vertical, E.linkInside - 2)
        .background(RoundedRectangle(cornerRadius: E.linkRadius, style: .continuous).fill(C.raised))
        .overlay(
            RoundedRectangle(cornerRadius: E.linkRadius, style: .continuous)
                .strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor.link")
    }
}

/// The square with the mark of a link.
struct IdeaLinkMark: View {
    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let side = E.linkBox * min(PhoneTheme.factor(setting), 1.3)
        Image(systemName: "link")
            .phoneFont(E.linkIcon, .semibold)
            .foregroundStyle(C.soft)
            .frame(width: side, height: side)
            .background(RoundedRectangle(cornerRadius: E.linkBoxRadius, style: .continuous).fill(C.hover))
            .accessibilityHidden(true)
    }
}

/// The site, then the path in grey, each on one line.
struct IdeaLinkText: View {
    var link: IdeaLinkValues

    var body: some View {
        VStack(alignment: .leading, spacing: E.linkLineGap) {
            // A link that does not open is plain grey text.
            Text(verbatim: link.site)
                .phoneFont(E.linkSiteSize, link.opens == nil ? .regular : .medium)
                .foregroundStyle(link.opens == nil ? C.mute : C.text)
                .lineLimit(1)
                .truncationMode(.middle)
            if !link.path.isEmpty {
                Text(verbatim: link.path)
                    .phoneFont(E.linkPathSize)
                    .foregroundStyle(C.mute)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(link.path.isEmpty ? link.site : "\(link.site)\(link.path)")
    }
}

private struct EditorOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

#if os(iOS)
/// The camera (4.1, "Take Photo"): `UIImagePickerController`. Its photo
/// becomes a JPEG with its orientation, which the encoder applies.
struct IdeaCamera: UIViewControllerRepresentable {
    var taken: @MainActor (UIImage) -> Void
    var canceled: @MainActor () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// The photo as a JPEG, off the main actor.
    nonisolated static func jpeg(_ image: UIImage) throws -> Data {
        guard let data = image.jpegData(compressionQuality: 0.95) else { throw IdeaPhotoError.unreadable }
        return data
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: IdeaCamera

        init(_ parent: IdeaCamera) {
            self.parent = parent
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard let image = info[.originalImage] as? UIImage else {
                ideasLog.error("the camera gave no photo")
                parent.canceled()
                return
            }
            parent.taken(image)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.canceled()
        }
    }
}
#endif
