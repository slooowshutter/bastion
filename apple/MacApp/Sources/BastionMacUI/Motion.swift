import AppKit

// Card A941. Whether the app moves: the owner's "Motion" (Settings, Appearance) over the Mac's "Reduce motion",
// as the web's `MotionConfig` (v11-palette.tsx, `LookRoot`). Every place that moves a menu, a toast or a turning
// arc asks here, at the moment it would move.

@MainActor
enum Motion {
    /// The web's choices of "Motion".
    enum Choice: String, CaseIterable, Sendable {
        /// As the Mac's "Reduce motion" says.
        case system
        /// Nothing travels: menus and toasts are in place at once, and an arc at work stands still.
        case less
        /// Everything moves, even with the Mac's "Reduce motion" on.
        case full
    }

    /// The Mac's "Reduce motion" (Accessibility, Display). A test gives its own, and puts this one back with no wait
    /// in between.
    static var systemReduces: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// True when things move as they open: the owner's choice now, and the Mac's setting now.
    static var moves: Bool { moves(AppearanceSettings.current.motion, systemReduces: systemReduces()) }

    static func moves(_ choice: Choice, systemReduces: Bool) -> Bool {
        switch choice {
        case .system: !systemReduces
        case .less: false
        case .full: true
        }
    }
}
