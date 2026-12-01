import AppKit
import BastionKit
import SwiftUI

// Card A906. The Settings window of Graphite Dock (v11), as the web's
// (v11-palette.tsx, `SettingsDialog`): the header, the search and the
// sections down the side, the page on the right. Card A931: the sections are
// the built pages of `SettingsPage`, each drawn by its own file in `Pages/`.

/// The content of the Settings window, in the theme in front.
struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    /// A picture of the window has no buttons of its own: it gets the web's three lights.
    let drawsLights: Bool
    let close: () -> Void

    var body: some View {
        let tokens = model.tokens
        VStack(spacing: 0) {
            SettingsHeader(tokens: tokens, drawsLights: drawsLights)
            HStack(spacing: 0) {
                SettingsSide(model: model)
                Group {
                    if let results = model.results {
                        ScrollView { SettingsResults(model: model, results: results).page() }
                    } else {
                        model.current.view(model)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(tokens.sheet))
        // The header goes under the clear title bar, with the window's buttons in it.
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $model.confirmingRestore) {
            RestoreQuestion(model: model)
        }
        .onExitCommand(perform: close)
    }
}

extension View {
    /// The width and the margins of the page (`max-w-[720px] px-6`), from the left of the pane.
    func page() -> some View {
        padding(.horizontal, SettingsMetrics.pageInset)
            .frame(maxWidth: SettingsMetrics.pageWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The header: "Settings", after the window's buttons, and a line under it.
private struct SettingsHeader: View {
    let tokens: StyleTokens
    let drawsLights: Bool

    var body: some View {
        Text("Settings")
            .font(tokens.ui(SettingsMetrics.titleFont, .medium))
            .foregroundStyle(Color(tokens.text))
            .padding(.leading, DockMetrics.titleLead)
            .frame(maxWidth: .infinity, minHeight: SettingsMetrics.header, maxHeight: SettingsMetrics.header, alignment: .leading)
            .overlay(alignment: .leading) {
                if drawsLights {
                    ZStack(alignment: .leading) {
                        ForEach(Array(DockMetrics.lights.enumerated()), id: \.offset) { index, light in
                            Circle().fill(Color(light))
                                .frame(width: DockMetrics.lightsSize, height: DockMetrics.lightsSize)
                                .offset(x: DockMetrics.lightsLead + CGFloat(index) * DockMetrics.lightsSpacing)
                        }
                    }
                }
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(tokens.lineShade).frame(height: SettingsMetrics.line)
            }
    }
}

/// The side: the search, the sections, and "Restore the defaults" at the foot.
private struct SettingsSide: View {
    @ObservedObject var model: SettingsModel
    @FocusState private var searching: Bool

    var body: some View {
        let tokens = model.tokens
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: SettingsMetrics.searchSpacing) {
                SettingsGlyph.search.view(size: SettingsMetrics.searchGlyph, color: Color(tokens.soft))
                TextField("", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(tokens.ui(SettingsMetrics.searchFont))
                    .foregroundStyle(Color(tokens.text))
                    .focused($searching)
                    .background(alignment: .leading) {
                        if model.query.isEmpty {
                            Text("Search").font(tokens.ui(SettingsMetrics.searchFont)).foregroundStyle(Color(tokens.soft)).allowsHitTesting(false)
                        }
                    }
                    .accessibilityLabel("Search settings")
            }
            .padding(.horizontal, SettingsMetrics.searchPadding)
            .frame(height: SettingsMetrics.searchHeight)
            .background(RoundedRectangle(cornerRadius: SettingsMetrics.searchRadius).fill(tokens.tintShade))
            .innerRing(searching ? Color(SettingsMetrics.white, alpha: SettingsMetrics.searchFocusAlpha) : .clear, radius: SettingsMetrics.searchRadius)
            .padding(.bottom, SettingsMetrics.searchBottom)

            // The built pages, a line between two groups. The page in front is lit unless a search shows its results.
            // In a window shorter than they are, their foot is cut, so the window and the page keep their size.
            // ponytail: cut, not scrolled: the page's scroll must stay the window's only one; scroll if pages grow.
            let front = model.query.isEmpty ? model.current.id : nil
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(model.sidebar.enumerated()), id: \.offset) { index, group in
                    if index > 0 {
                        Rectangle().fill(tokens.lineShade)
                            .frame(height: SettingsMetrics.line)
                            .padding(.horizontal, SettingsMetrics.groupLineInset)
                            .padding(.vertical, SettingsMetrics.groupLineSpacing)
                    }
                    ForEach(group) { page in
                        SectionButton(model: model, page: page, on: page.id == front)
                    }
                }
            }
            .frame(minHeight: 0, alignment: .top)
            .clipped()

            Spacer(minLength: 0)

            Button {
                model.confirmingRestore = true
            } label: {
                HStack {
                    Text("Restore the defaults").font(tokens.ui(SettingsMetrics.restoreFont))
                    Spacer(minLength: 0)
                    SettingsGlyph.rotateCcw.view(size: SettingsMetrics.resetGlyph, color: Color(tokens.soft))
                }
                .foregroundStyle(Color(tokens.soft))
                .padding(.horizontal, SettingsMetrics.sectionPadding)
                .frame(height: SettingsMetrics.sectionHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!model.hasChanges)
            .opacity(model.hasChanges ? 1 : SettingsMetrics.offAlpha)
            .help(model.hasChanges ? "Every setting back to its default" : "Nothing is changed")
        }
        .padding(SettingsMetrics.sidePadding)
        .frame(width: SettingsMetrics.side)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .trailing) {
            Rectangle().fill(model.tokens.lineShade).frame(width: SettingsMetrics.line)
        }
    }
}

/// A section of the side: its glyph and its name. A click shows its page.
private struct SectionButton: View {
    @ObservedObject var model: SettingsModel
    let page: SettingsPage
    let on: Bool

    var body: some View {
        let tokens = model.tokens
        Button {
            model.page = page.id
            model.query = ""
        } label: {
            HStack(spacing: SettingsMetrics.sectionSpacing) {
                page.glyph.view(size: SettingsMetrics.sectionGlyph, color: Color(on ? tokens.text : tokens.soft))
                Text(page.label).font(tokens.ui(SettingsMetrics.sectionFont)).foregroundStyle(Color(tokens.text))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, SettingsMetrics.sectionPadding)
            .frame(height: SettingsMetrics.sectionHeight)
            .background(RoundedRectangle(cornerRadius: SettingsMetrics.sectionRadius).fill(on ? tokens.pressShade : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The results of a search: how many rows hold the words, then those rows under their page, each page's
/// rows drawn as its page draws them.
private struct SettingsResults: View {
    @ObservedObject var model: SettingsModel
    let results: [(page: SettingsPage, rows: [SettingsPage.Row])]

    var body: some View {
        let tokens = model.tokens
        VStack(alignment: .leading, spacing: 0) {
            SettingsTitle(title: "Results", note: model.resultsNote, tokens: tokens)
            if results.isEmpty {
                Text(SettingsModel.emptyHint)
                    .foregroundStyle(Color(tokens.soft))
                    .text(tokens, SettingsMetrics.emptyFont)
                    .padding(.top, SettingsMetrics.emptyTop)
            } else {
                ForEach(Array(results.enumerated()), id: \.element.page.id) { index, found in
                    SettingsHeading(title: found.page.label, tokens: tokens, first: index == 0) {
                        Button("Open \(found.page.label)") {
                            model.page = found.page.id
                            model.query = ""
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color(tokens.soft))
                        .text(tokens, SettingsMetrics.noteFont)
                    }
                    found.page.results(model, found.rows)
                }
            }
        }
        .padding(.top, SettingsMetrics.pageTop)
        .padding(.bottom, SettingsMetrics.pageBottom)
    }
}

/// A heading inside a page, with something on its right.
struct SettingsHeading<Aside: View>: View {
    let title: String
    let tokens: StyleTokens
    var first = false
    @ViewBuilder var aside: () -> Aside

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: SettingsMetrics.titleSpacing) {
            Text(title).foregroundStyle(Color(tokens.text)).text(tokens, SettingsMetrics.headingFont, .medium)
            Spacer(minLength: 0)
            aside()
        }
        .padding(.top, first ? 0 : SettingsMetrics.headingTop)
        .padding(.bottom, SettingsMetrics.headingBottom)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The question before "Restore the defaults", as a sheet of the window.
struct RestoreQuestion: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        let tokens = model.tokens
        VStack(alignment: .leading, spacing: 0) {
            Text("Restore the defaults?")
                .font(tokens.ui(SettingsMetrics.titleFont, .medium))
                .foregroundStyle(Color(tokens.text))
            Text("Every setting goes back to its default, and every theme to how it was made.")
                .font(tokens.ui(SettingsMetrics.confirmTextFont))
                .foregroundStyle(Color(tokens.soft))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, SettingsMetrics.confirmTextTop)
            HStack(spacing: SettingsMetrics.buttonSpacing) {
                Spacer(minLength: 0)
                answer("Cancel", tokens: tokens, main: false) { model.confirmingRestore = false }
                    .keyboardShortcut(.cancelAction)
                answer("Restore", tokens: tokens, main: true) { model.restoreDefaults() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, SettingsMetrics.confirmButtonsTop)
        }
        .padding(SettingsMetrics.confirmPadding)
        .frame(width: SettingsMetrics.confirmWidth)
        .background(Color(tokens.sheet))
        .environment(\.colorScheme, .dark)
    }

    /// A button of the question. The one that Return presses is in the blue of the window's switches.
    private func answer(_ title: String, tokens: StyleTokens, main: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(tokens.ui(SettingsMetrics.confirmTextFont, main ? .medium : .regular))
                .foregroundStyle(main ? Color(SettingsMetrics.white) : Color(tokens.text))
                .padding(.horizontal, SettingsMetrics.buttonPadding)
                .frame(height: SettingsMetrics.buttonHeight)
                .background(
                    RoundedRectangle(cornerRadius: SettingsMetrics.buttonRadius)
                        .fill(main ? Color(SettingsMetrics.blue) : Color(SettingsMetrics.white, alpha: SettingsMetrics.confirmButtonAlpha))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
