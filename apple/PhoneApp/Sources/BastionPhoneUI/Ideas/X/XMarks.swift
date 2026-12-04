import SwiftUI

// Card A1803 (CONTRACTS-18.md 6.2, 7). The marks of a post as X draws them,
// in the Graphite look: X's logo, its blue check, the round photo of an
// author with the X mark at its corner, and the bulb of an idea beside it.

private typealias C = PhoneTheme.Color
private typealias X = PhoneTheme.X

extension PhoneTheme {
    /// Card A1803: the posts of X, the filter of the list, Build it and Asks,
    /// on the scale of the Ideas tab.
    enum X {
        /// X's own blue: the check of a verified account.
        static let blue = SwiftUI.Color(hex: 0x1d9bf0)
        /// Links, `@names` and `#tags` in a post: the theme's blue.
        static let link = PhoneTheme.Color.blue
        // The filter.
        static let filterTop: CGFloat = 16
        static let chipHeight: CGFloat = 30
        static let chipSide: CGFloat = 13
        static let chipSize: CGFloat = 13.5
        static let chipGap: CGFloat = 6
        static let chipIcon: CGFloat = 11
        static let lineTop: CGFloat = 10
        static let lineSize: CGFloat = 12.5
        static let lineMark: CGFloat = 10
        // A row of the list.
        static let avatar: CGFloat = 40
        static let avatarGap: CGFloat = 12
        static let badge: CGFloat = 17
        static let badgeLogo: CGFloat = 8
        static let badgeRing: CGFloat = 2
        static let bulbIcon: CGFloat = 16
        static let rowVertical: CGFloat = 12
        static let nameSize: CGFloat = 15
        static let textSize: CGFloat = 15
        static let textLine: CGFloat = 20
        static let textLines = 3
        static let check: CGFloat = 14
        static let checkGap: CGFloat = 3
        static let lineGap: CGFloat = 2
        static let thumb: CGFloat = 60
        static let thumbRadius: CGFloat = 10
        static let thumbGap: CGFloat = 12
        static let playSmall: CGFloat = 22
        static let footSize: CGFloat = 12.5
        static let footTop: CGFloat = 6
        // The screen of a post.
        static let headAvatar: CGFloat = 44
        static let headNameSize: CGFloat = 16.5
        static let headHandleSize: CGFloat = 14.5
        static let headCheck: CGFloat = 16
        static let headLogo: CGFloat = 17
        static let postTop: CGFloat = 12
        static let postTextTop: CGFloat = 14
        static let postTextSize: CGFloat = 17
        static let postTextLine: CGFloat = 24
        static let mediaTop: CGFloat = 14
        static let mediaRadius: CGFloat = 16
        static let mediaGap: CGFloat = 2
        static let singleMaxHeight: CGFloat = 480
        static let play: CGFloat = 56
        static let playIcon: CGFloat = 20
        static let tagSize: CGFloat = 12
        static let tagSide: CGFloat = 6
        static let tagHeight: CGFloat = 20
        static let tagInset: CGFloat = 10
        static let quoteTop: CGFloat = 14
        static let quoteInside: CGFloat = 12
        static let quoteAvatar: CGFloat = 20
        static let quoteGap: CGFloat = 6
        static let quoteTextSize: CGFloat = 15
        static let quoteTextLine: CGFloat = 20
        static let dateTop: CGFloat = 16
        static let dateSize: CGFloat = 14
        static let statsTop: CGFloat = 14
        static let statsVertical: CGFloat = 13
        static let statsSize: CGFloat = 14
        static let statsGap: CGFloat = 16
        static let foldersTop: CGFloat = 16
        static let folderHeight: CGFloat = 28
        static let folderSize: CGFloat = 13
        static let savedTop: CGFloat = 12
        static let barGap: CGFloat = 10
        static let barIcon: CGFloat = 15
        // The note after a Build it.
        static let bannerHeight: CGFloat = 48
        static let bannerRadius: CGFloat = 14
        static let bannerSize: CGFloat = 14.5
        static let bannerBottom: CGFloat = 10
        // Asks.
        static let askBadge: CGFloat = 32
        static let askIcon: CGFloat = 13
        static let stateDot: CGFloat = 7
        static let stateGap: CGFloat = 6
        // Card A1805: the owner's marks. The menus of the filter, under its chips.
        static let filterGap: CGFloat = 8
        /// The dot of a post not read, in the gutter of its card (`cardInside`).
        static let unreadDot: CGFloat = 8
        static let unreadChipDot: CGFloat = 7
        // The category of a row.
        static let labelHeight: CGFloat = 19
        static let labelSize: CGFloat = 11.5
        static let labelIcon: CGFloat = 8.5
        static let labelSide: CGFloat = 7
        static let labelGap: CGFloat = 4
        static let footGap: CGFloat = 8
        // A swipe on a row.
        static let swipeButton: CGFloat = 78
        /// The part of the row past which a swipe from the leading edge is full.
        static let swipeFull: CGFloat = 0.55
        /// How much of a move past the trailing button shows.
        static let swipeGive: CGFloat = 0.25
        /// Seconds of a flick's speed added to where the face lifts.
        static let swipeFlick: CGFloat = 0.12
        static let swipeStart: CGFloat = 12
        /// The move that tells a swipe from a scroll.
        static let swipeDecide: CGFloat = 6
        static let swipeIcon: CGFloat = 17
        static let swipeSize: CGFloat = 12.5
        static let swipeLabelGap: CGFloat = 5
    }
}

