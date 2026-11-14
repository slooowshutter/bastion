import PitwallKit
import SwiftUI

#if os(macOS)
import AppKit
#endif

/// The three main screens of the phone (card A701).
public enum PhoneScreen: String, CaseIterable, Sendable {
    /// Every workspace with the state of its agent.
    case workspaces
    /// One chat, with an approval that waits.
    case chat
    /// One terminal of a workspace.
    case terminal
}

/// A screen above the workspaces, and the workspace that it is about.
enum PhoneRoute: Hashable, Sendable {
    case chat(String)
    case terminal(String)

    /// The screen that this route shows.
    var screen: PhoneScreen {
        switch self {
        case .chat: .chat
        case .terminal: .terminal
        }
    }
}

/// The whole app. In card A701 it shows the sample data only.
///
/// `arguments` are those of the program. `--screen <name>` (a raw value of
/// `PhoneScreen`) opens that screen at once, for a screenshot in the
/// Simulator. With no such argument the app opens the workspaces. A tap on a
/// workspace opens its chat, and the terminal button of the chat opens the
/// terminal.
public struct PhoneRoot: View {
    private let workspaces = PhoneSample.workspaces
    @State private var path: [PhoneRoute]

    public init(arguments: [String]) {
        _path = State(initialValue: Self.path(for: arguments))
    }

    /// The stack that `--screen` asks for. The terminal sits over the chat of
    /// its workspace, as in the app. No argument, or a name that is none of
    /// the screens, gives the workspaces alone.
    static func path(for arguments: [String]) -> [PhoneRoute] {
        guard
            let flag = arguments.firstIndex(of: "--screen"), arguments.indices.contains(flag + 1),
            let screen = PhoneScreen(rawValue: arguments[flag + 1])
        else { return [] }
        let id = PhoneSample.chatWorkspace.id
        switch screen {
        case .workspaces: return []
        case .chat: return [.chat(id)]
        case .terminal: return [.chat(id), .terminal(id)]
        }
    }

    public var body: some View {
        NavigationStack(path: $path) {
            WorkspacesScreen(workspaces: workspaces, onOpen: { path.append(.chat($0.id)) })
                .phoneHidesNavigationBar()
                .navigationDestination(for: PhoneRoute.self) { route in
                    destination(route)
                        .phoneHidesNavigationBar()
                }
        }
        .background(PhoneTheme.Color.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        // The whole app follows Dynamic Type up to this size and no further.
        .dynamicTypeSize(...PhoneTheme.largestTextSize)
    }

    @ViewBuilder private func destination(_ route: PhoneRoute) -> some View {
        switch route {
        case .chat(let id):
            if let workspace = workspaces.first(where: { $0.id == id }) {
                ChatScreen(workspace: workspace, onBack: back, onTerminal: { path.append(.terminal(id)) })
            }
        case .terminal(let id):
            if let workspace = workspaces.first(where: { $0.id == id }) {
                TerminalScreen(workspace: workspace, onBack: back)
            }
        }
    }

    private func back() {
        if !path.isEmpty { path.removeLast() }
    }
}

#if os(macOS)
/// Draws one screen with the sample data into a PNG, with no window on the
/// display. Tests and the tool `PhoneShots` use it. On the Mac only: the
/// pictures of the real app come from the Simulator.
@MainActor
public enum PhoneSnapshot {
    /// The screen of an iPhone 17 Pro, in points.
    public static let points = CGSize(width: 402, height: 874)
    /// Pixels for each point.
    public static let scale: CGFloat = 3
    /// The safe area of that phone: the screens keep clear of it as on the phone.
    public static let safeTop: CGFloat = 62
    public static let safeBottom: CGFloat = 34

    public struct Failed: Error, CustomStringConvertible {
        public var description: String
    }

    /// `screen` as PNG data of `points` at `scale`, at the standard text size.
    public static func png(of screen: PhoneScreen) throws -> Data {
        try png(of: screen, dynamicTypeSize: .large)
    }

