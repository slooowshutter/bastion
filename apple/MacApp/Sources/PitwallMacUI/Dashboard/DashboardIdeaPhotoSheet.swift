import PitwallKit
import SwiftUI

// Card A1503. A photo of an idea, large, in a sheet over the window
// (CONTRACTS-15.md 6): as large as the window lets it be, never past its own
// pixels, under a bar with the idea's title and the photo's place. Esc closes
// it; with more than one photo, ← and → go through them. The photo is drawn
// whole from the bytes the page keeps when it comes in sight, its thumbnail
// standing in for that moment; nothing is read from the host again.

/// The photo that a click opened, by its place in the idea.
struct DashboardIdeaPhotoPick: Identifiable, Equatable {
    let index: Int
    var id: Int { index }
}

struct DashboardIdeaPhotoSheet: View {
    @ObservedObject var ideas: DashboardIdeas
    let look: DashboardLook
    /// The idea's title, on one line.
    let title: String
    /// The idea's photos as its host lists them, with their sizes.
    let photos: [PWIdeaPhoto]
    /// Each photo by its idea's host and its ID, in the same order.
    let keys: [DashboardRowKey]
    /// The page's size.
    let room: CGSize
    @State private var index: Int
    /// The photo in sight, whole, once drawn.
    @State private var large: (key: DashboardRowKey, image: CGImage)?
    @Environment(\.dismiss) private var dismiss

    init(ideas: DashboardIdeas, look: DashboardLook, title: String, photos: [PWIdeaPhoto], keys: [DashboardRowKey], room: CGSize, index: Int) {
        self.ideas = ideas
        self.look = look
        self.title = title
        self.photos = photos
        self.keys = keys
        self.room = room
        _index = State(initialValue: index)
    }

    /// The sheet is never narrower than its bar needs.
    static let minWidth: CGFloat = 440

    /// The size of a photo of `pixels` in a page of `room`: as large as the page lets it be (80 points to spare at
    /// each side, the bar's height and more above and under), never larger than its pixels, never smaller than a
    /// small sheet.
    nonisolated static func box(pixels: CGSize, room: CGSize) -> CGSize {
        let most = CGSize(width: max(320, room.width - 160), height: max(240, room.height - 168))
        let width = max(1, pixels.width)
        let height = max(1, pixels.height)
        let scale = min(1, most.width / width, most.height / height)
        return CGSize(width: (width * scale).rounded(), height: (height * scale).rounded())
    }

    var body: some View {
        let place = min(max(0, index), max(0, keys.count - 1))
        let key = keys.indices.contains(place) ? keys[place] : nil
        let state = key.flatMap { ideas.photos[$0] }
        let photo = photos.indices.contains(place) ? photos[place] : nil
        let box = Self.box(pixels: pixels(photo, state), room: room)
        VStack(spacing: 0) {
            bar(place: place, photo: photo)
            picture(key: key, state: state)
                .frame(width: box.width, height: box.height)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(look.hairline, lineWidth: 0.5))
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
        }
        .frame(width: max(box.width + 32, Self.minWidth))
        .background(DashboardLook.mix(look.tokens.raised, 0.16, look.tokens.sheet))
        .onAppear { draw(key, state) }
        .onChange(of: key) { _, key in draw(key, state) }
        .onChange(of: state) { _, state in draw(key, state) }
        .accessibilityIdentifier(DashboardIdeasID.photoSheet)
    }

    // MARK: The bar

    private func bar(place: Int, photo: PWIdeaPhoto?) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(look.ui(13, .medium)).foregroundStyle(look.strong).lineLimit(1).truncationMode(.tail)
                Text(DashboardIdeasWords.photoPlace(place, of: keys.count, photo)).font(look.ui(12)).monospacedDigit().foregroundStyle(look.soft)
            }
            Spacer(minLength: 12)
            if keys.count > 1 {
                HStack(spacing: 4) {
                    PhotoSheetButton(
                        look: look, glyph: "chevron.left", help: "Previous photo (←)", shortcut: KeyboardShortcut(.leftArrow, modifiers: []), isOn: place > 0
                    ) { index = place - 1 }
                    PhotoSheetButton(
                        look: look, glyph: "chevron.right", help: "Next photo (→)", shortcut: KeyboardShortcut(.rightArrow, modifiers: []),
                        isOn: place < keys.count - 1
                    ) { index = place + 1 }
                }
            }
            PhotoSheetButton(look: look, title: "Close", help: "Close (Esc)", shortcut: .cancelAction, isOn: true) { dismiss() }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: The photo

    @ViewBuilder
    private func picture(key: DashboardRowKey?, state: DashboardIdeaPhotoState?) -> some View {
        ZStack {
            Rectangle().fill(look.wash)
            if let large, large.key == key {
                Image(decorative: large.image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else if case .shown(let image)? = state {
                Image(decorative: image.thumbnail, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else if case .failed(let why)? = state {
                VStack(spacing: 8) {
                    Image(systemName: "photo").font(.system(size: 22, weight: .regular)).foregroundStyle(look.faint)
                    Text(DashboardIdeasWords.couldNotLoad).font(look.ui(13, .medium)).foregroundStyle(look.body)
                    Text(PairSheetModel.shown(why)).font(look.ui(12)).foregroundStyle(look.soft).multilineTextAlignment(.center).frame(maxWidth: 280)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    /// The photo's size in pixels: as its host lists it, else its thumbnail's shape, else a square.
    private func pixels(_ photo: PWIdeaPhoto?, _ state: DashboardIdeaPhotoState?) -> CGSize {
        if let photo, photo.width > 0, photo.height > 0 { return CGSize(width: Int(photo.width), height: Int(photo.height)) }
        if case .shown(let image)? = state { return CGSize(width: image.thumbnail.width, height: image.thumbnail.height) }
        return CGSize(width: 800, height: 800)
    }

    /// Draws the photo in sight whole, once its bytes are there.
    private func draw(_ key: DashboardRowKey?, _ state: DashboardIdeaPhotoState?) {
        guard let key, large?.key != key, case .shown(let image)? = state, let whole = image.large else { return }
        large = (key, whole)
    }
}

/// A button of the sheet's bar: a word or a mark on a wash, the theme's tint under the pointer, its key; dimmed and
/// still while it cannot act.
private struct PhotoSheetButton: View {
    let look: DashboardLook
    var glyph: String?
    var title: String?
    let help: String
    let shortcut: KeyboardShortcut
    let isOn: Bool
    let action: () -> Void
    @State private var hovering = false

    init(
        look: DashboardLook, glyph: String? = nil, title: String? = nil, help: String, shortcut: KeyboardShortcut, isOn: Bool,
        action: @escaping () -> Void
    ) {
        self.look = look
        self.glyph = glyph
        self.title = title
        self.help = help
        self.shortcut = shortcut
        self.isOn = isOn
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Group {
                if let glyph {
                    Image(systemName: glyph).font(.system(size: 11, weight: .semibold)).frame(width: 26)
                } else if let title {
                    Text(title).font(look.ui(12.5, .medium)).padding(.horizontal, 10)
                }
            }
            .foregroundStyle(isOn ? look.strong : look.faint)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering && isOn ? look.tint : look.wash))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(shortcut)
        .disabled(!isOn)
        .onHover { hovering = $0 }
        .help(help)
    }
}
