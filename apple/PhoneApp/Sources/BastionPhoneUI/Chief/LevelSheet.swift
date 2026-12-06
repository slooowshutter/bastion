import BastionKit
import SwiftUI

// Card A3011 (CONTRACTS-30.md 11.1 rule 5, as 10.3 rule 5). The level of a
// workspace in the head of its chat: a chip with Chief's mark and "You
// steer", "Chief drafts" or "Chief steers". A tap opens the three levels,
// each with its one line of meaning; at "Chief steers" the first row is
// "Take back". A pick sends `set_workspace_level`. On the phone the three
// are a sheet, so that each meaning is read whole at any text size.

private typealias C = PhoneTheme.Color
private typealias L = PhoneTheme.Level
private typealias N = PhoneTheme.NewWorkspace
private typealias W = PhoneTheme.Workspaces

/// Chief's mark as a level draws it: muted at "You steer", outlined at
/// "Chief drafts", filled at "Chief steers".
struct LevelMark: View {
    var level: BNWorkspaceLevel
    var size: CGFloat
    var color: Color = C.accent

    var body: some View {
        let level = WorkspaceLevels.level(level)
        PhoneChiefMark(size: size, color: level == .youSteer ? C.mute : color, outlined: level == .chiefDrafts)
            .accessibilityHidden(true)
    }
}

/// The chip of the head.
struct LevelChip: View {
    var level: BNWorkspaceLevel
    var open: @MainActor () -> Void

    var body: some View {
        Button { open() } label: {
            HStack(spacing: L.chipGap) {
                LevelMark(level: level, size: L.chipMark)
                Text(WorkspaceLevels.name(level))
                    .phoneFont(L.chipSize, .medium)
                    .foregroundStyle(WorkspaceLevels.level(level) == .youSteer ? C.soft : C.text)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .phoneFont(L.chipArrow, .bold)
                    .foregroundStyle(C.mute)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, L.chipSide)
            .phoneMinHeight(L.chipHeight, text: L.chipSize)
            .background(RoundedRectangle(cornerRadius: L.chipRadius, style: .continuous).fill(C.raised))
            .contentShape(Rectangle())
            .fixedSize()
        }
        .buttonStyle(PhonePlainStyle())
        .tapTarget(height: L.chipHeight)
        .accessibilityLabel("Level, \(WorkspaceLevels.name(level))")
        .accessibilityHint("Shows how much Chief does here")
        .accessibilityIdentifier(ChiefPhoneID.levelChip)
    }
}

/// What the sheet shows.
struct LevelSheetValues: Equatable, Sendable {
    /// The name of the workspace.
    var workspace: String
    var level: BNWorkspaceLevel

    /// The rows, top to bottom: "Take back" first at "Chief steers" (it
    /// sets "You steer"), then the three levels from the least that Chief
    /// does to the most.
    var rows: [LevelSheetRow] {
        let levels = WorkspaceLevels.all.map(LevelSheetRow.level)
        return WorkspaceLevels.level(level) == .chiefSteers ? [.takeBack] + levels : levels
    }
}

/// A row of the sheet.
enum LevelSheetRow: Hashable, Sendable {
    case takeBack
    case level(BNWorkspaceLevel)

    /// The level that a tap sends.
    var target: BNWorkspaceLevel {
        switch self {
        case .takeBack: .youSteer
        case .level(let level): level
        }
    }

    var id: String {
        switch self {
        case .takeBack: ChiefPhoneID.takeBack
        case .level(let level): ChiefPhoneID.level(level)
        }
    }

    /// The line under "Take back".
    static let takeBackMeaning = "You steer again. Chief only reads here, and its drafts wait for you."
}

