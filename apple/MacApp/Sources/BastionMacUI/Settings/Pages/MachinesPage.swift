import AppKit
import BastionKit
import SwiftUI

// Card A931. The Machines page, the web's `MachinesSection` (v11-palette.tsx).
// Card A947: built. Each machine the app knows, this Mac first, as the web's
// row: its glyph in a rounded square, its name and its model, what the app
// knows of it, and its state; then a "…" with the host chip's menu for it,
// and "Add a phone" and "Add a machine…" under the rows. The rows follow the
// hosts while the page shows. Card A4491 adds the preferred Mac for
// unscoped projects in Home. Card A1702: a machine that
// needs an update says so, with its reason line under its name, and its
// "…" has "Update…" first (CONTRACTS-17.md 2.4). Card A1903: under each
// row, the health of its machine, its Keep awake and its restart
// (`MachinesHealthView.swift`).

extension SettingsPage {
    static let machines = machinesPage(thisMac: nil)

    /// The Machines page, with this Mac's model and system from `thisMac`; nil: this Mac's own. A test gives its own.
    static func machinesPage(thisMac: MachinesThisMac?) -> SettingsPage {
        SettingsPage(
            id: .machines, label: "Machines", glyph: .laptop, category: "Machines",
            rows: { model in MachinesPageRows.rows(of: model.app.map(MachinesFeed.of), thisMac: thisMac ?? .current) },
            view: { model in
                AnyView(
                    SettingsPane(model: model, title: "Machines") {
                        MachinesContent(model: model, feed: model.app.map(MachinesFeed.of), thisMac: thisMac ?? .current, found: nil)
                    })
            },
            results: { model, found in
                AnyView(
                    MachinesContent(model: model, feed: model.app.map(MachinesFeed.of), thisMac: thisMac ?? .current, found: Set(found.map(\.id))))
            })
    }
}

/// The rows of the page for the window's search and the command bar ("Machines: Home Mac").
enum MachinesPageRows {
    static let addPhone = "machines.addPhone"
    static let addMachine = "machines.addMachine"

    static func host(_ id: String) -> String { "machines.host.\(id)" }

    /// Each machine by its name, with what its row says, then the two buttons.
    @MainActor
    static func rows(of feed: MachinesFeed?, thisMac: MachinesThisMac) -> [SettingsPage.Row] {
        let lines = MachineEntry.lines(feed?.current ?? [], thisMac: thisMac)
        return lines.map { line in
            SettingsPage.Row(
                id: host(line.id), label: line.name, description: line.detail,
                keywords: "machine host computer mac \(line.kind ?? "") \(line.state.word)")
        } + [
            SettingsPage.Row(id: addPhone, label: "Add a phone", keywords: "iphone pair pairing qr code mobile"),
            SettingsPage.Row(id: addMachine, label: "Add a machine…", keywords: "new host install ssh server tailscale linux"),
        ]
    }
}

/// The lengths and colors of the page, each with the web's value (`MachinesSection` and its `Button`).
enum MachinesMetrics {
    /// A row: `flex items-center gap-3.5 py-3`.
    static let rowSpacing: CGFloat = 14
    /// The glyph's square: `size-9 rounded-[10px]` on `press`, the glyph 17 in `soft`.
    static let glyphBox: CGFloat = 36
    static let glyphBoxRadius: CGFloat = 10
    static let glyph: CGFloat = 17
    /// The model after the name: `ml-2 text-[12.5px]` in `mute`.
    static let kindSpacing: CGFloat = 8
    static let kindFont: CGFloat = 12.5
    /// The line under the name: `text-[12.5px] leading-[18px]` in `mute`.
    static let detailFont: CGFloat = 12.5
    static let detailLeading: CGFloat = 18
    /// The state: `gap-2 text-[12.5px]` in `soft`, its dot `size-[7px]`.
    static let stateFont: CGFloat = 12.5
    static let stateSpacing: CGFloat = 8
    static let stateDot: CGFloat = 7
    /// The "…" of a row, a quiet button of the web's dialog (`size-7 rounded-[7px]`), its glyph 16, after the state
    /// by `gap-2`. It tucks into the page's margin by the room around its glyph, so the dots end where the page does.
    static let more: CGFloat = 28
    static let moreRadius: CGFloat = 7
    static let moreGlyph: CGFloat = 16
    static let moreSpacing: CGFloat = 8
    static let moreTuck: CGFloat = 6
    /// The web's `Button`: `h-[30px] rounded-[8px] px-3 text-[13px]`, white at 0.08, at 0.12 under the pointer; two
    /// side by side with `gap-2`, under the rows by `pt-3`.
    static let buttonFont: CGFloat = 13
    static let buttonAlpha = 0.08
    static let buttonHoverAlpha = 0.12
    static let buttonsTop: CGFloat = 12
    /// A menu opens this far under its button.
    static let menuGap: CGFloat = 4

