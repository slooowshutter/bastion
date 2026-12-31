import AppKit
import BastionKit
import SwiftUI

// Card A906. The Theme page of the Settings window, as the web's (v11-palette.tsx,
// `ThemeSection`): the header with "Reset to defaults", the window in small
// (`ThemePreview`), the grid of themes and the rows of `ThemeRow`. Card A931
// moved it here, unchanged, as the first page of `SettingsPage`. Part 22, card
// A2208: the group "Code colors" after the theme's rows.

extension SettingsPage {
    static let theme = SettingsPage(
        id: .theme, label: "Theme", glyph: .swatchBook, category: "Theme",
        rows: { _ in
            // Every row, also one that the split hides: the search finds it, as on the web.
            ThemeRow.all.map { SettingsPage.Row(id: $0.id, label: $0.label, description: $0.description, keywords: $0.keywords) }
        },
        view: { model in AnyView(ThemePageView(model: model)) },
        results: { model, found in
            let ids = Set(found.map(\.id))
            return AnyView(ThemeRowList(model: model, rows: ThemeRow.all.filter { ids.contains($0.id) }, headings: false))
        })
}

/// The Theme page: the header and the window in small stay at the top while the rows scroll under them.
private struct ThemePageView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        let tokens = model.tokens
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: SettingsMetrics.titleSpacing) {
                    Text("Theme").font(tokens.ui(SettingsMetrics.pageTitleFont, .medium)).foregroundStyle(Color(tokens.text))
                    Text(model.themeSummary).font(tokens.ui(SettingsMetrics.noteFont)).foregroundStyle(Color(tokens.soft))
                        .lineLimit(1).help(model.themeSummary)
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
            SettingsScroll(model: model) {
                ThemeRowList(model: model, rows: model.rows + model.codeRows, headings: true)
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
        .help(on ? "\(model.theme.name) as it was made, and the code colors as their scheme has them" : "Nothing is changed on this page")
    }
}

/// Rows under the headings of their groups.
struct ThemeRowList: View {
    @ObservedObject var model: SettingsModel
    let rows: [ThemeRow]
    let headings: Bool

    private func reset(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: label).text(model.tokens, SettingsMetrics.noteFont)
                .foregroundStyle(Color(model.tokens.soft))
        }
        .buttonStyle(.plain)
        .disabled(model.style.previewID != nil)
    }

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
                    SettingsHeading(title: name, tokens: model.tokens) {
                        if group.rows.first?.field == .codePreset {
                            if !model.style.settings.codeColors.isEmpty {
                                reset("Reset code colors") { model.style.resetCodeOverrides() }
                                    .help("Use the selected code preset’s colors")
                            }
                        } else if model.isChanged(theme: model.theme.id) {
                            let theme = model.theme
                            reset("Reset \(theme.name)") { model.resetAppearance(of: theme.id) }
                                .help("Reset panels and colors for \(theme.name)")
                        }
                    }
                }
                ForEach(group.rows) { row in
                    ThemeRowView(model: model, row: row).settingsRow(row.id, model: model)
                }
            }
        }
    }
}

/// One row: its name and what it does on the left, the way back to the theme's own value, its control on the right.
private struct ThemeRowView: View {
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
                    if let description = row.description, case .code = row.field {
                        // Card A2208: a code color shows its own example in its color, in the code face, as the editor will.
                        let size = CodeColorsMetrics.exampleFont
                        Text(description)
                            .foregroundStyle(Color(RGB(hex: model.value(of: row.field)) ?? tokens.soft))
                            .fixedSize(horizontal: false, vertical: true)
                            .font(tokens.mono(size))
                            .leading(size * CodeColorsMetrics.exampleLeading, font: tokens.monoFont(size))
                            .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                            .padding(.top, SettingsMetrics.descriptionGap)
                    } else if let description = row.description {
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
                        .help(row.field.isCode ? "Back to the code colors" : "Back to the theme's own")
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
                ThemeSwatch(look: Quiet.look(for: theme, custom: model.style.settings.customs[theme.id] ?? ThemeCustom(), light: model.tokens.isLight))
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
