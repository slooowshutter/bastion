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

/// How the app starts (CONTRACTS-7.md 9.3).
enum PhoneStart: Equatable, Sendable {
    /// No argument: the product. It reads its host records and opens the
    /// first screen of pairing (5.2) when there is none.
    case live
    /// `--fixture`: the sample data, through the fixture host of card A715.
    case fixture
    /// `--screen <name>` with no `--fixture`: the sample drawn with no
    /// connection and no fixture, as `PhoneSnapshot` and `PhoneShots` draw it.
    case sample
}

/// The whole app.
///
/// `arguments` are those of the program. With no argument the product starts
/// live (9.3); `--fixture` shows the sample data through the fixture host.
/// `--screen <name>` (a raw value of `PhoneScreen`) opens that screen at once,
/// for a screenshot in the Simulator. With no such argument the app opens the
/// workspaces. A tap on a workspace opens its chat, and the terminal button of
/// the chat opens the terminal.
public struct PhoneRoot: View {
    private let workspaces = PhoneSample.workspaces
    @State private var path: [PhoneRoute]

    /// How this run starts, from its arguments.
    let start: PhoneStart

    public init(arguments: [String]) {
        start = Self.start(for: arguments)
        _path = State(initialValue: Self.readsArguments ? Self.path(for: arguments) : [])
    }

    /// Whether this build reads `--fixture` and `--screen`: a debug build or
    /// a build for the Simulator (the lead's decision). A release build for a
    /// phone ignores both and starts live.
    static let readsArguments: Bool = {
        #if DEBUG || targetEnvironment(simulator)
            return true
        #else
            return false
        #endif
    }()