    /// The web's `mute` (`#908F89` in Graphite): `soft` over `window` at 0.83, as the list's quiet text.
    static func mute(_ tokens: StyleTokens) -> Color {
        Color(RGB.mix(tokens.soft, tokens.window, 0.83))
    }
}

/// The page's rows and buttons; with `found`, only the rows of those ids, as the results of a search show them.
private struct MachinesContent: View {
    /// Card A960: the window, for its flashed row.
    @ObservedObject var model: SettingsModel
    let feed: MachinesFeed?
    let thisMac: MachinesThisMac
    let found: Set<String>?

    var body: some View {
        let tokens = model.tokens
        if let feed, let app = model.app {
            MachinesList(model: model, feed: feed, health: MachinesHealthFeed.of(app), thisMac: thisMac, found: found)
                .id(ObjectIdentifier(feed))
        } else {
            // A picture of the window, with no app: nothing to show or to do.
            if found == nil { MachinesEmpty(tokens: tokens) }
            MachinesButtons(model: model, feed: nil, found: found)
        }
    }
}

private struct MachinesList: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var feed: MachinesFeed
    @StateObject private var latency = MachinesLatency()
    /// Card A1903: the health of each machine, under its row.
    @ObservedObject var health: MachinesHealthFeed
    let thisMac: MachinesThisMac
    let found: Set<String>?

    var body: some View {
        let tokens = model.tokens
        let lines = MachineEntry.lines(feed.facts, thisMac: thisMac).filter { found?.contains(MachinesPageRows.host($0.id)) ?? true }
        VStack(alignment: .leading, spacing: 0) {
            if lines.isEmpty, found == nil {
                MachinesEmpty(tokens: tokens)
            }
            ForEach(lines) { line in
                MachineRowView(tokens: tokens, line: line, latency: latency.time(for: line)) { anchor in
                    feed.openMenu(forHost: line.id, under: anchor)
                }
                .settingsRow(MachinesPageRows.host(line.id), model: model)
                if found == nil, let facts = feed.facts.first(where: { $0.id == line.id }) {
                    MachineHealthPanel(
                        feed: health, hostID: line.id, name: line.name, isLocal: facts.isLocal, isReady: facts.connection == .ready, tokens: tokens)
                    if facts.connection == .ready && !facts.failed {
                        MachinesLoad(model: model, feed: feed, line: line)
                    }
                }
            }
            MachinesButtons(model: model, feed: feed, found: found)
            if found == nil, model.app?.chat.defaults != nil {
                NewWorkspaceMachine(model: model, feed: feed)
                    .settingsRow("machines.newOn", model: model)
            }
        }
        // The hosts are read again while the rows show (card A951b).
        .onAppear {
            feed.watch(true)
            health.watch(true)
            latency.show(feed, in: model, found: found)
        }
        .onChange(of: found) {
            latency.filter(found)
        }
        .onDisappear {
            latency.show(nil, in: model)
            feed.watch(false)
            health.watch(false)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if belongsToPage(note) { latency.show(nil, in: model) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if belongsToPage(note) { latency.show(feed, in: model, found: found) }
        }
    }

    private func belongsToPage(_ note: Notification) -> Bool {
        guard let window = note.object as? NSWindow else { return false }
        return (window.windowController as? SettingsWindowController)?.model === model
    }
}

