import CoreGraphics
import Foundation
import Observation
import BastionKit

#if os(iOS)
import UIKit
#endif

// Card A1501 (CONTRACTS-15.md 4.6). A screenshot taken in Bastion: the app
// draws its own window at once (no permission asked, and it is what the
// owner saw), and the card offers New idea, Add to an idea or Share. Not
// while the editor or the photo viewer is open, or while a talk runs. The
// card hides by itself after `Limits.screenshotCardShown`, unless touched.

/// One screenshot that the card offers.
struct Screenshot: Equatable, Sendable, Identifiable {
    /// Each screenshot is a new one: a second takes the place of the first.
    let id: Int
    var picture: PhotoPicture
}

@MainActor
@Observable
final class ScreenshotWatch {
    /// The screenshot of the card on screen, or nil.
    private(set) var shown: Screenshot?
    /// The owner touched the card: it stays until he closes it.
    private(set) var touched = false

    /// True while no card may show: the editor or the viewer is open, or a
    /// talk runs. The root sets it.
    @ObservationIgnored var blocked: @MainActor () -> Bool = { false }
    /// How long the card waits before it hides; a test gives its own.
    @ObservationIgnored private let wait: @Sendable (TimeInterval) async throws -> Void
    @ObservationIgnored private var count = 0
    @ObservationIgnored private var hiding: Task<Void, Never>?

    init(wait: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.wait = wait
    }

    /// A screenshot was taken and `picture` is the window as it was: the
    /// card shows it, in place of one on screen, unless it is blocked.
    func taken(_ picture: PhotoPicture) {
        guard !blocked() else { return }
        count += 1
        shown = Screenshot(id: count, picture: picture)
        touched = false
        hiding?.cancel()
        let shot = count
        hiding = Task { [weak self, wait] in
            do {
                try await wait(Limits.screenshotCardShown)
            } catch {
                return
            }
            guard let self, self.shown?.id == shot, !self.touched else { return }
            self.shown = nil
        }
    }

    /// The owner touched the card: it no longer hides by itself.
    func touch() {
        guard shown != nil else { return }
        touched = true
        hiding?.cancel()
    }

    /// The cross, or a choice was made: the card goes.
    func close() {
        hiding?.cancel()
        shown = nil
        touched = false
    }

    #if os(iOS)
    /// Follows `UIApplication.userDidTakeScreenshotNotification` until the
    /// task ends. iOS sends it only while the app is in front.
    func watch() async {
        for await _ in NotificationCenter.default.notifications(named: UIApplication.userDidTakeScreenshotNotification) {
            guard !blocked(), let picture = Self.window() else { continue }
            taken(picture)
        }
    }

    /// The key window of the app, drawn as it is on screen now.
    static func window() -> PhotoPicture? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else {
            ideasLog.error("a screenshot was taken with no window to draw")
            return nil
        }
        let format = UIGraphicsImageRendererFormat(for: window.traitCollection)
        format.opaque = true
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        guard let drawn = image.cgImage else {
            ideasLog.error("the window of a screenshot did not draw")
            return nil
        }
        return PhotoPicture(image: drawn)
    }
    #endif
}
