import BastionKit
import SwiftUI

// Screen 3 (card A701): a terminal, the Terminal drawer of design 15 as a
// full screen. The keys change only their own look; typed text goes nowhere.

private typealias C = PhoneTheme.Color
private typealias T = PhoneTheme.Terminal
private typealias H = PhoneTheme.Head

/// What the terminal of a host adds to the sample: its values and its actions.
struct TerminalLive {
    var values: TerminalValues
    var actions: TerminalActions
}

struct TerminalScreen: View {
    var workspace: PhoneWorkspace? = PhoneSample.chatWorkspace
    var tabs = PhoneTerminalSample.tabs
    /// What the terminal shows: the bytes of the session, or why there are none.
    var bytes: Result<Data, any Error> = PhoneTerminalSample.bytes
    var onBack: () -> Void = {}
    /// Nil for the sample of card A701: nothing is live then.
    var live: TerminalLive? = nil

    /// The key that is lit until the next key.
    @State private var ctrlLit = false
    @State private var sink = ""
    @FocusState private var keyboardUp: Bool
    /// The keyboard of a terminal of a host, and the room of its view.
    @State private var liveKeyboard = false
    @State private var area = CGSize.zero
    /// A link of the terminal that waits for the owner's answer.
    @State private var confirming: SafeLink?
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(spacing: 0) {
            head
            tabRow
            terminal
            keyBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(C.bg.ignoresSafeArea())
        .background { if live == nil { keyboardSink } }
        // The terminal is dark in both modes: its bars resolve the dark colors.
        .environment(\.colorScheme, .dark)
        .onChange(of: waiting) { if waiting { liveKeyboard = false } }
        .confirmationDialog(
            confirming?.url.absoluteString ?? "", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
            titleVisibility: .visible, presenting: confirming
        ) { link in
            Button("Open") { link.open { openURL($0) } }
            Button("Cancel", role: .cancel) {}
        }
        .phoneKeepsSwipeBack()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.terminal")
    }

    // MARK: Head and tabs

    var head: TerminalHead {
        let title = workspace?.folder ?? "Home folder"
        guard let live else { return TerminalHead(folder: title, onBack: onBack) }
        return TerminalHead(folder: title, onBack: onBack, fit: fitTapped, fitOff: !Self.canFit(live.values) || area.width < 1 || area.height < 1)
    }

    /// The button of the head: one resize, with the size of this view.
    private func fitTapped() {
        guard let live else { return }
        Self.fit(width: area.width, height: area.height, actions: live.actions)
    }

    /// True while a key cannot go: the terminal ended, or the row of the
    /// host shows over the last screen.
    private var waiting: Bool { live.map { !Self.canType($0.values) } ?? false }

    private var tabRow: some View {
        PhoneTabsRow(minHeight: T.tabsHeight, vertical: T.tabsVertical) {
            HStack(spacing: T.tabsGap) {
                ForEach(tabs) { tab in
                    if let live {
                        Button { Self.select(tab, values: live.values, actions: live.actions) } label: {
                            tabLabel(tab).tapTarget(height: T.tabHeight)
                        }
                        .buttonStyle(PhonePlainStyle())
                        .accessibilityLabel(Text(verbatim: tab.title + ", " + tab.machine.name))
                        .accessibilityIdentifier("terminal.tab.\(tab.id)")
                        .accessibilityAddTraits(tab.selected ? .isSelected : [])
                    } else {
                        tabLabel(tab)
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(tab.selected ? .isSelected : [])
                    }
                }
            }
            .padding(.leading, T.tabsLeft)
        }
    }

    private func tabLabel(_ tab: PhoneTerminalTab) -> some View {
        HStack(spacing: T.tabGap) {
            PhoneDot(color: tab.machine.color, size: T.tabDot)
            Text(tab.title)
                .phoneFont(T.tabTitleSize, mono: true)
                .foregroundStyle(tab.selected ? C.text : C.mute)
                .lineLimit(1)
            Text(tab.machine.name)
                .phoneFont(T.tabMachineSize)
                .foregroundStyle(tab.machine.color)
                .lineLimit(1)
        }
        .padding(.horizontal, T.tabSide)
        .phoneMinHeight(T.tabHeight, text: T.tabTitleSize, mono: true)
        .background(RoundedRectangle(cornerRadius: T.tabRadius, style: .continuous).fill(tab.selected ? C.hover : .clear))
    }