private struct NewWorkspaceMachine: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var feed: MachinesFeed
    @State private var anchor = MachinesAnchor()
    @State private var visit = UUID()
    @State private var problem: String?

    private func current(_ shown: UUID) -> AppModel? {
        guard shown == visit, let app = model.app, feed.app === app, model.page == .machines,
              model.query.isEmpty, !model.confirmingRestore, let window = anchor.view?.window,
              (window.windowController as? SettingsWindowController)?.model === model,
              window.attachedSheet == nil, NSApp.modalWindow == nil else { return nil }
        return app
    }

    var body: some View {
        if let app = model.app {
            let selection = WorkspaceMachineDefault(app)
            let selected = selection.selected
            let tokens = model.tokens
            let shown = visit
            VStack(alignment: .leading, spacing: SettingsMetrics.rowPadding) {
                SettingsHeading(title: "New workspaces", tokens: tokens) {
                    Text("Saved on this Mac only.").foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.noteFont)
                }
                HStack(spacing: SettingsMetrics.rowSpacing) {
                    Text("Run new workspaces on").foregroundStyle(Color(tokens.text)).text(tokens, SettingsMetrics.labelFont)
                    Spacer()
                    ProjectMenuField(id: "machines.newOn", choices: selection.choices, value: selected?.choice.value ?? "",
                                     label: "Run new workspaces on", tokens: tokens) { value in
                        guard let owner = current(shown) else { return }
                        problem = selection.choose(value, in: owner) ? nil : "The machines changed. Choose again."
                        visit = UUID()
                    }
                }
                if selected == nil, selection.saved != nil {
                    Text("The preferred Mac is offline or no longer paired. Home uses Automatic. Choose Automatic to clear the preference.")
                        .foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.descriptionFont)
                } else {
                    Text("Home uses this preference only when no project is selected. Each project stays on its own Mac.")
                        .foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.descriptionFont)
                }
                if let selected {
                    MachinesButton(tokens: tokens, title: "New workspace…", on: true) {
                        guard let owner = current(shown), let main = owner.host.window else { return }
                        let options = selection.repositories(in: owner)
                        guard !options.isEmpty else {
                            problem = "No eligible Git project is available on this Mac."
                            return
                        }
                        problem = nil
                        let menu = ProjectMenuField.menu(choices: options.map(\.choice), value: nil, tokens: tokens) { value in
                            guard current(shown) === owner, let target = options.first(where: { $0.choice.value == value }) else { return }
                            if !selection.review(target, in: owner, window: main) {
                                problem = "Check the Mac, project and Sidebar selection before opening Home."
                            }
                        }
                        _ = feed.present(menu, anchor.view, true)
                    }
                    .help("Choose a project on \(selected.choice.label) to review in Home. Creation needs confirmation.")
                    .accessibilityIdentifier("machines.newWorkspace")
                }
                if let problem {
                    Text(problem).foregroundStyle(Color(tokens.text)).text(tokens, SettingsMetrics.descriptionFont)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .background(MachinesAnchorView(anchor: anchor))
            .onDisappear { visit = UUID() }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
                if let window = note.object as? NSWindow, anchor.view?.window === window { visit = UUID() }
            }
        }
    }
}

/// With no host yet.
private struct MachinesEmpty: View {
    let tokens: StyleTokens

    var body: some View {
        Text("No machine yet.")
            .foregroundStyle(Color(tokens.soft))
            .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
            .padding(.vertical, SettingsMetrics.rowPadding)
    }
}

/// One machine: its glyph, its name and model, what the app knows of it, its state, and its "…".
struct MachineRowView: View {
    let tokens: StyleTokens
    let line: MachineEntry
    var latency: String? = nil
    let openMenu: (NSView?) -> Void

