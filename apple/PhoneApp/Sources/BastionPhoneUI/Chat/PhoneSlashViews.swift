import SwiftUI

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.ChatsSheet
private typealias Z = PhoneTheme.Composer

extension PhoneSlashMenu {
    func handle(_ key: KeyEquivalent, modifiers: EventModifiers, keepText: () -> Void,
                choose: (PhoneSlashCommand) -> Void) -> KeyPress.Result {
        guard modifiers.isDisjoint(with: [.shift, .control, .command, .option]) else { return .ignored }
        if key == .escape { keepText() }
        else if key == .return, let first { choose(first) }
        else { return .ignored }
        return .handled
    }
}

struct PhoneSlashList: View {
    let menu: PhoneSlashMenu
    let height: CGFloat
    let choose: (PhoneSlashCommand) -> Void
    let keepText: () -> Void

    var body: some View {
        let available = height > 0 ? height * PhoneTheme.ChiefStrip.tallest : nil
        VStack(spacing: 0) {
            ViewThatFits(in: .vertical) {
                rows.fixedSize(horizontal: false, vertical: true)
                ScrollView { rows }
            }
            .frame(minHeight: min(available ?? S.rowHeight, S.rowHeight))
            Button("Use as text", action: keepText)
                .phoneFont(S.actionSize, .medium)
                .foregroundStyle(C.accent)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .accessibilityHint("Keep typing a prompt for the agent")
                .accessibilityIdentifier("composer.slash.text")
                .keyboardShortcut(.cancelAction)
                .buttonStyle(PhonePlainStyle())
        }
        .frame(maxHeight: available)
        .background(C.surface, in: RoundedRectangle(cornerRadius: Z.radius))
        .padding(.horizontal, Z.side)
        .padding(.bottom, Z.bottom)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("composer.slash")
        .accessibilityAction(.escape) { keepText() }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(menu.rows) { row in
                Button { choose(row.command) } label: {
                    HStack(spacing: S.gap) {
                        Image(systemName: row.command.symbol)
                            .phoneFont(S.actionSize)
                            .foregroundStyle(C.soft)
                            .frame(width: S.chipHeight, height: S.chipHeight)
                            .background(C.raised, in: RoundedRectangle(cornerRadius: S.rowRadius))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: S.gap) { heading(row) }.fixedSize()
                                VStack(alignment: .leading, spacing: 0) { heading(row) }
                            }
                            if !row.detail.isEmpty {
                                Text(verbatim: row.detail)
                                    .phoneFont(S.subSize)
                                    .foregroundStyle(C.soft)
                                    .lineLimit(2)
                            }
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, S.gap)
                    .padding(.vertical, S.gap / 2)
                    .frame(minHeight: S.rowHeight)
                    .background(row.command == menu.first ? C.raised : Color.clear, in: RoundedRectangle(cornerRadius: S.rowRadius))
                    .contentShape(Rectangle())
                }
                .disabled(!row.enabled)
                .keyboardShortcut(row.command == menu.first ? .defaultAction : nil)
                .opacity(row.enabled ? 1 : PhoneTheme.Talks.dimmed)
                .accessibilityLabel(Text(verbatim: row.command.word + ", " + row.title))
                .accessibilityValue(Text(verbatim: row.detail))
                .accessibilityIdentifier("composer.slash." + row.id)
            }
        }
        .buttonStyle(PhonePlainStyle())
    }

    @ViewBuilder private func heading(_ row: PhoneSlashMenu.Row) -> some View {
        Text(row.command.word).phoneFont(S.actionSize, .semibold, mono: true).foregroundStyle(C.accent)
        Text(verbatim: row.title).phoneFont(S.actionSize, .medium).foregroundStyle(C.text)
    }
}

struct PhoneSlashSheet: Identifiable {
    enum Kind { case changes, model }
    let id: Kind
    let target: PhoneSlashTarget
}

/// Use the host lists of this conversation. Changing agents belongs to the
/// separate new-chat flow and is never implicit here.
struct PhoneSlashModels: View {
    let choices: PhoneChoices
    let values: ChatValues
    let choose: (PhoneChoice, Bool) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Model and effort").phoneFont(S.sheetTitleSize, .semibold).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") { dismiss() }
                    .frame(minHeight: PhoneTheme.Metric.tap)
            }
            .padding(.horizontal, PhoneTheme.Metric.side)
            List {
                section(choices.currentAgentName.isEmpty ? "Model" : choices.currentAgentName,
                        rows: choices.models, selected: values.modelID, model: true)
                section("Effort", rows: choices.efforts, selected: values.effortID, model: false)
            }
            .scrollContentBackground(.hidden)
        }
        .foregroundStyle(C.text)
        .background(C.bg)
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("sheet.slashModel")
    }

    @ViewBuilder private func section(_ title: String, rows: [PhoneChoice], selected: String, model: Bool) -> some View {
        if !rows.isEmpty {
            Section(title) {
                ForEach(rows) { row in
                    Button { choose(row, model) } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(verbatim: row.name)
                                if !row.note.isEmpty {
                                    Text(verbatim: row.note)
                                        .font(.subheadline)
                                        .foregroundStyle(C.soft)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer()
                            if row.id == selected { Image(systemName: "checkmark").foregroundStyle(C.accent) }
                        }
                    }
                    .listRowBackground(C.surface)
                    .accessibilityLabel(Text(verbatim: row.name))
                    .accessibilityValue(Text(verbatim: row.note))
                    .accessibilityAddTraits(row.id == selected ? .isSelected : [])
                }
            }
        }
    }
}