    // MARK: The terminal

    @ViewBuilder private var terminal: some View {
        if let live {
            liveTerminal(live)
        } else {
            sampleTerminal
        }
    }

    @ViewBuilder private var sampleTerminal: some View {
        switch bytes {
        case .success(let data):
            PhoneTerminalView(bytes: data)
                .padding(.horizontal, T.viewSide)
                .padding(.top, T.viewTop)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failure(let error):
            Text("The sample terminal could not be read: \(error.localizedDescription)")
                .phoneFont(T.tabTitleSize, mono: true)
                .foregroundStyle(C.del)
                .padding(PhoneTheme.Metric.side)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: Key bar

    @ViewBuilder private var keyBar: some View {
        if live == nil { sampleKeyBar } else { liveKeyBar }
    }

    private var sampleKeyBar: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: T.keyGap) {
                    ForEach(PhoneKey.allCases, id: \.self) { key in
                        keyButton(key)
                    }
                }
                .padding(.leading, T.keyBarLeft)
                .frame(minHeight: T.keyBarHeight)
            }
            keyboardButton
                .padding(.leading, T.keyGap)
                .padding(.trailing, T.keyBarRight)
        }
        .background(C.surface.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { PhoneHairline() }
    }

    private var keyboardButton: some View {
        Button { toggleKeyboard() } label: {
            Image(systemName: keyboardShown ? "keyboard.chevron.compact.down" : "keyboard")
                .phoneFont(T.keyboardIcon, .medium)
                .foregroundStyle(C.soft)
                .frame(width: T.keyboardKeyWidth)
                .phoneMinHeight(T.keyHeight, text: T.keyboardIcon)
                .background(RoundedRectangle(cornerRadius: T.keyRadius, style: .continuous).fill(C.raised))
                .tapTarget(width: T.keyboardKeyWidth, height: T.keyHeight)
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(keyboardShown ? "Hide the keyboard" : "Show the keyboard")
        .accessibilityIdentifier("key.keyboard")
    }

    /// The key bar of a terminal of a host: every key is on screen at any
    /// text size. In one row when they fit, else in two rows that share the
    /// width (the words and the keyboard, then the arrows).
    private var liveKeyBar: some View {
        ViewThatFits(in: .horizontal) {
            // A point tighter than the sample: the eight keys of the approved
            // picture then fit a phone of 402 points with no rounding in the way.
            HStack(spacing: T.keyGap - 1) {
                ForEach(PhoneKey.allCases, id: \.self) { keyButton($0) }
                keyboardButton
            }
            .padding(.horizontal, T.keyBarLeft)
            VStack(spacing: T.keyGap) {
                HStack(spacing: T.keyGap) {
                    ForEach(PhoneKey.allCases.filter(\.isWord), id: \.self) { keyButton($0).frame(maxWidth: .infinity) }
                    keyboardButton
                }
                HStack(spacing: T.keyGap) {
                    ForEach(PhoneKey.allCases.filter { !$0.isWord }, id: \.self) { keyButton($0).frame(maxWidth: .infinity) }
                }
            }
            .padding(.horizontal, T.keyBarLeft)
        }
        .frame(maxWidth: .infinity, minHeight: T.keyBarHeight, alignment: .leading)
        .background(C.surface.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { PhoneHairline() }
    }

    private func keyButton(_ key: PhoneKey) -> some View {
        let lit = key == .ctrl && ctrlLit
        return Button {
            if let live {
                ctrlLit = Self.press(key, ctrlLit: ctrlLit, values: live.values, actions: live.actions)
            } else {
                // Ctrl stays lit until the next key.
                ctrlLit = key == .ctrl ? !ctrlLit : false
            }
        } label: {
            Text(key.rawValue)
                .phoneFont(T.keySize, .medium, mono: key.isWord)
                .foregroundStyle(waiting ? C.mute : lit ? C.text : C.soft)
                .padding(.horizontal, T.keySide)
                .frame(minWidth: T.keyMinWidth)
                .phoneMinHeight(T.keyHeight, text: T.keySize, mono: key.isWord)
                .background(RoundedRectangle(cornerRadius: T.keyRadius, style: .continuous).fill(lit ? C.hover : C.raised))
                .tapTarget(height: T.keyHeight)
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(waiting)
        .accessibilityLabel(key.accessibilityLabel)
        .accessibilityIdentifier(key.identifier)
        .accessibilityAddTraits(lit ? .isSelected : [])
    }

    private var keyboardShown: Bool { live == nil ? keyboardUp : liveKeyboard }

    private func toggleKeyboard() {
        if live == nil { keyboardUp.toggle() } else if !waiting { liveKeyboard.toggle() }
    }

    /// A field that nobody sees: it takes the focus, and so the keyboard
    /// comes up. What is typed into it is dropped.
    private var keyboardSink: some View {
        TextField("", text: $sink)
            .focused($keyboardUp)
            .frame(width: PhoneTheme.Metric.unseen, height: PhoneTheme.Metric.unseen)
            .opacity(0)
            .phoneRawTextInput()
            .onChange(of: sink) { sink = "" }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

// MARK: The terminal of a host (card A717)

extension TerminalScreen {
    /// The terminal of a host (9.1, 11.3): the same views as the sample, from
    /// `values`, with `actions`. The view has the grid of `values.size` (the
    /// size on the host), drawn scaled to fit its width
    /// (`PhoneTerminalModel.fontSize`); a pinch zooms between 1 and
    /// `Limits.terminalZoomMax` (`PhoneTerminalModel.zoom`) and pans, a
    /// double tap goes back to 1. One button in the head, "Fit to this
    /// phone" (an icon with that accessibility label), calls `actions.fit`
    /// with `PhoneTerminalModel.fitSize` of the view; typed keys and the keys
    /// of the key bar call `actions.input`; a tap on a tab
    /// `actions.selectTerminal`; nothing else sends a size: every change of
    /// the frame of the view (a rotation, the keyboard) goes to
    /// `PhoneTerminalModel.viewSizeChanged`, which sends nothing, and the
    /// SwiftTerm view calls no action from its own `sizeChanged`.
    /// `values.notice` shows under the head in `mute`; `values.closed` keeps
    /// the last screen and turns the keys off. What only a tap shows is in
    /// the Simulator tests of card A718: `a718_simFitButtonSendsOneResize`,
    /// `a718_simKeyboardDoesNotResize`, `a718_simPinchZoomsAndDoubleTapFits`,
    /// `a718_simTypedKeysReachTheTerminal`.
    /// `CatchingUpBar` (card A708) shows over the top of the terminal while
    /// `values.catchingUp`. A link of the terminal (OSC 8) opens only by
    /// `SafeLink` (card A722); a clipboard write (OSC 52) is ignored (9.4).
    /// `PhoneRoot` (card A708) calls `PhoneModel.watchTerminal` when this
    /// screen opens and `unwatchTerminal` when it closes. The init of card
    /// A701 above stays for the pictures.
    init(values: TerminalValues, actions: TerminalActions) {
        workspace = values.workspace
        tabs = values.tabs
        switch values.content {
        case .bytes(let data): bytes = .success(data)
        case .unreadable(let reason): bytes = .failure(TerminalUnreadable(reason: reason))
        case .live: bytes = .success(Data())
        }
        // The actions run on the main actor, as every button of a view does.
        onBack = { MainActor.assumeIsolated { actions.back() } }
        live = TerminalLive(values: values, actions: actions)
    }

    /// The accessibility label of the fit button, word for word (11.3).
    static let fitLabel = "Fit to this phone"

    /// The line under the tabs of a terminal that ended.
    static let closedText = "This terminal has ended."

    /// "Fit to this phone" in a view of `width` by `height` points above the
    /// keyboard: calls `actions.fit` once with `PhoneTerminalModel.fitSize`.
    static func fit(width: CGFloat, height: CGFloat, actions: TerminalActions) {
        guard width > 1, height > 1 else { return }
        let size = PhoneTerminalModel.fitSize(width: width, height: height)
        actions.fit(size.cols, size.rows)
    }

    /// True when keys go: the terminal did not end, and the row of the host
    /// does not show over the last screen (section 10).
    static func canType(_ values: TerminalValues) -> Bool {
        !values.closed && values.hostRow == nil
    }

    /// True when "Fit to this phone" is on: a command needs a terminal that
    /// lives and a host that answers.
    static func canFit(_ values: TerminalValues) -> Bool {
        canType(values)
    }

    /// A tap on a tab: that terminal, unless it is on screen already.
    static func select(_ tab: PhoneTerminalTab, values: TerminalValues, actions: TerminalActions) {
        if !tab.selected { actions.selectTerminal(tab.id) }
    }

    /// A key of the key bar. Control only lights (or puts out) the key;
    /// any other key sends its bytes (`PhoneTerminalModel.bytes`) and puts
    /// Control out. Answers whether Control is lit after the tap.
    static func press(_ key: PhoneKey, ctrlLit: Bool, values: TerminalValues, actions: TerminalActions) -> Bool {
        guard canType(values) else { return false }
        if key == .ctrl { return !ctrlLit }
        var cursorKeys = false
        if case .live(let model) = values.content { cursorKeys = model.applicationCursorKeys }
        actions.input(PhoneTerminalModel.bytes(for: key, cursorKeys: cursorKeys))
        return false
    }

    /// Text that the owner typed: its bytes (`PhoneTerminalModel.typed`, with
    /// Control when it is lit) go to `actions.input`. Answers whether Control
    /// is lit after it: it never stays past a key.
    static func type(_ text: String, ctrlLit: Bool, values: TerminalValues, actions: TerminalActions) -> Bool {
        guard canType(values) else { return ctrlLit }
        if !text.isEmpty { actions.input(PhoneTerminalModel.typed(text, ctrl: ctrlLit)) }
        return text.isEmpty ? ctrlLit : false
    }

    /// Bytes that go to the terminal as they are (a paste, a hardware key):
    /// when keys go, `actions.input`.
    static func send(_ bytes: Data, values: TerminalValues, actions: TerminalActions) {
        if canType(values), !bytes.isEmpty { actions.input(bytes) }
    }

    /// A tap on the notice: it goes.
    static func dismissNotice(values: TerminalValues) {
        if case .live(let model) = values.content { model.dismissNotice() }
    }

    /// The delete key: one byte.
    static func delete(values: TerminalValues, actions: TerminalActions) {
        if canType(values) { actions.input(PhoneTerminalModel.backspace) }
    }

    // MARK: Pieces of the terminal of a host

    /// What lies over the top of the terminal: the row of the host,
    /// "Catching up…", the notice and the end of the terminal. Each has the
    /// `bg` of the screen under it, so the rows below stay still.
    @ViewBuilder func bars(of live: TerminalLive) -> some View {
        VStack(spacing: 0) {
            if let row = live.values.hostRow {
                TerminalRowSlot { PairedHostRowView(row: row, actions: live.actions.hostRow) }
            }
            if live.values.catchingUp { CatchingUpBar() }
            if let notice = live.values.notice {
                Button { Self.dismissNotice(values: live.values) } label: { TerminalRowSlot { lineText(notice) } }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityHint("Dismiss")
                    .accessibilityIdentifier("terminal.notice")
            }
            if live.values.closed {
                TerminalRowSlot { lineText(Self.closedText) }.accessibilityIdentifier("terminal.closed")
            }
        }
    }

    private func lineText(_ text: String) -> some View {
        Text(verbatim: text)
            .phoneFont(T.tabMachineSize)
            .foregroundStyle(C.mute)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PhoneTheme.Metric.side)
            .padding(.vertical, PhoneTheme.Metric.hostDotSmall)
            .background(C.bg)
            .accessibilityElement(children: .combine)
    }

    /// The terminal, with the bars over its top. They lie over the rows and
    /// do not move them; the grid keeps its size (11.3). On the Mac the
    /// surface draws them (the pictures).
    func liveTerminal(_ live: TerminalLive) -> some View {
        liveBody(live)
            #if os(iOS)
            .padding(.horizontal, T.viewSide)
            #endif
            .padding(.top, T.viewTop)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            #if os(iOS)
            .overlay(alignment: .top) { bars(of: live) }
            #endif
            .accessibilityIdentifier("terminal.view")
    }

    @ViewBuilder private func liveBody(_ live: TerminalLive) -> some View {
        if case .live(let model) = live.values.content, let surface = model.surface as? PhoneLiveTerminal {
            // An overlay: what the grid inside asks for never sizes the screen.
            // One view for each terminal: another tab is another view.
            Color.clear.overlay {
                #if os(macOS)
                PhoneLiveTerminalView(
                    terminal: surface, keyboardUp: liveKeyboard, hooks: hooks(model, live), bars: AnyView(bars(of: live)), setting: textSize,
                    inset: T.viewSide)
                #else
                PhoneLiveTerminalView(terminal: surface, keyboardUp: liveKeyboard, hooks: hooks(model, live))
                #endif
            }
            .id(model.terminalID)
        } else {
            sampleTerminal
        }
    }

    private func hooks(_ model: PhoneTerminalModel, _ live: TerminalLive) -> PhoneLiveHooks {
        PhoneLiveHooks(
            viewSize: { size in
                area = size
                model.viewSizeChanged(size)
            },
            typed: { text in ctrlLit = Self.type(text, ctrlLit: ctrlLit, values: live.values, actions: live.actions) },
            deleted: { Self.delete(values: live.values, actions: live.actions) },
            keyboard: { liveKeyboard = $0 && !waiting },
            bytes: { Self.send($0, values: live.values, actions: live.actions) },
            link: { confirming = $0 })
    }
}

/// Holds the row of a host in the column (as `ChatScreen` does): a text that
/// wraps reports one line for each letter at no width, so at no width the
/// slot asks the row for the size at the width it likes.
private struct TerminalRowSlot: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let row = subviews.first else { return .zero }
        let usable = (proposal.width ?? 0) > 1
        let size = row.sizeThatFits(usable ? ProposedViewSize(width: proposal.width, height: nil) : .unspecified)
        return CGSize(width: proposal.width ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// Why the sample terminal has no bytes.
private struct TerminalUnreadable: LocalizedError {
    var reason: String
    var errorDescription: String? { reason }
}

/// The head of the terminal: the title, and the name of the folder of the
/// workspace under it.
struct TerminalHead: View {
    var folder: String
    var onBack: () -> Void = {}
    /// "Fit to this phone": nil in the sample, which has no such button.
    var fit: (() -> Void)? = nil
    var fitOff = false

    var body: some View {
        HStack(spacing: 0) {
            PhoneBackButton(action: onBack)
            VStack(alignment: .leading, spacing: 0) {
                Text("Terminal")
                    .phoneFont(T.titleSize, .semibold)
                    .foregroundStyle(C.text)
                    .lineLimit(1)
                Text(folder)
                    .phoneFont(T.nameSize, mono: true)
                    .foregroundStyle(C.mute)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if let fit {
                Button(action: fit) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .phoneFont(PhoneTheme.Head.terminalIcon)
                        .foregroundStyle(fitOff ? C.faint : C.soft)
                        .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .disabled(fitOff)
                .accessibilityLabel(TerminalScreen.fitLabel)
                .accessibilityIdentifier("terminal.fit")
            }
        }
        .frame(minHeight: H.height)
    }
}