/// The sheet of the levels.
struct LevelSheet: View {
    var values: LevelSheetValues
    /// `set_workspace_level`; throws a `PhoneCreateError`: the sheet stays open and says why.
    var pick: @MainActor @Sendable (BNWorkspaceLevel) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    /// The row whose level is on its way.
    @State private var sending: LevelSheetRow?
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 0) {
            head
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    (Text("How much Chief does in ") + Text(values.workspace).foregroundColor(C.text).fontWeight(.medium) + Text("."))
                        .phoneFont(W.detailSize, lineHeight: N.lineHeight)
                        .foregroundStyle(C.mute)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, PhoneTheme.Metric.side)
                        .padding(.bottom, N.introBottom)
                    ForEach(values.rows, id: \.self) { row($0) }
                    if let failure {
                        Text("The level was not changed: \(PhoneModel.clause(failure)).")
                            .phoneFont(W.detailSize, lineHeight: N.lineHeight)
                            .foregroundStyle(C.del)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, PhoneTheme.Metric.side)
                            .padding(.top, N.failureTop)
                            .accessibilityIdentifier("level.error")
                    }
                }
            }
            .contentMargins(.bottom, W.listBottom, for: .scrollContent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.surface.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(C.surface)
        .presentationCornerRadius(N.radius)
        .interactiveDismissDisabled(sending != nil)
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(ChiefPhoneID.levelSheet)
    }

    private var head: some View {
        HStack(spacing: 0) {
            Text("Level")
                .phoneFont(N.titleSize, .semibold)
                .foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: N.gap)
            Button("Cancel") { dismiss() }
                .phoneFont(N.cancelSize)
                .foregroundStyle(sending == nil ? C.soft : C.faint)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .buttonStyle(PhonePlainStyle())
                .disabled(sending != nil)
                .accessibilityIdentifier("level.cancel")
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, N.headTop)
        .frame(minHeight: N.headHeight)
    }

    private func row(_ row: LevelSheetRow) -> some View {
        let current = row != .takeBack && row.target == WorkspaceLevels.level(values.level)
        return Button { choose(row) } label: {
            HStack(alignment: .top, spacing: L.rowGap) {
                glyph(row)
                VStack(alignment: .leading, spacing: L.lineGap) {
                    Text(row == .takeBack ? WorkspaceLevels.takeBack : WorkspaceLevels.name(row.target))
                        .phoneFont(L.nameSize, current ? .semibold : .medium)
                        .foregroundStyle(C.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(row == .takeBack ? LevelSheetRow.takeBackMeaning : WorkspaceLevels.meaning(row.target))
                        .phoneFont(L.meaningSize, lineHeight: L.meaningLine)
                        .foregroundStyle(C.mute)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Group {
                    if sending == row {
                        ProgressView().controlSize(.small).tint(C.soft)
                    } else if current {
                        Image(systemName: "checkmark")
                            .phoneFont(L.check, .semibold)
                            .foregroundStyle(C.accent)
                    }
                }
                .frame(minWidth: L.check, minHeight: L.markBox)
            }
            .padding(.vertical, L.rowVertical)
            .frame(maxWidth: .infinity, minHeight: N.rowHeight, alignment: .leading)
            .padding(.horizontal, PhoneTheme.Metric.side - W.washInset)
            .contentShape(Rectangle())
        }
        .buttonStyle(NewWorkspaceRowStyle())
        .disabled(sending != nil)
        .opacity(sending != nil && sending != row ? PhoneTheme.Metric.pressed : 1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(current ? .isSelected : [])
        .accessibilityIdentifier(row.id)
    }

    @ViewBuilder private func glyph(_ row: LevelSheetRow) -> some View {
        let box = RoundedRectangle(cornerRadius: L.markRadius, style: .continuous)
        Group {
            if row == .takeBack {
                Image(systemName: "arrow.uturn.backward")
                    .phoneFont(L.takeBackIcon, .semibold)
                    .foregroundStyle(C.text)
            } else {
                LevelMark(level: row.target, size: L.markInBox)
            }
        }
        .frame(width: L.markBox, height: L.markBox)
        .background(box.fill(C.raised))
        .accessibilityHidden(true)
    }

    /// A tap: the level goes to the host, and the sheet closes once it took
    /// it. The level that is set already closes it at once.
    private func choose(_ row: LevelSheetRow) {
        guard sending == nil else { return }
        if row != .takeBack && row.target == WorkspaceLevels.level(values.level) {
            dismiss()
            return
        }
        sending = row
        failure = nil
        Task {
            do {
                try await pick(row.target)
                sending = nil
                dismiss()
            } catch {
                failure = PhoneCreateError.of(error).message
                sending = nil
            }
        }
    }
}
