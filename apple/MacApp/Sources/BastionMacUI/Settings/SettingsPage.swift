import Combine
import BastionKit
import SwiftUI

// Card A931. The pages of the Settings window: the web's sections
// (testing-ui/app/variants/v11-settings.ts, `sectionGroups`), each described
// once in its own file under `Pages/`, which the card that builds it owns.
// The window takes the sidebar, the search and the page in front from here.

/// Card A944. The values of a page, which "Restore the defaults" puts back, as the web's button resets every
/// setting. Each page's store (`AppearanceSettings`, `ChatSettings`, …) gives these in its page's file.
@MainActor
protocol SettingsStore: AnyObject {
    /// True when a value differs from its default: "Restore the defaults" is on.
    var isChanged: Bool { get }
    /// Every value back to its default, each change told as a change on the page is.
    func restore()
    /// Fires before each change, as an `ObservableObject`'s: the window draws "Restore the defaults" again.
    var objectWillChange: ObservableObjectPublisher { get }
}

/// A section of the Settings window, as the web names it (`SectionId`).
public enum SettingsPageID: String, CaseIterable, Sendable {
    case account, usage, appearance, theme
    case statusBar = "statusbar"
    case chat, editor, terminal, notifications, approvals, projects, agents
    /// Card A1801. The Vault: every key Bastion needs, after Agents (CONTRACTS-18.md 6.1).
    case vault
    /// Part 23. "Voice", after the Vault that holds its providers (CONTRACTS-23.md 1.1).
    case voice
    case machines
    /// Card A1204. "Files and logs", after Machines (CONTRACTS-12.md 10.5).
    case files
    /// Part 20. "Network", after Files and logs (CONTRACTS-8.md 20.4).
    case network
    case shortcuts
}

/// One page of the Settings window: its place in the sidebar, the rows that
/// the search finds, and what it draws. A page that its card has not built
/// yet is described with its words alone (`isBuilt` false): the sidebar and
/// the search leave it out.
struct SettingsPage: Identifiable, Sendable {
    /// One row of a page, by its words: what the window's search reads (with
    /// the page's name), and what the command bar lists as "Category: Label".
    struct Row: Identifiable, Hashable, Sendable {
        /// Unique in the window, as `theme.depth`.
        let id: String
        let label: String
        var description: String?
        /// More words that find it.
        var keywords = ""
        /// Assigned shortcut caps, kept with the search words from the same menu snapshot.
        var keys: [String] = []
    }

    let id: SettingsPageID
    /// Its name in the sidebar, over its page and over its rows in the results.
    let label: String
    let glyph: SettingsGlyph
    /// The word before the colon of its rows in the command bar, as "Theme: Depth".
    let category: String
    /// False until its card builds it.
    var isBuilt: Bool
    /// Its rows, in the page's order.
    let rows: @MainActor @Sendable (SettingsModel) -> [Row]
    /// The page, right of the sidebar. Most pages put their content in a `SettingsPane`.
    let view: @MainActor @Sendable (SettingsModel) -> AnyView
    /// Some of its rows, as the results of a search show them under the page's name.
    let results: @MainActor @Sendable (SettingsModel, [Row]) -> AnyView
    /// Card A944. The values the page shows, for "Restore the defaults"; nil for a page that keeps none (the
    /// Theme page's are the window's own `StyleModel`).
    let store: @MainActor @Sendable (SettingsModel) -> (any SettingsStore)?

    /// A built page.
    init(
        id: SettingsPageID, label: String, glyph: SettingsGlyph, category: String,
        rows: @escaping @MainActor @Sendable (SettingsModel) -> [Row],
        view: @escaping @MainActor @Sendable (SettingsModel) -> AnyView,
        results: @escaping @MainActor @Sendable (SettingsModel, [Row]) -> AnyView,
        store: @escaping @MainActor @Sendable (SettingsModel) -> (any SettingsStore)? = { _ in nil }
    ) {
        self.id = id
        self.label = label
        self.glyph = glyph
        self.category = category
        self.isBuilt = true
        self.rows = rows
        self.view = view
        self.results = results
        self.store = store
    }

    /// A page not built yet: no rows, and a page with its title alone.
    init(id: SettingsPageID, label: String, glyph: SettingsGlyph, category: String) {
        self.init(
            id: id, label: label, glyph: glyph, category: category, rows: { _ in [] },
            view: { model in AnyView(SettingsPane(model: model, title: label) { EmptyView() }) },
            results: { _, _ in AnyView(EmptyView()) })
        isBuilt = false
    }

    /// Every page, in the web's four groups and order. The sidebar draws a line between two groups.
    static let groups: [[SettingsPage]] = [
        [.account, .usage],
        [.appearance, .theme, .statusBar, .chat, .editor, .terminal, .notifications, .approvals],
        [.projects, .agents, .vault, .voice, .machines, .files, .network],
        [.shortcuts],
    ]
}

/// A page as the web's dialog draws one: its title (and a note after it),
/// then its content, the whole page scrolling under the window's header.
struct SettingsPane<Content: View>: View {
    @ObservedObject var model: SettingsModel
    let title: String
    var note: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        SettingsScroll(model: model) {
            VStack(alignment: .leading, spacing: 0) {
                SettingsTitle(title: title, note: note, tokens: model.tokens)
                content()
            }
            .padding(.top, SettingsMetrics.pageTop)
            .padding(.bottom, SettingsMetrics.pageBottom)
            .page()
        }
    }
}

/// Card A960. The scroll view of a page: it brings the flashed row (`SettingsModel.flash`, a view with that `.id`)
/// into view, centered, when the page shows and when the flash changes, once the page is drawn.
struct SettingsScroll<Content: View>: View {
    @ObservedObject var model: SettingsModel
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView { content() }
                .onAppear { scroll(proxy) }
                .onChange(of: model.flashes) { scroll(proxy) }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        guard let row = model.flash else { return }
        // The next turn: the page's rows are laid out by then.
        let visit = model.flashes
        DispatchQueue.main.async {
            guard visit == model.flashes, model.flash == row else { return }
            proxy.scrollTo(row, anchor: .center)
        }
    }
}

/// The title of a page or of the results (`flex items-baseline gap-2 pb-3`): 15 medium, and a quiet note.
struct SettingsTitle: View {
    let title: String
    var note: String?
    let tokens: StyleTokens

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: SettingsMetrics.titleSpacing) {
            Text(title).foregroundStyle(Color(tokens.text)).text(tokens, SettingsMetrics.pageTitleFont, .medium)
            if let note {
                Text(note).foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.noteFont)
            }
        }
        .padding(.bottom, SettingsMetrics.titleBottom)
        .accessibilityAddTraits(.isHeader)
    }
}
