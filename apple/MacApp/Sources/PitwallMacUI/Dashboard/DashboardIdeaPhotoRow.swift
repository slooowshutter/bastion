import PitwallKit
import SwiftUI

// Card A1503. The photos of the idea in front (CONTRACTS-15.md 6): square
// thumbnails under its title, the first photo first, going on to a second
// row past the width of the column, so every photo stays in sight. Each shows
// once its bytes came (`read_idea_photo`, kept by `DashboardIdeas`); until
// then a quiet square that turns. One that could not be read stays a grey
// square that says so, with why under the pointer: it is not asked for again
// until Refresh. A click opens the photo large in its sheet.

enum DashboardIdeaPhotoMetrics {
    static let side: CGFloat = 120
    static let gap: CGFloat = 8
    static let radius: CGFloat = 8
}

/// The photos of the idea in front, in their order.
struct DashboardIdeaPhotoRow: View {
    let look: DashboardLook
    /// Each photo by its idea's host and its ID.
    let keys: [DashboardRowKey]
    let states: [DashboardRowKey: DashboardIdeaPhotoState]
    /// Opens the photo at this place.
    let open: (Int) -> Void

    var body: some View {
        DashboardFlow(spacing: DashboardIdeaPhotoMetrics.gap, lineSpacing: DashboardIdeaPhotoMetrics.gap) {
            ForEach(Array(keys.enumerated()), id: \.offset) { index, key in
                DashboardIdeaPhotoTile(look: look, state: states[key], index: index, count: keys.count) { open(index) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(DashboardIdeasID.photos)
    }
}

/// One thumbnail: the photo, cut to a square; while it is read, a square that turns; when it failed, a grey square
/// that says so.
private struct DashboardIdeaPhotoTile: View {
    let look: DashboardLook
    let state: DashboardIdeaPhotoState?
    let index: Int
    let count: Int
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        let side = DashboardIdeaPhotoMetrics.side
        let shape = RoundedRectangle(cornerRadius: DashboardIdeaPhotoMetrics.radius, style: .continuous)
        let image: DashboardIdeaPhotoImage? = if case .shown(let image)? = state { image } else { nil }
        Button {
            if image != nil { open() }
        } label: {
            ZStack {
                shape.fill(look.wash)
                if let image {
                    Image(decorative: image.thumbnail, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: side, height: side)
                        .clipped()
                    if hovering { shape.fill(Color.white.opacity(0.06)) }
                } else if case .failed? = state {
                    VStack(spacing: 7) {
                        Image(systemName: "photo").font(.system(size: 17, weight: .regular)).foregroundStyle(look.faint)
                        Text(DashboardIdeasWords.couldNotLoad).font(look.ui(11.5)).foregroundStyle(look.soft)
                    }
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: side, height: side)
            .clipShape(shape)
            .overlay(shape.strokeBorder(hovering && image != nil ? look.hairlineStrong : look.hairline, lineWidth: 0.5))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(DashboardIdeasWords.photoPlace(index, of: count, nil))
        .accessibilityValue(image == nil ? (state == .reading || state == nil ? "Reading" : DashboardIdeasWords.couldNotLoad) : "")
        .accessibilityIdentifier(DashboardIdeasID.photo(index))
    }

    private var help: String {
        switch state {
        case .shown?: "Open this photo large"
        case .failed(let why)?: "This photo could not be read: \(PairSheetModel.shown(why)). Refresh tries again."
        case .reading?, nil: "Reading this photo…"
        }
    }
}
