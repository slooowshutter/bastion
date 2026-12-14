import BastionKit
import SwiftUI

/// The accent ring from lightUp in testing-ui/app/shared/show-link.tsx.
/// A row can remount while scrolling. Keep the start with the visit so
/// reappearing never restarts its animation.
struct ShowLinkRing {
    let moves: Bool
    let start = ContinuousClock.now
    var duration: Duration { moves ? .milliseconds(3400) : .milliseconds(2400) }

    struct Light: Equatable {
        let edge: Double
        let wash: Double
    }

    private static let off = Light(edge: 0, wash: 0)
    private static let high = Light(edge: 1, wash: 0.10)
    private static let low = Light(edge: 0.45, wash: 0.04)
    private static let frames = [off, high, low, high, low, high, off]

    func light(after elapsed: Duration) -> Light {
        guard elapsed >= .zero, elapsed < duration else { return Self.off }
        guard moves else { return Light(edge: 1, wash: 0.08) }
        let frames = Self.frames
        let phase = Double(frames.count - 1) * (elapsed / duration)
        let index = min(Int(phase), frames.count - 2)
        let a = frames[index], b = frames[index + 1]
        let t = phase - Double(index)
        let weight = t * t * (3 - 2 * t)
        return Light(edge: a.edge + weight * (b.edge - a.edge), wash: a.wash + weight * (b.wash - a.wash))
    }

    @MainActor func background(accent: RGB, around: Bool = false) -> some View {
        TimelineView(.animation(paused: !moves)) { _ in
            let level = light(after: start.duration(to: .now))
            let shape = RoundedRectangle(cornerRadius: SettingsMetrics.flashRadius)
            shape.fill(Color(accent, alpha: level.wash))
                .overlay(shape.strokeBorder(Color(accent, alpha: level.edge), lineWidth: 2))
        }
        .padding(around ? -8 : 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