    /// `screen` as PNG data of `points` at `scale`, with the text at
    /// `dynamicTypeSize`. The app follows sizes up to the cap of the root, and
    /// so does the picture.
    public static func png(of screen: PhoneScreen, dynamicTypeSize: DynamicTypeSize) throws -> Data {
        try png(drawing: sample(screen), dynamicTypeSize: dynamicTypeSize)
    }

    /// A view that the caller makes, drawn as a screen of the phone: the
    /// tests draw a screen with data of their own.
    static func png<Screen: View>(drawing screen: Screen, dynamicTypeSize: DynamicTypeSize = .large) throws -> Data {
        let (window, hosting) = laidOutView(of: screen, dynamicTypeSize: dynamicTypeSize)
        // The view draws only while its window is alive.
        defer { withExtendedLifetime(window) {} }
        let size = hosting.bounds.size
        guard
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0)
        else { throw Failed(description: "no bitmap of \(size)") }
        bitmap.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        try drawTerminals(under: hosting, of: hosting, into: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw Failed(description: "the bitmap did not become a PNG")
        }
        return data
    }

    /// The view of `screen`, laid out at `points` in a window that is never
    /// shown.
    static func laidOutView<Screen: View>(of screen: Screen, dynamicTypeSize: DynamicTypeSize) -> (window: NSWindow, view: NSView) {
        // The screen itself and not the stack: a stack draws nothing off
        // screen. The safe area is the one of the phone, and there is no
        // status bar.
        let content = screen
            .safeAreaPadding(.top, safeTop)
            .safeAreaPadding(.bottom, safeBottom)
            .environment(\.phoneStillPicture, true)
            .preferredColorScheme(.dark)
            .dynamicTypeSize(...PhoneTheme.largestTextSize)
            .environment(\.dynamicTypeSize, dynamicTypeSize)

        let hosting = NSHostingView(rootView: content)
        let size = NSSize(width: points.width, height: points.height)
        // A window that is never shown: SwiftUI lays text and scroll views
        // out only inside a window.
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: size)
        settle(hosting)

        return (window, hosting)
    }

    /// The screen of `screen` with the sample data.
    @ViewBuilder private static func sample(_ screen: PhoneScreen) -> some View {
        switch screen {
        case .workspaces: WorkspacesScreen()
        case .chat: ChatScreen()
        case .terminal: TerminalScreen()
        }
    }

    /// Lets SwiftUI lay the views out until nothing moves: a scroll view and
    /// the terminal finish a pass after the first.
    private static func settle(_ view: NSView) {
        for _ in 0..<6 {
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        }
        view.layoutSubtreeIfNeeded()
    }

    /// The terminal draws its text only when it is drawn alone, as
    /// `Snapshotter` of the Mac app does: it is drawn on its own and put at
    /// its place.
    private static func drawTerminals(under view: NSView, of root: NSView, into bitmap: NSBitmapImageRep) throws {
        if let surface = view as? PhoneTerminalSurface {
            guard !surface.bounds.isEmpty else { return }
            let frame = surface.convert(surface.bounds, to: root)
            guard let part = surface.bitmapImageRepForCachingDisplay(in: surface.bounds) else {
                throw Failed(description: "no bitmap of the terminal")
            }
            surface.cacheDisplay(in: surface.bounds, to: part)
            guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
                throw Failed(description: "no drawing context")
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            // The bitmap counts y from its bottom.
            let y = root.isFlipped ? root.bounds.height - frame.maxY : frame.minY
            part.draw(in: NSRect(x: frame.minX, y: y, width: frame.width, height: frame.height))
            if let cursor = surface.cursorView, !cursor.isHidden {
                // A bitmap capture does not compose the layer of the cursor.
                // The cursor of the sample is a steady block, so the picture
                // fills that block.
                let place = cursor.convert(cursor.bounds, to: root)
                NSColor(PhoneTheme.Color.text).setFill()
                NSRect(x: place.minX, y: root.isFlipped ? root.bounds.height - place.maxY : place.minY, width: place.width, height: place.height).fill()
            }
            context.flushGraphics()
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        for child in view.subviews {
            try drawTerminals(under: child, of: root, into: bitmap)
        }
    }
}
#endif
