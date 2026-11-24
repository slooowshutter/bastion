import SwiftUI

// Card A1501 (CONTRACTS-15.md 4.4). The photos and the link on the screen of
// one idea: one large photo when there is one, else a row that scrolls
// sideways; under them the link, with its site, its path in grey and an
// arrow.

private typealias C = PhoneTheme.Color
private typealias P = PhoneTheme.IdeaPhotos
private typealias E = PhoneTheme.Editor

extension PhoneTheme {
    /// Card A1501: the photos and the link of an idea.
    enum IdeaPhotos {
        static let top: CGFloat = 18
        static let linkTop: CGFloat = 12
        /// One photo: as wide as the text, at most this high.
        static let singleMaxHeight: CGFloat = 440
        static let radius: CGFloat = 14
        /// Several photos: a row this high.
        static let rowHeight: CGFloat = 232
        static let gap: CGFloat = 8
        /// The row fades out over this much at its right while it holds more.
        static let fade: CGFloat = 28
        static let arrow: CGFloat = 13
    }
}

/// The photos of an idea. A tap opens one full screen.
struct IdeaPhotos: View {
    var photos: [IdeaPhotoTile]
    var open: @MainActor @Sendable (_ index: Int) -> Void
    var load: @MainActor @Sendable (_ photoID: String) async -> Void

    @State private var rowWidth: CGFloat = 0
    @State private var contentWidth: CGFloat = 0

    var body: some View {
        if photos.count == 1, let photo = photos.first {
            single(photo)
        } else {
            row
        }
    }

    /// One photo, fitted to the width of the text and `singleMaxHeight`.
    private func single(_ photo: IdeaPhotoTile) -> some View {
        GeometryReader { space in
            let size = Self.fitted(photo, width: space.size.width, maxHeight: P.singleMaxHeight)
            button(photo, index: 0, size: size)
        }
        .frame(height: Self.fitted(photo, width: rowWidth > 0 ? rowWidth : 370, maxHeight: P.singleMaxHeight).height)
        .background(GeometryReader { space in Color.clear.onAppear { rowWidth = space.size.width } })
    }

    private var row: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: P.gap) {
                ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                    button(photo, index: index, size: CGSize(width: (P.rowHeight * photo.aspect).rounded(), height: P.rowHeight))
                }
            }
            .background(
                GeometryReader { space in
                    Color.clear
                        .onAppear { contentWidth = space.size.width }
                        .onChange(of: space.size.width) { contentWidth = space.size.width }
                })
        }
        .frame(height: P.rowHeight)
        .background(
            GeometryReader { space in
                Color.clear
                    .onAppear { rowWidth = space.size.width }
                    .onChange(of: space.size.width) { rowWidth = space.size.width }
            })
        // More photos than the width: the last points fade into the page.
        .overlay(alignment: .trailing) {
            if contentWidth > rowWidth + 0.5 {
                LinearGradient(colors: [C.bg.opacity(0), C.bg], startPoint: .leading, endPoint: .trailing)
                    .frame(width: P.fade)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("idea.photos")
    }

    private func button(_ photo: IdeaPhotoTile, index: Int, size: CGSize) -> some View {
        Button { open(index) } label: {
            RoundedRectangle(cornerRadius: P.radius, style: .continuous)
                .fill(C.raised)
                .frame(width: size.width, height: size.height)
                .overlay {
                    if let picture = photo.picture {
                        picture.swiftUI
                            .resizable()
                            .scaledToFill()
                            .frame(width: size.width, height: size.height)
                    } else if photo.failed {
                        Image(systemName: "photo")
                            .phoneFont(22)
                            .foregroundStyle(C.faint)
                    } else {
                        ProgressView().controlSize(.small).tint(C.mute)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: P.radius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: P.radius, style: .continuous)
                        .strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
        }
        .buttonStyle(PhonePlainStyle())
        .task(id: photo.id) {
            if photo.picture == nil { await load(photo.id) }
        }
        .accessibilityLabel(photos.count > 1 ? "Photo \(index + 1) of \(photos.count)" : "Photo")
        .accessibilityHint("Opens the photo full screen")
        .accessibilityIdentifier("idea.photo.\(index)")
    }

    /// The size of `photo` in `width`, no higher than `maxHeight`.
    static func fitted(_ photo: IdeaPhotoTile, width: CGFloat, maxHeight: CGFloat) -> CGSize {
        let height = min(maxHeight, (width / photo.aspect).rounded())
        return CGSize(width: min(width, (height * photo.aspect).rounded()), height: height)
    }
}

/// The link of an idea: the mark, the site and the path, and an arrow. A
/// tap opens it (Safari, or the app of the site, as iOS chooses).
struct IdeaLinkCard: View {
    var link: IdeaLinkValues

    var body: some View {
        HStack(spacing: E.linkGap) {
            IdeaLinkMark()
            IdeaLinkText(link: link)
            Spacer(minLength: 0)
            if link.opens != nil {
                Image(systemName: "arrow.up.right")
                    .phoneFont(P.arrow, .semibold)
                    .foregroundStyle(C.mute)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, E.linkInside)
        .padding(.vertical, E.linkInside)
        .background(RoundedRectangle(cornerRadius: E.linkRadius, style: .continuous).fill(C.raised))
        .overlay(
            RoundedRectangle(cornerRadius: E.linkRadius, style: .continuous)
                .strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
        .contentShape(RoundedRectangle(cornerRadius: E.linkRadius, style: .continuous))
    }
}
