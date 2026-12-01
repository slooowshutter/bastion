import CoreGraphics
import SwiftUI

// Card A1802. The colors of a post that no theme changes, because they are
// X's or the picture's own: X's blue (its check of a verified account, its
// play button), the black behind a video and the shade on a picture, the
// white of a mark or a word drawn on a picture, an author's color when X gave
// no photo. And the colors the fixture's pictures are drawn in, which are
// pictures, not the app.

enum DashboardXMetrics {
    /// X's blue, #1D9BF0.
    static let blue = Color(red: 29 / 255, green: 155 / 255, blue: 240 / 255)
    /// A word or a mark drawn on a picture or a video.
    static let onPicture = Color.white
    /// Behind a video, as X letterboxes one; at an opacity, the shade under a word on a picture.
    static let video = Color.black

    /// An author's color, from their username, under their initials.
    static func monogram(hue: Double) -> Color {
        Color(hue: hue, saturation: 0.32, brightness: 0.52)
    }

    /// A color of the fixture's pictures, from its hex.
    static func picture(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}
