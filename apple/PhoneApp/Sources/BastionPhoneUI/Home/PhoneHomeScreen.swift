import BastionKit
import SwiftUI

// The Dashboard of the Drawer design (d1-claude.tsx `Dashboard`): the first screen when no chat was open. What the
// phone knows already: a greeting, what waits for the owner, what is ready to ship, what works now, the Macs.

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

extension PhoneTheme {
    enum Home {
        static let titleSize: CGFloat = 32
        static let summarySize: CGFloat = 15.5
        static let sectionSize: CGFloat = 20
        static let sectionTop: CGFloat = 28
        static let cardRadius: CGFloat = 18
        static let rowHeight: CGFloat = 56
        static let rowSize: CGFloat = 15.5
        static let detailSize: CGFloat = 13
        static let project: CGFloat = 30
        static let gap: CGFloat = 12
        static let needsSize: CGFloat = 40
    }
}

struct PhoneHomeValues: Equatable, Sendable {
    var greeting: String
    var needsYou: Int
    /// Ready for a pull request, or to merge.
    var ship: [PhoneDrawerRow]
    var working: [PhoneDrawerRow]
    var machines: [PhoneMachineRow]

    /// "2 agents are working, and 1 needs you."
    var summary: String {
        let working = self.working.count
        var parts: [String] = []
        parts.append(working == 0 ? "No agent is working" : working == 1 ? "1 agent is working" : "\(working) agents are working")
        if needsYou > 0 { parts.append(needsYou == 1 ? "1 needs you" : "\(needsYou) need you") }
        if !ship.isEmpty { parts.append(ship.count == 1 ? "1 is ready to ship" : "\(ship.count) are ready to ship") }
        return parts.count == 1 ? parts[0] + "." : parts.dropLast().joined(separator: ", ") + ", and " + (parts.last ?? "") + "."
    }

    /// "Good morning" before noon, "Good afternoon" before six, then "Good evening".
    static func greeting(at date: Date, calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: date) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
    }

    static func of(rows: [PhoneDrawerRow], needsYou: Int, machines: [PhoneMachineRow], now: Date) -> PhoneHomeValues {
        PhoneHomeValues(
            greeting: greeting(at: now), needsYou: needsYou,
            ship: rows.filter { $0.stage == .readyForPr || $0.stage == .readyToMerge },
            working: rows.filter { $0.workspace.state == .working }, machines: machines)
    }
}

struct PhoneHomeActions {
    var openNeedsYou: @MainActor () -> Void = {}
    var open: @MainActor (PhoneDrawerRow) -> Void = { _ in }
    var openMachines: @MainActor () -> Void = {}
}

struct PhoneHomeScreen: View {
    var values: PhoneHomeValues
    var actions = PhoneHomeActions()

    @Environment(\.phoneDrawerMenu) private var menu

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if let menu {
                    Button { menu() } label: {
                        Image(systemName: "line.3.horizontal")
                            .phoneFont(PhoneTheme.ChatsSheet.icon)
                            .foregroundStyle(C.text)
                            .frame(width: PhoneTheme.Metric.tap, height: PhoneTheme.Metric.tap)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityLabel("Show the drawer")
                    .accessibilityIdentifier("home.menu")
                }
                Spacer()
            }
            .padding(.horizontal, 4)
            .frame(minHeight: PhoneTheme.ChatsSheet.headHeight)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(values.greeting)
                        .font(.system(size: H.titleSize, weight: .regular, design: .serif))
                        .foregroundStyle(C.text)
                    Text(values.summary)
                        .phoneFont(H.summarySize, lineHeight: 22)
                        .foregroundStyle(C.soft)
                        .padding(.top, 6)
                    if values.needsYou > 0 { needs }
                    if !values.ship.isEmpty { section("Ready to ship", rows: values.ship) }
                    if !values.working.isEmpty { section("Working now", rows: values.working) }
                    if !values.machines.isEmpty { machines }
                }
                .padding(.horizontal, PhoneTheme.Metric.side + 4)
                .padding(.bottom, H.sectionTop)
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.bg.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.home")
    }

    private var needs: some View {
        Button(action: actions.openNeedsYou) {
            HStack(spacing: H.gap) {
                Image(systemName: "hand.raised.fill")
                    .phoneFont(18)
                    .foregroundStyle(C.orange)
                    .frame(width: H.needsSize, height: H.needsSize)
                    .background(Circle().fill(C.orange.opacity(0.14)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(values.needsYou == 1 ? "1 thing needs you" : "\(values.needsYou) things need you")
                        .phoneFont(H.rowSize, .semibold)
                        .foregroundStyle(C.text)
                    Text("Approve, answer or go on").phoneFont(H.detailSize).foregroundStyle(C.soft)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").phoneFont(13, .semibold).foregroundStyle(C.faint)
            }
            .padding(H.gap + 2)
            .background(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).fill(C.surface))
            .overlay(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).stroke(C.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .padding(.top, H.sectionTop)
        .accessibilityIdentifier("home.needsYou")
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.system(size: H.sectionSize, weight: .regular, design: .serif))
            .foregroundStyle(C.text)
            .padding(.top, H.sectionTop)
            .padding(.bottom, 10)
            .accessibilityAddTraits(.isHeader)
    }

    private func section(_ title: String, rows: [PhoneDrawerRow]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(title)
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    Button { actions.open(row) } label: {
                        HStack(spacing: H.gap) {
                            PhoneProjectBadge(projectID: row.projectID, size: H.project, state: row.workspace.state)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.workspace.name).phoneFont(H.rowSize, .medium).foregroundStyle(C.text).lineLimit(1)
                                Text(row.stage.flatMap(PhoneStageChip.word) ?? row.workspace.detail)
                                    .phoneFont(H.detailSize)
                                    .foregroundStyle(row.stage == .readyToMerge ? C.add : C.soft)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Text(row.workspace.age).phoneFont(12.5).monospacedDigit().foregroundStyle(C.faint)
                        }
                        .padding(.horizontal, H.gap + 2)
                        .frame(minHeight: H.rowHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PhonePlainStyle())
                    .overlay(alignment: .bottom) {
                        if row.id != rows.last?.id { Rectangle().fill(C.line).frame(height: 1).padding(.leading, H.gap * 2 + H.project) }
                    }
                    .accessibilityIdentifier("home.row.\(row.id)")
                }
            }
            .background(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).fill(C.surface))
            .overlay(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).stroke(C.line))
        }
    }

    private var machines: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Machines")
            Button(action: actions.openMachines) {
                VStack(spacing: 0) {
                    ForEach(values.machines) { row in
                        HStack(spacing: H.gap) {
                            Circle().fill(row.link == .connected ? row.machine.color : C.faint).frame(width: 8, height: 8)
                            Text(row.machine.name).phoneFont(H.rowSize).foregroundStyle(C.text)
                            Spacer(minLength: 0)
                            Text(row.workspaces == 1 ? "1 workspace" : "\(row.workspaces) workspaces")
                                .phoneFont(H.detailSize)
                                .foregroundStyle(C.soft)
                        }
                        .padding(.horizontal, H.gap + 2)
                        .frame(minHeight: 48)
                    }
                }
                .background(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).fill(C.surface))
                .overlay(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).stroke(C.line))
                .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityIdentifier("home.machines")
        }
    }
}