/// X's logo, from its brand mark (24 by 24): the thin stroke, and the thick
/// one drawn as two lines with a gap between them.
struct XLogo: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        let dx = rect.midX - 12 * scale
        let dy = rect.midY - 12 * scale
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: dx + x * scale, y: dy + y * scale) }
        var path = Path()
        path.addLines([
            point(18.244, 2.25), point(21.552, 2.25), point(14.325, 10.51), point(22.827, 21.75), point(16.17, 21.75),
            point(10.956, 14.933), point(4.99, 21.75), point(1.68, 21.75), point(9.41, 12.915), point(1.254, 2.25),
            point(8.08, 2.25), point(12.793, 8.481),
        ])
        path.closeSubpath()
        path.addLines([point(17.083, 19.77), point(18.916, 19.77), point(7.084, 4.126), point(5.117, 4.126)])
        path.closeSubpath()
        return path
    }
}

extension XLogo {
    /// The logo filled, its gap open.
    func mark(_ color: SwiftUI.Color) -> some View {
        fill(color, style: FillStyle(eoFill: true))
    }
}

/// The check of a verified account, in X's blue.
struct XVerified: View {
    var size: CGFloat

    var body: some View {
        Image(systemName: "checkmark.seal.fill")
            .symbolRenderingMode(.palette)
            .foregroundStyle(SwiftUI.Color.white, X.blue)
            .phoneFont(size)
            .accessibilityLabel("Verified account")
    }
}

/// The round photo of an author, with the first letter of the name while it
/// loads or when it cannot be loaded. `marked`: X's mark at the corner, the
/// badge of a post in the list.
struct XAvatar: View {
    var tile: IdeaPhotoTile?
    var name: String
    var size: CGFloat
    var marked = false
    /// The color around the mark: the surface the avatar sits on.
    var ring = PhoneTheme.Color.surface
    var load: @MainActor @Sendable (_ id: String) async -> Void = { _ in }

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let side = size * min(PhoneTheme.factor(setting), 1.3)
        Circle()
            .fill(C.raised)
            .overlay {
                if let picture = tile?.picture {
                    picture.swiftUI
                        .resizable()
                        .scaledToFill()
                } else {
                    Text(verbatim: name.first.map { String($0).uppercased() } ?? "")
                        .font(.system(size: side * 0.42, weight: .semibold))
                        .foregroundStyle(C.soft)
                }
            }
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
            .frame(width: side, height: side)
            .overlay(alignment: .bottomTrailing) {
                if marked { XBadge(ring: ring).offset(x: X.badgeRing + 1, y: X.badgeRing + 1) }
            }
            .task(id: tile?.id) {
                if let tile, tile.picture == nil, !tile.failed { await load(tile.id) }
            }
            .accessibilityHidden(true)
    }
}

/// X's mark in a black disc with a ring: the badge of a post.
struct XBadge: View {
    var ring: SwiftUI.Color

    var body: some View {
        Circle()
            .fill(SwiftUI.Color.black)
            .overlay(XLogo().mark(.white).frame(width: X.badgeLogo, height: X.badgeLogo))
            .frame(width: X.badge, height: X.badge)
            .padding(X.badgeRing)
            .background(Circle().fill(ring))
    }
}

/// The badge of an idea in the list: a bulb in the place of an author's photo.
struct IdeaBadge: View {
    var size: CGFloat = X.avatar

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let side = size * min(PhoneTheme.factor(setting), 1.3)
        Circle()
            .fill(C.raised)
            .overlay(
                Image(systemName: "lightbulb.fill")
                    .phoneFont(size * X.bulbIcon / X.avatar)
                    .foregroundStyle(C.accent))
            .overlay(Circle().strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}
