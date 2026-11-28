import SwiftUI

// Card A1501 (CONTRACTS-15.md 4.1). The photos of the editor: a row of
// square thumbnails, the first photo first, each with a cross, then the
// "Add photo" tile while the idea can take more. It sits at the bottom of the
// editor, over the keyboard, so it is always in reach.

private typealias C = PhoneTheme.Color
private typealias E = PhoneTheme.Editor

/// What the "Add photo" tile offers (4.1).
enum IdeaPhotoSource: String, CaseIterable, Sendable {
    case library, screenshots, camera

    var title: String {
        switch self {
        case .library: "Photo Library"
        case .screenshots: "Screenshots"
        case .camera: "Take Photo"
        }
    }

    var symbol: String {
        switch self {
        case .library: "photo.on.rectangle"
        case .screenshots: "camera.viewfinder"
        case .camera: "camera"
        }
    }
}

/// The row of photos at the bottom of the editor.
struct IdeaPhotoRow: View {
    var photos: [IdeaPhotoTile]
    var adding: Int
    var canAdd: Bool
    var error: String?
    /// The sources that this phone has (no camera in the Simulator).
    var sources: [IdeaPhotoSource] = IdeaPhotoSource.allCases
    var add: @MainActor (IdeaPhotoSource) -> Void = { _ in }
    var open: @MainActor (_ index: Int) -> Void = { _ in }
    var remove: @MainActor (_ photoID: String) -> Void = { _ in }
    var load: @MainActor (_ photoID: String) async -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: E.errorGap) {
            if let error {
                Label {
                    Text(verbatim: error)
                } icon: {
                    Image(systemName: "exclamationmark.circle.fill")
                }
                .phoneFont(E.errorSize, .medium)
                .foregroundStyle(C.del)
                .padding(.horizontal, PhoneTheme.Metric.side)
                .accessibilityIdentifier("editor.photoError")
            }
            if photos.isEmpty, adding == 0 {
                HStack(spacing: E.tileGap + 4) {
                    addTile
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Add photos")
                            .phoneFont(E.hintTitleSize, .medium)
                            .foregroundStyle(C.body)
                        Text("From your library, your screenshots or the camera.")
                            .phoneFont(E.hintSize)
                            .foregroundStyle(C.mute)
                            .lineLimit(2)
                    }
                    .accessibilityHidden(true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, PhoneTheme.Metric.side)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: E.tileGap) {
                            ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                                tile(photo, index: index)
                            }
                            ForEach(0..<adding, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: E.tileRadius, style: .continuous)
                                    .fill(C.raised)
                                    .frame(width: E.tile, height: E.tile)
                                    .overlay { ProgressView().controlSize(.small).tint(C.soft) }
                                    .accessibilityLabel("Adding a photo")
                            }
                            if canAdd {
                                addTile.id("add")
                            }
                        }
                        .padding(.horizontal, PhoneTheme.Metric.side)
                    }
                    .onChange(of: photos.count + adding) { _, _ in
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("add", anchor: .trailing) }
                    }
                }
            }
        }
        .padding(.top, E.trayTop)
        .padding(.bottom, E.trayBottom)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(C.surface)
        .overlay(alignment: .top) { PhoneHairline() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor.photos")
    }

    private func tile(_ photo: IdeaPhotoTile, index: Int) -> some View {
        Button { open(index) } label: {
            IdeaPhotoSquare(tile: photo, side: E.tile, radius: E.tileRadius)
        }
        .buttonStyle(PhonePlainStyle())
        .overlay(alignment: .topTrailing) {
            Button { remove(photo.id) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: E.removeIcon, weight: .bold))
                    .foregroundStyle(C.text)
                    .frame(width: E.removeSize, height: E.removeSize)
                    .background(Circle().fill(C.bg.opacity(0.72)))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: PhoneTheme.Metric.hairline))
                    .tapTarget(width: E.removeSize, height: E.removeSize)
            }
            .buttonStyle(PhonePlainStyle())
            .padding(E.removeIn)
            .accessibilityLabel("Remove photo \(index + 1)")
            .accessibilityIdentifier("editor.photo.\(index).remove")
        }
        .task(id: photo.id) {
            if photo.picture == nil { await load(photo.id) }
        }
        .accessibilityLabel("Photo \(index + 1) of \(photos.count)")
        .accessibilityHint("Opens the photo")
        .accessibilityIdentifier("editor.photo.\(index)")
    }

    private var addTile: some View {
        Menu {
            ForEach(sources, id: \.self) { source in
                Button { add(source) } label: { Label(source.title, systemImage: source.symbol) }
                    .accessibilityIdentifier("editor.add.\(source.rawValue)")
            }
        } label: {
            VStack(spacing: E.addGap) {
                Image(systemName: "plus")
                    .font(.system(size: E.addIcon, weight: .semibold))
                Text("Add photo")
                    .font(.system(size: E.addLabel, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(C.soft)
            .frame(width: E.tile, height: E.tile)
            .background(RoundedRectangle(cornerRadius: E.tileRadius, style: .continuous).fill(C.raised))
            .overlay(
                RoundedRectangle(cornerRadius: E.tileRadius, style: .continuous)
                    .strokeBorder(C.lineStrong, style: StrokeStyle(lineWidth: PhoneTheme.Metric.hairline, dash: [4, 3])))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(PhonePlainStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Add photo")
        .accessibilityIdentifier("editor.addPhoto")
    }
}

/// One photo cut to a square, with its place while it loads.
struct IdeaPhotoSquare: View {
    var tile: IdeaPhotoTile
    var side: CGFloat
    var radius: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(C.raised)
            .frame(width: side, height: side)
            .overlay {
                if let picture = tile.picture {
                    picture.swiftUI
                        .resizable()
                        .scaledToFill()
                        .frame(width: side, height: side)
                } else if tile.failed {
                    Image(systemName: "photo")
                        .font(.system(size: side * 0.3))
                        .foregroundStyle(C.faint)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
    }
}
