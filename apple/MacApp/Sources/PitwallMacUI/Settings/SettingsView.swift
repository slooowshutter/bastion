import AppKit
import PitwallKit
import SwiftUI

// Card A906. The Settings window of Graphite Dock (v11), as the web's
// (v11-palette.tsx, `SettingsDialog`): the header, the search and the
// sections down the side, the page on the right. Only the Theme section is
// built: the others come with their features.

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
                    if let found = model.found {
                        ScrollView { SettingsResults(model: model, found: found).page() }
                    } else {
                        ThemePage(model: model)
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

            // The one section built so far. It is the page in front unless a search shows its results.
            let on = model.found == nil
            Button {
                model.query = ""
            } label: {
                HStack(spacing: SettingsMetrics.sectionSpacing) {
                    SettingsGlyph.swatchBook.view(size: SettingsMetrics.sectionGlyph, color: Color(on ? tokens.text : tokens.soft))
                    Text("Theme").font(tokens.ui(SettingsMetrics.sectionFont)).foregroundStyle(Color(tokens.text))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, SettingsMetrics.sectionPadding)
                .frame(height: SettingsMetrics.sectionHeight)
                .background(RoundedRectangle(cornerRadius: SettingsMetrics.sectionRadius).fill(on ? tokens.pressShade : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])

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
            .help(model.hasChanges ? "Every theme as it was made" : "No theme is changed")
        }
        .padding(SettingsMetrics.sidePadding)
        .frame(width: SettingsMetrics.side)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .trailing) {
            Rectangle().fill(model.tokens.lineShade).frame(width: SettingsMetrics.line)
        }
    }
}

/// The Theme page: the header and the window in small stay at the top while the rows scroll under them.
private struct ThemePage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        let tokens = model.tokens
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: SettingsMetrics.titleSpacing) {
                    Text("Theme").font(tokens.ui(SettingsMetrics.pageTitleFont, .medium)).foregroundStyle(Color(tokens.text))
                    Text(model.headerNote).font(tokens.ui(SettingsMetrics.noteFont)).foregroundStyle(Color(tokens.soft))
                    Spacer(minLength: 0)
                    ResetButton(model: model)
                }
                .frame(height: SettingsMetrics.titleRow)
                .padding(.bottom, SettingsMetrics.titleBottom)
                ThemePreview(tokens: tokens)
            }
            .padding(.top, SettingsMetrics.pageTop)
            .padding(.bottom, SettingsMetrics.previewBottom)
            .page()
            .zIndex(1)
            ScrollView {
                SettingsRows(model: model, rows: model.rows, headings: true)
                    .padding(.bottom, SettingsMetrics.pageBottom)
                    .page()
            }
        }
    }
}

/// "Reset to defaults": the theme in front as it was made. Off while it has no change.
private struct ResetButton: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        let tokens = model.tokens
        let on = model.isChanged
        Button {
            model.resetTheme()
        } label: {
            HStack(spacing: SettingsMetrics.buttonSpacing) {
                SettingsGlyph.rotateCcw.view(size: SettingsMetrics.resetGlyph, color: Color(tokens.soft))
                Text("Reset to defaults").font(tokens.ui(SettingsMetrics.buttonFont)).foregroundStyle(Color(tokens.text))
            }
            .padding(.horizontal, SettingsMetrics.buttonPadding)
            .frame(height: SettingsMetrics.buttonHeight)
            .background(RoundedRectangle(cornerRadius: SettingsMetrics.buttonRadius).fill(tokens.tintShade))
            .innerRing(tokens.lineShade, radius: SettingsMetrics.buttonRadius)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!on)
        .opacity(on ? 1 : SettingsMetrics.offAlpha)
        .help(on ? "\(model.theme.name) as it was made" : "Nothing is changed on this page")
    }
}

/// The results of a search: how many rows hold the words, then those rows under their section.
private struct SettingsResults: View {
    @ObservedObject var model: SettingsModel
    let found: [ThemeRow]

    var body: some View {
        let tokens = model.tokens
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: SettingsMetrics.titleSpacing) {
                Text("Results").foregroundStyle(Color(tokens.text)).text(tokens, SettingsMetrics.pageTitleFont, .medium)
                Text(model.resultsNote).foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.noteFont)
            }
            .padding(.bottom, SettingsMetrics.titleBottom)
            if found.isEmpty {
                Text(SettingsModel.emptyHint)
                    .foregroundStyle(Color(tokens.soft))
                    .text(tokens, SettingsMetrics.emptyFont)
                    .padding(.top, SettingsMetrics.emptyTop)
            } else {
                SettingsHeading(title: "Theme", tokens: tokens, first: true) {
                    Button("Open Theme") { model.query = "" }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color(tokens.soft))
                        .text(tokens, SettingsMetrics.noteFont)
                }
                SettingsRows(model: model, rows: found, headings: false)
            }
        }
        .padding(.top, SettingsMetrics.pageTop)
        .padding(.bottom, SettingsMetrics.pageBottom)
    }
}

/// A heading inside a page, with something on its right.
private struct SettingsHeading<Aside: View>: View {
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

/// Rows under the headings of their groups.
private struct SettingsRows: View {
    @ObservedObject var model: SettingsModel
    let rows: [ThemeRow]
    let headings: Bool