    /// `--fixture`: the fixture; else `--screen`: the sample with no
    /// connection; else the product, live. With `readsArguments` false: live.
    static func start(for arguments: [String], readsArguments: Bool = PhoneRoot.readsArguments) -> PhoneStart {
        guard readsArguments else { return .live }
        if arguments.contains("--fixture") { return .fixture }
        return arguments.contains("--screen") ? .sample : .live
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
        // Card A708 replaces the next line, for `start` `.live` and `.fixture`,
        // with `PhoneLiveRoot` on `PhoneRoot.model(for: start, …)`; `.sample`
        // keeps this stack. Until then every start shows the sample, as A701.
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

// MARK: The live root (card A708)

/// What the root shows over everything (9.3, 5.2).
enum PhoneRootScreen: Equatable, Sendable {
    /// The pairing screens (card A709): no host record, a pairing request
    /// that runs, a link that opened the app, or "Pair again".
    case pairing
    /// The workspaces, and the chat and terminal above them.
    case workspaces
}

/// The app on a `PhoneModel`, live or fixture: the pairing screens or the
/// stack of the workspaces, the chat and the terminal, each from the values
/// that `PhoneRoot` builds and with the actions that it wires (9.3). It runs
/// `AppLife(model:).run()` (card A721) in its `task`, passes each change of
/// `scenePhase` to `SystemPhoneLife.send`, gives `PairingFlow.follow` the
/// progress of the request at each change (`PairingProgress` from
/// `pairingState`, `pairingName`, `pairingRequest` and the records), calls
/// `PairingFlow.close` when the pairing screens leave, calls
/// `PhoneModel.setActive(true, chatID:)` when the chat on screen changes
/// while the app is active, and holds `onOpenURL`, which goes to
/// `PhoneRoot.open(_:flow:)`. The chat screen's `onAppear` calls
/// `PhoneModel.watchChat` and its `onDisappear` `unwatchChat`; the same for a
/// terminal with `watchTerminal`.
struct PhoneLiveRoot: View {
    let model: PhoneModel
    let life: SystemPhoneLife
    let flow: PairingFlow

    // `Text` until the card draws it (`some View` then): SwiftUI refuses
    // a view whose body has the type `Never`, before the body runs.
    var body: Text {
        Self.notDrawn()
    }

    private static func notDrawn() -> Text {
        notBuilt("A708")
    }
}

extension PhoneRoot {
    /// The model of a start. `.live`: `folder.prepare()` (an error is logged
    /// and the app goes on), the records and `pairing.json` of `folder`,
    /// `KeychainDeviceKeys(service: PhoneFolder.keychainService)`,
    /// `PhoneTheme.nextFreeColor`, the build of the bundle. `.fixture`: the
    /// folder of `FixtureHost.folder(in: folder.url)` (the app passes
    /// `FixtureHost.parent`, a temporary folder), the keys of
    /// `FixtureHost.keys()`, and `FixtureDialer` for every endpoint (card
    /// A715), with `hasTailnet` true; the fixture exists only in a debug or
    /// Simulator build, so that branch is inside the same `#if` as
    /// `FixtureHost`. `.sample` has no model: it throws.
    /// Nothing is started.
    static func model(for start: PhoneStart, folder: PhoneFolder, life: any PhoneLife, names: any DeviceName) throws -> PhoneModel {
        notBuilt("A708")
    }

    /// `pairing` when `hosts` is empty, `pairingState` is set, or the flow
    /// is open (`PairingFlow.isOpen`: a link, the scanner, "Pair again");
    /// else `workspaces`.
    static func screen(hosts: [PhoneHost], pairingState: PairingState?, flowOpen: Bool) -> PhoneRootScreen {
        notBuilt("A708")
    }

    /// The values of the workspaces screen from the model (9.1): the
    /// workspaces of every host (`WorkspaceList`), each with the machine of
    /// its record (name, short name, color) and its age at `now` (from the
    /// newest `active_ms` of its chats, else the `created_ms` of the
    /// workspace); the dot of
    /// each by `AgentDot.of(chat:seenSeq:lastTurnFailed:)` over its chats, as
    /// the Mac app computes it, with `facts` (`PhoneModel.chatFacts`) for a
    /// chat watched in this run: such a chat whose last turn failed shows
    /// "failed"; a chat not watched in this run with a pending approval
    /// shows "needs you" with the line "Needs you", and never "failed"; a
    /// chat read up to its `last_seq` shows idle. The organization of the
    /// first host and its account (`WorkspacesValues.account`), the host
    /// pill of the first record; `catchingUp` when any
    /// host catches up; one `PairedHostRow` for each host whose `row` is
    /// set, in the order of the records; `notificationsOff` as given.
    static func workspacesValues(
        hosts: [PhoneHost], facts: [String: PhoneChatFacts], notificationsOff: Bool, now: Date
    ) -> WorkspacesValues {
        notBuilt("A708")
    }

    /// The values of the chat screen of the workspace `workspaceID` from the
    /// chat that the model watches (its state, `chatCatchingUp`, `hasOlder`,
    /// `isLoadingOlder`), or nil when the model watches none. Each approval
    /// that waits is a block `.approval` whose `request` is set, with
    /// `answering` from `model.answersOnTheirWay` and `answerFailed` from
    /// `model.failedAnswers` for its chat and request (card A716).
    static func chatValues(of model: PhoneModel, workspaceID: String) -> ChatValues? {
        notBuilt("A708")
    }

    /// The values of the terminal screen of the workspace `workspaceID` from
    /// the terminal that the model watches (`.live` content, its size,
    /// `catchingUp`, `notice`, `closed`), or nil when it watches none.
    static func terminalValues(of model: PhoneModel, workspaceID: String) -> TerminalValues? {
        notBuilt("A708")
    }

    /// The actions of the chat screen on `model`: `selectChat` to
    /// `watchChat`, `send` to `PhoneModel.send`, `stop` to `interruptChat`,
    /// `answer` to `answer`, `loadOlder` to `loadOlder`.
    static func chatActions(
        of model: PhoneModel, back: @escaping @MainActor @Sendable () -> Void,
        openTerminal: @escaping @MainActor @Sendable () -> Void
    ) -> ChatActions {
        notBuilt("A708")
    }

    /// The actions of the terminal screen on `model`: `selectTerminal` to
    /// `watchTerminal`, `input` and `fit` to the terminal model.
    static func terminalActions(of model: PhoneModel, back: @escaping @MainActor @Sendable () -> Void) -> TerminalActions {
        notBuilt("A708")
    }

    /// The actions of the pairing screens on `model` (`PairingActions`):
    /// `pair` to `PhoneModel.pair`, `paired` to `PhoneModel.add` (4.7 step 4,
    /// cards A709 and A707), `done` to `endPairing`, `resolve` to
    /// `PairingAddress.resolve`, `camera` to `PairingScanner.access()` on iOS
    /// and `.none` on macOS.
    static func pairingActions(of model: PhoneModel) -> PairingActions {
        notBuilt("A708")
    }

    /// A link that opened the app (`onOpenURL`, 5.2 step 4):
    /// `flow.openLink(url)`, which opens the flow and asks first; the
    /// pairing screens show by `screen`. It never starts a request by itself.
    static func open(_ url: URL, flow: PairingFlow) {
        notBuilt("A708")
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

    /// A picture must not depend on the scroll bar setting of the Mac that
    /// draws it. With a mouse connected, macOS shows classic scroll bars, which
    /// take 17 points on the right of every scroll view; a phone has none.
    /// This sets the overlay style for this process only, as the argument
    /// `-AppleShowScrollBars WhenScrolling` does. Nothing is written to disk.
    private static let overlayScrollBars: Void = {
        var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments["AppleShowScrollBars"] = "WhenScrolling"
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }()

    /// The view of `screen`, laid out at `points` in a window that is never
    /// shown.
    static func laidOutView<Screen: View>(of screen: Screen, dynamicTypeSize: DynamicTypeSize) -> (window: NSWindow, view: NSView) {
        _ = overlayScrollBars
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
