import AppKit
import PitwallKit
import SwiftUI

// Card A1903 (CONTRACTS-8.md 19.6; docs/TODO.md 79 and the row "Keep this Mac
// awake" of section 2). Under each Mac's row of the Machines page, in the
// form look of an entry open in a page: how long it is up and what is
// wrong with it, each problem with its fix; the four settings that bring it
// back after a cut (this Mac: a button opens the page of System Settings;
// another Mac: where to change it there); Keep awake; and "Restart this
// Mac", refused with the reason and the fix when the Mac would not come
// back by itself. A restart shows in its place: "Restarting charlot", the
// time since it went away, then the checks and "charlot is back, all good".

enum MachinesHealthMetrics {
    /// The panel lines up with the name of its row: after the glyph's square and its gap.
    static var lead: CGFloat { MachinesMetrics.glyphBox + MachinesMetrics.rowSpacing }
    /// The panel: the form of an entry open in a page (`rounded-[10px] px-3 py-3` on the text at 0.04).
    static let padding: CGFloat = 14
    static let bottom: CGFloat = 12
    /// Between the parts of the panel, with a line between them.
    static let partSpacing: CGFloat = 12
    /// A line of the health or a setting: its dot (`size-[7px]`) before its text by `gap-2.5`, standing on the
    /// baseline of the text's first line, so it stays on that line when a button makes the line taller.
    static let dot: CGFloat = 7
    static let dotSpacing: CGFloat = 10
    static let lineSpacing: CGFloat = 8
    /// The title of a part, as a quiet heading: 12.5 medium.
    static let partTitleFont: CGFloat = 12.5
    /// The name of a setting takes this width, so their values line up.
    static let settingWidth: CGFloat = 196
    /// The green of a good state: the status bar's.
    static let green = RGB(red: 0x7b, green: 0xc5, blue: 0x8f)
    /// The fills of a check's mark, and its glyph.
    static let mark: CGFloat = 16
    static let markGlyph: CGFloat = 9

    static func color(_ level: PWHealthLevel, _ tokens: StyleTokens) -> Color {
        switch level {
        case .problem: AgentsMetrics.red(tokens)
        case .warning: Color(AgentsMetrics.amber)
        default: Color(green)
        }
    }
}

/// The page's names of each part, for the window's tests and VoiceOver.
enum MachinesHealthIDs {
    static func panel(_ hostID: String) -> String { "machines.health.\(hostID)" }
    static func restart(_ hostID: String) -> String { "machines.restart.\(hostID)" }
    static func keepAwake(_ hostID: String) -> String { "machines.keepAwake.\(hostID)" }
}

/// The health of one machine, under its row.
struct MachineHealthPanel: View {
    @ObservedObject var feed: MachinesHealthFeed
    let hostID: String
    let name: String
    /// The Mac the app runs on: a setting's button opens its page of System Settings.
    let isLocal: Bool
    let isReady: Bool
    let tokens: StyleTokens

    var body: some View {
        let state = feed.state(hostID)
        // The phase changes with time only while the Mac is away: one look a second then, none otherwise.
        let phase = state.track.phase(name: name, at: feed.clock())
        Group {
            if case .away = phase {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    panel(state, phase: state.track.phase(name: name, at: context.date), now: context.date)
                }
            } else if phase.isActive || state.health != nil || state.error != nil || state.reading {
                panel(state, phase: phase, now: feed.clock())
            }
        }
        .padding(.leading, MachinesHealthMetrics.lead)
        .padding(.bottom, MachinesHealthMetrics.bottom)
    }

    @ViewBuilder
    private func panel(_ state: MachineHealthState, phase: MachineRestartPhase, now: Date) -> some View {
        let parts = VStack(alignment: .leading, spacing: MachinesHealthMetrics.partSpacing) {
            if phase.isActive {
                // The report of a return holds the health line: the rest shows again after "Done".
                MachineRestartView(feed: feed, hostID: hostID, name: name, phase: phase, now: now, busy: state.busy, tokens: tokens)
            } else if let health = state.health {
                MachineHealthLines(health: health, tokens: tokens)
                if !health.comeBack.isEmpty {
                    MachinesHealthDivider(tokens: tokens)
                    MachineComeBackList(feed: feed, health: health, name: name, isLocal: isLocal, tokens: tokens)
                }
                if health.os == "macos" {
                    MachinesHealthDivider(tokens: tokens)
                    MachineKeepAwakeRow(feed: feed, hostID: hostID, health: health, isReady: isReady, busy: state.busy, tokens: tokens)
                    MachinesHealthDivider(tokens: tokens)
                }
                MachineRestartRow(feed: feed, hostID: hostID, name: name, health: health, state: state, isReady: isReady, tokens: tokens)
            } else if let error = state.error {
                MachinesHealthNote(text: "The health of \(name) was not read: \(PairSheetModel.shown(error))", tokens: tokens)
            } else {
                MachinesHealthNote(text: "Reading the health of \(name)…", tokens: tokens)
            }
        }
        parts
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(MachinesHealthMetrics.padding)
            .background(RoundedRectangle(cornerRadius: AgentsMetrics.formRadius).fill(Color(tokens.text, alpha: AgentsMetrics.formAlpha)))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(MachinesHealthIDs.panel(hostID))
    }
}