    var body: some View {
        let mute = MachinesMetrics.mute(tokens)
        let time = latency.map { ", \($0)" } ?? ""
        HStack(spacing: MachinesMetrics.rowSpacing) {
            line.glyph.view(size: MachinesMetrics.glyph, color: Color(tokens.soft))
                .frame(width: MachinesMetrics.glyphBox, height: MachinesMetrics.glyphBox)
                .background(RoundedRectangle(cornerRadius: MachinesMetrics.glyphBoxRadius).fill(tokens.pressShade))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: MachinesMetrics.kindSpacing) {
                    Text(line.name)
                        .foregroundStyle(Color(tokens.text))
                        .lineLimit(1)
                        .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                    if let kind = line.kind {
                        Text(kind).foregroundStyle(mute).lineLimit(1).fixedSize().text(tokens, MachinesMetrics.kindFont)
                    }
                }
                // Card A1702: what to do, under the name, a step brighter than what the app knows of it. VoiceOver
                // reads it with the state.
                if let reason = line.state.reason {
                    Text(reason)
                        .foregroundStyle(Color(tokens.soft))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .text(tokens, MachinesMetrics.detailFont, leading: MachinesMetrics.detailLeading)
                        .help(reason)
                        .accessibilityHidden(true)
                }
                if !line.detail.isEmpty {
                    Text(line.detail)
                        .foregroundStyle(mute)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .text(tokens, MachinesMetrics.detailFont, leading: MachinesMetrics.detailLeading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            HStack(spacing: MachinesMetrics.moreSpacing) {
                HStack(spacing: MachinesMetrics.stateSpacing) {
                    Circle()
                        .fill(Color(nsColor: StatusBarLook.toneColor(line.state.tone)))
                        .frame(width: MachinesMetrics.stateDot, height: MachinesMetrics.stateDot)
                    Text(verbatim: line.state.word + time)
                        .foregroundStyle(Color(tokens.soft))
                        .monospacedDigit()
                        .lineLimit(1)
                        .text(tokens, MachinesMetrics.stateFont)
                }
                .fixedSize()
                .help(line.state.sentence + time)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(line.state.sentence + time)
                MachinesMoreButton(tokens: tokens, name: line.name, action: openMenu)
                    .accessibilityIdentifier("machines.more.\(line.id)")
            }
            .padding(.trailing, -MachinesMetrics.moreTuck)
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
        .accessibilityIdentifier(MachinesPageRows.host(line.id))
    }
}

/// The "…" of a row: a quiet square button, lit under the pointer, that opens its menu under it.
private struct MachinesMoreButton: View {
    let tokens: StyleTokens
    let name: String
    let action: (NSView?) -> Void
    @State private var anchor = MachinesAnchor()
    @State private var hovered = false

    var body: some View {
        Button {
            action(anchor.view)
        } label: {
            MachineGlyph.more.view(size: MachinesMetrics.moreGlyph, color: Color(hovered ? tokens.text : tokens.soft))
                .frame(width: MachinesMetrics.more, height: MachinesMetrics.more)
                .background(RoundedRectangle(cornerRadius: MachinesMetrics.moreRadius).fill(hovered ? tokens.tintShade : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(MachinesAnchorView(anchor: anchor))
        .onHover { hovered = $0 }
        .help("Actions for \(name)")
        .accessibilityLabel("Actions for \(name)")
    }
}

/// "Add a phone" and "Add a machine…", as the web's buttons; with `found`, only those that the search found.
private struct MachinesButtons: View {
    @ObservedObject var model: SettingsModel
    let feed: MachinesFeed?
    let found: Set<String>?
    @State private var phoneAnchor = MachinesAnchor()

    var body: some View {
        let tokens = model.tokens
        let phone = found?.contains(MachinesPageRows.addPhone) ?? true
        let machine = found?.contains(MachinesPageRows.addMachine) ?? true
        if phone || machine {
            HStack(spacing: SettingsMetrics.buttonSpacing) {
                if phone {
                    MachinesButton(tokens: tokens, title: "Add a phone", on: feed?.canAddPhone ?? false) {
                        feed?.addPhone(under: phoneAnchor.view)
                    }
                    .background(MachinesAnchorView(anchor: phoneAnchor))
                    .help(feed?.canAddPhone ?? false ? "Pair an iPhone with a machine that stays on" : "Connect to a machine to add a phone")
                    .accessibilityIdentifier(MachinesPageRows.addPhone)
                    .settingsRow(MachinesPageRows.addPhone, model: model, outset: false)
                }
                if machine {
                    MachinesButton(tokens: tokens, title: "Add a machine…", on: feed != nil) { feed?.addMachine() }
                        .help("Install Bastion on a Mac or a Linux machine over SSH")
                        .accessibilityIdentifier(MachinesPageRows.addMachine)
                        .settingsRow(MachinesPageRows.addMachine, model: model, outset: false)
                }
            }
            .padding(.top, found == nil ? MachinesMetrics.buttonsTop : SettingsMetrics.rowPadding)
            .padding(.bottom, found == nil ? 0 : SettingsMetrics.rowPadding)
        }
    }
}

/// The web's `Button`: white at 0.08, at 0.12 under the pointer.
private struct MachinesButton: View {
    let tokens: StyleTokens
    let title: String
    let on: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(tokens.ui(MachinesMetrics.buttonFont))
                .foregroundStyle(Color(tokens.text))
                .padding(.horizontal, SettingsMetrics.buttonPadding)
                .frame(height: SettingsMetrics.buttonHeight)
                .background(
                    RoundedRectangle(cornerRadius: SettingsMetrics.buttonRadius)
                        .fill(Color(SettingsMetrics.white, alpha: hovered && on ? MachinesMetrics.buttonHoverAlpha : MachinesMetrics.buttonAlpha)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!on)
        .opacity(on ? 1 : SettingsMetrics.offAlpha)
        .onHover { hovered = $0 }
    }
}

/// The view under a button that a menu opens under.
@MainActor
final class MachinesAnchor {
    weak var view: NSView?
}

private struct MachinesAnchorView: NSViewRepresentable {
    let anchor: MachinesAnchor

    func makeNSView(context: Context) -> NSView {
        let view = FlippedView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        anchor.view = view
    }

    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
