import BastionKit
import SwiftUI

// Card A1903 (CONTRACTS-8.md 19.6). Under each paired Mac of the Machines
// sheet: how long it is up, its health line with the fix, and "Restart this
// Mac", which asks first (when idle, or now) and is refused, with the reason
// and the fix, when the Mac would not come back by itself. A restart shows
// in place: "Restarting charlot", the time since it went away, then the
// checks and "charlot is back, all good".

private typealias C = PhoneTheme.Color
private typealias A = PhoneTheme.Approval
private typealias W = PhoneTheme.Workspaces
private typealias M = PhoneTheme.Machines

/// The health of one Mac, in its panel.
struct MachineHealthPanel: View {
    var store: PhoneMachineHealth
    var mac: PhoneMachineRow

    @State private var asking = false
    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let entry = store.entry(mac.recordID)
        let phase = entry.track.phase(name: mac.machine.name, at: store.clock())
        Group {
            switch phase {
            // "Gone for …" counts each second while the Mac is gone.
            case .away, .notBack:
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    panel(entry, phase: entry.track.phase(name: mac.machine.name, at: context.date), now: context.date)
                }
            default:
                if phase.isActive || (mac.link == .connected && entry.health != nil) {
                    // Nothing before the first answer: an engine before part 19 has no health.
                    panel(entry, phase: phase, now: store.clock())
                }
            }
        }
        .confirmationDialog(
            "Restart \(mac.machine.name)?", isPresented: $asking, titleVisibility: .visible
        ) {
            Button(MachineHealthWords.whenIdle) { store.restart(mac.recordID, now: false) }
            Button(MachineHealthWords.now, role: .destructive) { store.restart(mac.recordID, now: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "\(MachineHealthWords.restartQuestion(mac.machine.name))\n\n\(MachineHealthWords.whenIdle): \(MachineHealthWords.whenIdleAbout)\n\(MachineHealthWords.now): \(MachineHealthWords.nowAbout)"
            )
        }
    }

    private func panel(_ entry: PhoneMachineHealth.Entry, phase: MachineRestartPhase, now: Date) -> some View {
        VStack(alignment: .leading, spacing: A.buttonsTop) {
            if phase.isActive {
                restart(phase, now: now, busy: entry.busy)
            } else if let health = entry.health {
                healthLines(health)
                if health.os == "macos", mac.link == .connected {
                    keepAwake(health, entry: entry)
                    if let target = store.loadTarget(mac) {
                        VStack(alignment: .leading, spacing: A.buttonsTop) {
                            PhoneMachineLoadButton(store: store, mac: mac, target: target)
                            PhoneMachineLoadButton(store: store, mac: mac, target: target, details: true)
                        }
                        .id(target.healthID)
                    }
                }
                restartButton(health, busy: entry.busy)
            }
            if let error = entry.actionError {
                Text(verbatim: error)
                    .phoneFont(W.detailSize)
                    .foregroundStyle(C.del)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("machines.health.\(mac.recordID).error")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(A.inside)
        .background(RoundedRectangle(cornerRadius: A.radius, style: .continuous).fill(C.raised))
        .overlay(RoundedRectangle(cornerRadius: A.radius, style: .continuous).strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
        // Under the name of the row: after the glyph and its gap.
        .padding(.leading, PhoneTheme.Metric.side + (M.glyph + M.glyphGap) * PhoneTheme.factor(setting))
        .padding(.trailing, PhoneTheme.Metric.side)
        .padding(.bottom, A.detailTop)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("machines.health.\(mac.recordID)")
    }

    private func keepAwake(_ health: BNMachineHealth, entry: PhoneMachineHealth.Entry) -> some View {
        let choices = MachineHealthWords.keepAwakeChoices
        let id = "machines.health.\(mac.recordID).keepAwake"
        let status = store.sleepStatus(mac, from: entry)
        return VStack(alignment: .leading, spacing: W.rowLineGap) {
            Text("Keep awake")
                .phoneFont(A.titleSize, .semibold)
                .foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader)
            if entry.reading {
                ProgressView("Checking Keep awake…")
            } else if let error = entry.error {
                Text(verbatim: error)
                    .phoneFont(W.detailSize)
                    .foregroundStyle(C.del)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("\(id).error")
                pill("Check again", filled: false, enabled: !entry.busy) { store.read(mac.recordID) }
            } else if let current = choices.first(where: { $0.value == entry.keepAwake }) {
                Menu {
                    ForEach(choices, id: \.value) { choice in
                        Button {
                            store.setKeepAwake(choice.value, recordID: mac.recordID, from: entry)
                        } label: {
                            if choice.value == current.value {
                                Label(choice.label, systemImage: "checkmark")
                            } else {
                                Text(choice.label)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: W.pillGap) {
                        Text(current.label)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.up.chevron.down")
                    }
                    .phoneFont(W.detailSize, .medium)
                    .foregroundStyle(C.accent)
                    .frame(minHeight: PhoneTheme.Metric.tap)
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(PhonePlainStyle())
                .disabled(entry.busy || status == nil)
                .accessibilityLabel("Keep awake on \(mac.machine.name)")
                .accessibilityValue(current.label)
                .accessibilityIdentifier(id)
                if entry.settingAwake {
                    ProgressView("Saving Keep awake…")
                } else if let status {
                    HStack(alignment: .firstTextBaseline, spacing: W.machineGap) {
                        Image(systemName: "circle.fill")
                            .phoneFont(W.machineDot)
                            .foregroundStyle(status.warning ? C.amber : health.awakeHeld ? C.add : C.soft)
                        Text(verbatim: status.text)
                            .phoneFont(W.detailSize, .medium)
                            .foregroundStyle(status.warning ? C.amber : C.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: (status.warning ? "Warning. " : "") + status.text))
                    .accessibilityIdentifier("\(id).hold")
                } else if !entry.busy {
                    Text("No current sleep reading.")
                        .phoneFont(W.detailSize).foregroundStyle(C.soft)
                    pill("Check again", filled: false, enabled: true) { store.read(mac.recordID) }
                }
                Text("The display can still turn off and lock.")
                    .phoneFont(W.detailSize)
                    .foregroundStyle(C.soft)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("This Mac reported an unknown Keep awake setting.")
                    .phoneFont(W.detailSize)
                    .foregroundStyle(C.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    static func color(_ level: BNHealthLevel) -> Color {
        switch level {
        case .problem: C.del
        case .warning: C.amber
        default: C.add
        }
    }

    /// "Up 130 days · 212 GB free · Memory 58% free", then the worst line and its fix, and how many more.
    private func healthLines(_ health: BNMachineHealth) -> some View {
        let line = MachineHealthWords.line(health)
        return VStack(alignment: .leading, spacing: W.rowLineGap) {
            let facts = MachineHealthWords.shortFacts(health)
            if !facts.isEmpty {
                Text(verbatim: facts).phoneFont(W.detailSize).foregroundStyle(C.soft).monospacedDigit()
            }
            HStack(alignment: .firstTextBaseline, spacing: W.machineGap * 2) {
                PhoneDot(color: Self.color(line.level), size: W.machineDot)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: line.text)
                        .phoneFont(W.detailSize, .medium)
                        .foregroundStyle(C.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if !line.fix.isEmpty {
                        Text(verbatim: line.fix).phoneFont(W.detailSize).foregroundStyle(C.soft).fixedSize(horizontal: false, vertical: true)
                    }
                    if health.lines.count > 1 {
                        Text(verbatim: health.lines.count == 2 ? "And 1 more on the Mac." : "And \(health.lines.count - 1) more on the Mac.")
                            .phoneFont(W.detailSize)
                            .foregroundStyle(C.mute)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("machines.health.\(mac.recordID).line")
        }
    }

    @ViewBuilder
    private func restartButton(_ health: BNMachineHealth, busy: Bool) -> some View {
        if let refusal = MachineHealthWords.refusal(health) {
            Text(verbatim: refusal)
                .phoneFont(W.detailSize)
                .foregroundStyle(C.amber)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("machines.health.\(mac.recordID).refused")
        } else {
            pill("Restart this Mac", filled: false, enabled: !busy) { asking = true }
                .accessibilityIdentifier("machines.health.\(mac.recordID).restart")
        }
    }

    @ViewBuilder
    private func restart(_ phase: MachineRestartPhase, now: Date, busy: Bool) -> some View {
        let color: Color =
            switch phase {
            case .back(_, let allGood, _): allGood ? C.add : C.amber
            case .notBack, .failed: C.del
            default: C.blue
            }
        HStack(alignment: .firstTextBaseline, spacing: W.machineGap * 2) {
            PhoneDot(color: color, size: W.machineDot, pulses: phase == .asked || { if case .away = phase { true } else { false } }())
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: phase.title(mac.machine.name))
                    .phoneFont(A.titleSize, .semibold)
                    .foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
                let detail = phase.detail(at: now)
                if !detail.isEmpty {
                    Text(verbatim: detail).phoneFont(W.detailSize).foregroundStyle(C.soft).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("machines.health.\(mac.recordID).phase")
        if case .back(_, _, let checks) = phase {
            VStack(alignment: .leading, spacing: A.dotGap + 2) {
                ForEach(checks) { check in CheckRow(check: check) }
            }
        }
        switch phase {
        case .waiting:
            HStack(spacing: A.buttonGap) {
                pill("Don't restart", filled: false, enabled: !busy) { store.cancelRestart(mac.recordID) }
                pill(MachineHealthWords.now, filled: true, enabled: !busy) { store.restart(mac.recordID, now: true) }
            }
        case .back, .failed, .notBack:
            pill("Done", filled: true, enabled: true) { store.dismiss(mac.recordID) }
                .accessibilityIdentifier("machines.health.\(mac.recordID).done")
        default:
            EmptyView()
        }
    }

    private func pill(_ title: String, filled: Bool, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .phoneFont(W.pillSize, filled ? .semibold : .medium)
                .foregroundStyle(filled ? C.bg : C.body)
                .lineLimit(1)
                .padding(.horizontal, A.inside)
                .phoneMinHeight(W.pillHeight * max(1, PhoneTheme.factor(setting)), text: W.pillSize)
                .background {
                    Capsule().fill(filled ? C.text : C.surface)
                    Capsule().strokeBorder(filled ? C.text : C.faint, lineWidth: PhoneTheme.Metric.hairline)
                }
                .clipShape(Capsule())
                .tapTarget(height: W.pillHeight)
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .accessibilityLabel(title)
    }
}

/// One check after a restart: a mark, its title, what was found.
private struct CheckRow: View {
    var check: MachineCheckLine

    var body: some View {
        let (glyph, color): (String, Color) =
            switch check.mark {
            case .ok: ("checkmark.circle.fill", C.add)
            case .problem: ("exclamationmark.circle.fill", C.amber)
            case .neutral: ("minus.circle", C.mute)
            }
        HStack(alignment: .firstTextBaseline, spacing: W.machineGap * 2) {
            Image(systemName: glyph).phoneFont(W.detailSize).foregroundStyle(color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: check.title).phoneFont(W.detailSize, .medium).foregroundStyle(C.text)
                Text(verbatim: check.detail)
                    .phoneFont(W.detailSize)
                    .foregroundStyle(check.mark == .problem ? C.body : C.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension PhoneSample {
    /// charlot connected, for the pictures of the health.
    static let charlot = PhoneMachineRow(
        recordID: "charlot", machine: PhoneMachine(name: "charlot", shortName: "charlot", color: PhoneTheme.Machine.home), address: "charlot",
        link: .connected, workspaces: 6, working: 1)

    /// The health store of the picture of `kind` at `now`.
    @MainActor static func machineHealth(_ kind: MachineHealthSample.Case, now: Date = Date()) -> PhoneMachineHealth {
        var entry = PhoneMachineHealth.Entry()
        entry.health = MachineHealthSample.health(kind, now: now)
        entry.track = MachineHealthSample.track(kind, now: now)
        return PhoneMachineHealth.sample([charlot.recordID: entry], now: now)
    }

    /// charlot as the sheet of `kind` shows it: not connected while it restarts.
    static func charlotRow(_ kind: MachineHealthSample.Case) -> PhoneMachineRow {
        var mac = charlot
        if kind == .restarting { mac.link = .problem(.unreachable) }
        return mac
    }
}

extension PhoneSample {
    /// The actions of a picture of the health: nothing happens, the store of `kind`.
    @MainActor static func healthActions(_ kind: MachineHealthSample.Case) -> WorkspacesActions {
        var actions = WorkspacesActions.none
        actions.machineHealth = machineHealth(kind)
        return actions
    }
}