private struct MachinesHealthDivider: View {
    let tokens: StyleTokens

    var body: some View {
        Rectangle().fill(tokens.lineShade).frame(height: SettingsMetrics.line)
    }
}

private struct MachinesHealthNote: View {
    let text: String
    let tokens: StyleTokens

    var body: some View {
        Text(text)
            .foregroundStyle(MachinesMetrics.mute(tokens))
            .fixedSize(horizontal: false, vertical: true)
            .text(tokens, SettingsMetrics.descriptionFont)
    }
}

/// A dot on the first line of its text.
private struct MachinesHealthDot: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: MachinesHealthMetrics.dot, height: MachinesHealthMetrics.dot)
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
            .accessibilityHidden(true)
    }
}

/// The title of a part: a quiet heading.
private struct MachinesHealthTitle: View {
    let text: String
    let tokens: StyleTokens

    var body: some View {
        Text(text)
            .foregroundStyle(Color(tokens.text))
            .text(tokens, MachinesHealthMetrics.partTitleFont, .medium)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - The health

/// "Up 130 days · 212 GB free · Memory 61% free", then each problem with its fix, or "No problem found".
private struct MachineHealthLines: View {
    let health: PWMachineHealth
    let tokens: StyleTokens

    var body: some View {
        let mute = MachinesMetrics.mute(tokens)
        VStack(alignment: .leading, spacing: MachinesHealthMetrics.lineSpacing) {
            let facts = MachineHealthWords.facts(health)
            if !facts.isEmpty {
                Text(facts).foregroundStyle(Color(tokens.soft)).monospacedDigit().text(tokens, SettingsMetrics.descriptionFont)
            }
            if health.lines.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: MachinesHealthMetrics.dotSpacing) {
                    MachinesHealthDot(color: MachinesHealthMetrics.color(.ok, tokens))
                    Text("No problem found").foregroundStyle(Color(tokens.text)).text(tokens, SettingsMetrics.descriptionFont)
                }
            }
            ForEach(Array(health.lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: MachinesHealthMetrics.dotSpacing) {
                    MachinesHealthDot(color: MachinesHealthMetrics.color(line.level, tokens))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(PairSheetModel.shown(line.text))
                            .foregroundStyle(Color(tokens.text))
                            .fixedSize(horizontal: false, vertical: true)
                            .text(tokens, SettingsMetrics.descriptionFont)
                        if !line.fix.isEmpty {
                            Text(PairSheetModel.shown(line.fix))
                                .foregroundStyle(mute)
                                .fixedSize(horizontal: false, vertical: true)
                                .text(tokens, SettingsMetrics.descriptionFont)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - Come back after a cut

/// The four settings of docs/TODO.md 79.3: a good one in one line; one that stops the Mac from coming back with
/// why, what it costs, and its button (this Mac) or where to change it (another Mac).
private struct MachineComeBackList: View {
    @ObservedObject var feed: MachinesHealthFeed
    let health: PWMachineHealth
    let name: String
    let isLocal: Bool
    let tokens: StyleTokens

    var body: some View {
        VStack(alignment: .leading, spacing: MachinesHealthMetrics.lineSpacing) {
            MachinesHealthTitle(text: "Comes back by itself after a cut", tokens: tokens)
            ForEach(Array(health.comeBack.enumerated()), id: \.offset) { _, row in
                MachineComeBackRow(feed: feed, row: row, name: name, isLocal: isLocal, tokens: tokens)
            }
        }
    }
}

private struct MachineComeBackRow: View {
    @ObservedObject var feed: MachinesHealthFeed
    let row: PWComeBackSetting
    let name: String
    let isLocal: Bool
    let tokens: StyleTokens

    /// The button of a setting of this Mac.
    static func buttonTitle(_ id: String) -> String {
        switch id {
        case "auto_login": "Open Users & Groups"
        case "filevault": "Open FileVault"
        default: "Open Energy"
        }
    }

    var body: some View {
        let mute = MachinesMetrics.mute(tokens)
        let known = row.state == .on || row.state == .off || row.state == .notOffered
        let color: Color = !known ? Color(tokens.soft) : row.good ? Color(MachinesHealthMetrics.green) : Color(AgentsMetrics.amber)
        HStack(alignment: .firstTextBaseline, spacing: MachinesHealthMetrics.dotSpacing) {
            MachinesHealthDot(color: color)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: SettingsMetrics.titleSpacing) {
                    Text(row.title)
                        .foregroundStyle(Color(tokens.text))
                        .frame(width: MachinesHealthMetrics.settingWidth, alignment: .leading)
                        .text(tokens, SettingsMetrics.descriptionFont)
                    Text(PairSheetModel.shown(row.value))
                        .foregroundStyle(row.good ? Color(tokens.soft) : Color(tokens.text))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .text(tokens, SettingsMetrics.descriptionFont, row.good ? .regular : .medium)
                    if !row.good, isLocal, !row.settingsURL.isEmpty {
                        AgentsButton(title: Self.buttonTitle(row.id), small: true, tokens: tokens) { feed.open(row) }
                            .help("Opens \(row.`where`.isEmpty ? "System Settings" : row.`where`)")
                            .accessibilityIdentifier("machines.open.\(row.id)")
                    }
                }
                if !row.good {
                    VStack(alignment: .leading, spacing: SettingsMetrics.descriptionGap) {
                        if !row.why.isEmpty { quiet(row.why, mute) }
                        if !row.cost.isEmpty { quiet("What it costs: \(row.cost)", mute) }
                        if !isLocal, !row.`where`.isEmpty { quiet("On \(name): \(row.`where`).", Color(tokens.soft)) }
                    }
                    .frame(maxWidth: SettingsMetrics.descriptionWidth + MachinesHealthMetrics.settingWidth, alignment: .leading)
                    .padding(.top, SettingsMetrics.descriptionGap)
                }
            }
        }
        .help(row.good ? [row.why, row.cost].filter { !$0.isEmpty }.joined(separator: " ") : "")
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("machines.comeBack.\(row.id)")
    }

    private func quiet(_ text: String, _ color: Color) -> some View {
        Text(PairSheetModel.shown(text)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true).text(tokens, SettingsMetrics.descriptionFont)
    }
}

// MARK: - Keep awake

private struct MachineKeepAwakeRow: View {
    @ObservedObject var feed: MachinesHealthFeed
    let hostID: String
    let health: PWMachineHealth
    let isReady: Bool
    let busy: Bool
    let tokens: StyleTokens

    var body: some View {
        let value = MachineHealthWords.keepAwake(health)
        HStack(alignment: .center, spacing: SettingsMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: SettingsMetrics.descriptionGap) {
                MachinesHealthTitle(text: "Keep awake", tokens: tokens)
                Text("\(MachineHealthWords.keepAwakeAbout(value, held: health.awakeHeld)) \(MachineHealthWords.keepAwakeNote)")
                    .foregroundStyle(MachinesMetrics.mute(tokens))
                    .fixedSize(horizontal: false, vertical: true)
                    .text(tokens, SettingsMetrics.descriptionFont)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SegmentedControl(
                choices: MachineHealthWords.keepAwakeChoices.map { ThemeChoice(value: String($0.value.rawValue), label: $0.label) },
                value: String(value.rawValue), label: "Keep awake", tokens: tokens
            ) { picked in
                guard let raw = Int(picked), let chosen = PWKeepAwake(rawValue: raw), chosen != value else { return }
                feed.setKeepAwake(chosen, hostID: hostID)
            }
            .disabled(!isReady || busy)
            .opacity(isReady ? 1 : SettingsMetrics.offAlpha)
            .accessibilityIdentifier(MachinesHealthIDs.keepAwake(hostID))
        }
    }
}

// MARK: - Restart this Mac

/// "Restart this Mac…", the question with "Restart when idle" and "Restart now", or why it is refused.
private struct MachineRestartRow: View {
    @ObservedObject var feed: MachinesHealthFeed
    let hostID: String
    let name: String
    let health: PWMachineHealth
    let state: MachineHealthState
    let isReady: Bool
    let tokens: StyleTokens

    var body: some View {
        let refusal = MachineHealthWords.refusal(health)
        VStack(alignment: .leading, spacing: SettingsMetrics.descriptionGap) {
            HStack(alignment: .center, spacing: SettingsMetrics.rowSpacing) {
                VStack(alignment: .leading, spacing: SettingsMetrics.descriptionGap) {
                    MachinesHealthTitle(text: "Restart this Mac", tokens: tokens)
                    if let refusal {
                        Text(PairSheetModel.shown(refusal))
                            .foregroundStyle(AgentsMetrics.amber(tokens))
                            .fixedSize(horizontal: false, vertical: true)
                            .text(tokens, SettingsMetrics.descriptionFont)
                    } else {
                        Text("Restarts \(name), then checks that it came back: the engine, the agents' accounts and their start time, the health.")
                            .foregroundStyle(MachinesMetrics.mute(tokens))
                            .fixedSize(horizontal: false, vertical: true)
                            .text(tokens, SettingsMetrics.descriptionFont)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !state.asking {
                    AgentsButton(title: "Restart…", isEnabled: refusal == nil && isReady && !state.busy, tokens: tokens) {
                        feed.ask(hostID, true)
                    }
                    .help(refusal ?? (isReady ? "Restart \(name)" : "\(name) is not connected"))
                    .accessibilityIdentifier(MachinesHealthIDs.restart(hostID))
                }
            }
            if state.asking {
                MachineRestartQuestion(feed: feed, hostID: hostID, name: name, tokens: tokens)
            }
            if let error = state.actionError { AgentsErrorLine(text: PairSheetModel.shown(error), tokens: tokens) }
        }
    }
}

/// What stops, then the two ways: when idle (the turns end first) or now.
private struct MachineRestartQuestion: View {
    @ObservedObject var feed: MachinesHealthFeed
    let hostID: String
    let name: String
    let tokens: StyleTokens

    var body: some View {
        VStack(alignment: .leading, spacing: AgentsMetrics.rowButtonsTop) {
            Text(PairSheetModel.shown(MachineHealthWords.restartQuestion(name)))
                .foregroundStyle(Color(tokens.text))
                .fixedSize(horizontal: false, vertical: true)
                .text(tokens, SettingsMetrics.descriptionFont)
            Text("\(MachineHealthWords.whenIdle): \(MachineHealthWords.whenIdleAbout) \(MachineHealthWords.now): \(MachineHealthWords.nowAbout)")
                .foregroundStyle(MachinesMetrics.mute(tokens))
                .fixedSize(horizontal: false, vertical: true)
                .text(tokens, SettingsMetrics.descriptionFont)
            HStack(spacing: AgentsMetrics.buttonSpacing) {
                Spacer(minLength: 0)
                AgentsButton(title: "Cancel", small: true, tokens: tokens) { feed.ask(hostID, false) }
                AgentsButton(title: MachineHealthWords.now, kind: .destructive, small: true, tokens: tokens) { feed.restart(hostID, now: true) }
                    .accessibilityIdentifier("machines.restartNow.\(hostID)")
                AgentsButton(title: MachineHealthWords.whenIdle, kind: .main, small: true, tokens: tokens) { feed.restart(hostID, now: false) }
                    .accessibilityIdentifier("machines.restartWhenIdle.\(hostID)")
            }
        }
        .padding(MachinesHealthMetrics.padding)
        .background(RoundedRectangle(cornerRadius: AgentsMetrics.formRadius).fill(Color(tokens.text, alpha: AgentsMetrics.formAlpha)))
        .padding(.top, AgentsMetrics.rowButtonsTop)
    }
}

/// A restart under way, gone, back with its checks, or failed.
private struct MachineRestartView: View {
    @ObservedObject var feed: MachinesHealthFeed
    let hostID: String
    let name: String
    let phase: MachineRestartPhase
    let now: Date
    let busy: Bool
    let tokens: StyleTokens

    var body: some View {
        let mute = MachinesMetrics.mute(tokens)
        VStack(alignment: .leading, spacing: MachinesHealthMetrics.lineSpacing) {
            HStack(alignment: .center, spacing: SettingsMetrics.rowSpacing) {
                HStack(alignment: .firstTextBaseline, spacing: MachinesHealthMetrics.dotSpacing) {
                    MachinesHealthDot(color: dotColor)
                    VStack(alignment: .leading, spacing: SettingsMetrics.descriptionGap) {
                        Text(PairSheetModel.shown(phase.title(name)))
                            .foregroundStyle(Color(tokens.text))
                            .text(tokens, SettingsMetrics.labelFont, .medium, leading: SettingsMetrics.labelLeading)
                        let detail = phase.detail(at: now)
                        if !detail.isEmpty {
                            Text(PairSheetModel.shown(detail))
                                .foregroundStyle(mute)
                                .monospacedDigit()
                                .fixedSize(horizontal: false, vertical: true)
                                .text(tokens, SettingsMetrics.descriptionFont)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                buttons
            }
            if case .back(_, _, let checks) = phase {
                VStack(alignment: .leading, spacing: MachinesHealthMetrics.lineSpacing) {
                    ForEach(checks) { check in MachineCheckRow(check: check, tokens: tokens) }
                }
                .padding(.leading, MachinesHealthMetrics.dot + MachinesHealthMetrics.dotSpacing)
            }
        }
        .accessibilityIdentifier("machines.restartPhase.\(hostID)")
    }

    private var dotColor: Color {
        switch phase {
        case .back(_, let allGood, _): allGood ? Color(MachinesHealthMetrics.green) : Color(AgentsMetrics.amber)
        case .notBack, .failed: AgentsMetrics.red(tokens)
        default: Color(nsColor: StatusBarLook.toneColor(.busy))
        }
    }

    @ViewBuilder
    private var buttons: some View {
        switch phase {
        case .waiting:
            HStack(spacing: AgentsMetrics.buttonSpacing) {
                AgentsButton(title: "Don't restart", small: true, isEnabled: !busy, tokens: tokens) { feed.cancelRestart(hostID) }
                AgentsButton(title: MachineHealthWords.now, kind: .destructive, small: true, isEnabled: !busy, tokens: tokens) {
                    feed.restart(hostID, now: true)
                }
            }
        case .back, .failed, .notBack:
            AgentsButton(title: "Done", small: true, tokens: tokens) { feed.dismiss(hostID) }
                .accessibilityIdentifier("machines.restartDone.\(hostID)")
        default:
            EmptyView()
        }
    }
}

/// One check after a restart: a mark, its title, what was found.
private struct MachineCheckRow: View {
    let check: MachineCheckLine
    let tokens: StyleTokens

    var body: some View {
        let (glyph, color): (String, Color) =
            switch check.mark {
            case .ok: ("checkmark", Color(MachinesHealthMetrics.green))
            case .problem: ("exclamationmark", Color(AgentsMetrics.amber))
            case .neutral: ("minus", Color(tokens.soft))
            }
        HStack(alignment: .top, spacing: MachinesHealthMetrics.dotSpacing) {
            Image(systemName: glyph)
                .font(.system(size: MachinesHealthMetrics.markGlyph, weight: .bold))
                .foregroundStyle(color)
                .frame(width: MachinesHealthMetrics.mark, height: MachinesHealthMetrics.mark)
                .background(Circle().fill(color.opacity(0.16)))
                .padding(.top, 1)
                .accessibilityHidden(true)
            Text(check.title)
                .foregroundStyle(Color(tokens.text))
                .frame(width: MachinesHealthMetrics.settingWidth - MachinesHealthMetrics.mark - MachinesHealthMetrics.dotSpacing, alignment: .leading)
                .text(tokens, SettingsMetrics.descriptionFont, .medium)
            Text(PairSheetModel.shown(check.detail))
                .foregroundStyle(check.mark == .problem ? Color(tokens.text) : MachinesMetrics.mute(tokens))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .text(tokens, SettingsMetrics.descriptionFont)
        }
        .accessibilityElement(children: .combine)
    }
}