    /// The rows in runs of one group, in order.
    private var groups: [(name: String?, rows: [ThemeRow])] {
        var groups: [(name: String?, rows: [ThemeRow])] = []
        for row in rows {
            if let last = groups.indices.last, groups[last].name == row.group {
                groups[last].rows.append(row)
            } else {
                groups.append((row.group, [row]))
            }
        }
        return groups
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                if headings, let name = group.name {
                    SettingsHeading(title: name, tokens: model.tokens) { EmptyView() }
                }
                ForEach(group.rows) { row in
                    SettingsRow(model: model, row: row)
                }
            }
        }
    }
}

/// One row: its name and what it does on the left, the way back to the theme's own value, its control on the right.
private struct SettingsRow: View {
    @ObservedObject var model: SettingsModel
    let row: ThemeRow

    var body: some View {
        let tokens = model.tokens
        if row.control == .themes {
            ThemeGrid(model: model)
                .padding(.vertical, SettingsMetrics.rowPadding)
        } else {
            HStack(spacing: SettingsMetrics.rowSpacing) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(row.label)
                        .foregroundStyle(Color(tokens.text))
                        .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                    if let description = row.description {
                        Text(description)
                            .foregroundStyle(Color(tokens.soft))
                            .fixedSize(horizontal: false, vertical: true)
                            .text(tokens, SettingsMetrics.descriptionFont)
                            .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                            .padding(.top, SettingsMetrics.descriptionGap)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                ZStack {
                    if model.isChanged(row.field) {
                        Button {
                            model.set(row.field, to: nil)
                        } label: {
                            SettingsGlyph.rotateCcw.view(size: SettingsMetrics.resetGlyph, color: Color(tokens.soft))
                                .frame(width: SettingsMetrics.resetSlot, height: SettingsMetrics.resetSlot)
                                .contentShape(RoundedRectangle(cornerRadius: SettingsMetrics.resetRadius))
                        }
                        .buttonStyle(.plain)
                        .help("Back to the theme's own")
                        .accessibilityLabel("Reset \(row.label)")
                    }
                }
                .frame(width: SettingsMetrics.resetSlot)
                .padding(.trailing, -SettingsMetrics.resetSlotTuck)
                control
            }
            .padding(.vertical, SettingsMetrics.rowPadding)
        }
    }

    @ViewBuilder private var control: some View {
        let tokens = model.tokens
        let value = model.value(of: row.field)
        switch row.control {
        case .segmented:
            SegmentedControl(choices: row.choices, value: value, label: row.label, tokens: tokens) { model.set(row.field, to: $0) }
        case .slider:
            StepSlider(choices: row.choices, value: value, label: row.label, valueLabel: row.label(of: value), tokens: tokens) { model.set(row.field, to: $0) }
        case .menu:
            MenuField(choices: row.choices, value: value, label: row.label, tokens: tokens) { model.set(row.field, to: $0) }
        case .toggle:
            SettingsSwitch(on: value == "true", label: row.label) { model.set(row.field, to: $0 ? "true" : "false") }
        case .color:
            ColorField(value: value, label: row.label, tokens: tokens, onPick: { model.pickColor(for: row.field) }, onCommit: { model.set(row.field, to: $0) })
        case .themes:
            EmptyView()
        }
    }
}

/// Every theme as a card, four across: its drawing, its name under it. The theme in front is outlined in
/// its accent; a click puts a theme in front.
private struct ThemeGrid: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        let tokens = model.tokens
        let columns = SettingsMetrics.gridColumns
        let themes = Themes.all
        let rows = stride(from: 0, to: themes.count, by: columns).map { Array(themes[$0..<min($0 + columns, themes.count)]) }
        VStack(alignment: .leading, spacing: SettingsMetrics.gridSpacingY) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: SettingsMetrics.gridSpacingX) {
                    ForEach(row) { theme in
                        ThemeCard(model: model, theme: theme, tokens: tokens)
                    }
                    ForEach(row.count..<columns, id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Theme")
    }
}

private struct ThemeCard: View {
    @ObservedObject var model: SettingsModel
    let theme: ThemeDef
    let tokens: StyleTokens

    var body: some View {
        let on = theme.id == model.theme.id
        let changed = model.isChanged(theme: theme.id)
        Button {
            model.set(.preset, to: theme.id)
        } label: {
            VStack(alignment: .leading, spacing: SettingsMetrics.cardNameTop) {
                ThemeSwatch(look: ThemeLook(theme, custom: model.style.settings.customs[theme.id] ?? ThemeCustom()))
                    .padding(SettingsMetrics.cardPadding)
                    .ring(
                        on ? Color(tokens.accent) : tokens.lineShade, width: on ? SettingsMetrics.cardOutlineOn : SettingsMetrics.cardOutline,
                        radius: SettingsMetrics.cardRadius)
                HStack(spacing: SettingsMetrics.cardNameSpacing) {
                    Text(theme.name)
                        .foregroundStyle(Color(on ? tokens.text : tokens.soft))
                        .lineLimit(1)
                        .text(tokens, SettingsMetrics.cardNameFont)
                    if changed {
                        Text("Changed").foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.cardChangedFont)
                    }
                }
                .padding(.horizontal, SettingsMetrics.cardNameInset)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .help(theme.note)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(on ? .isSelected : [])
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
            Text("Every theme goes back to how it was made, and all your changes to them go.")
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
