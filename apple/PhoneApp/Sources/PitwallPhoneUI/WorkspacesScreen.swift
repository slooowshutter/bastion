import PitwallKit
import SwiftUI

// Screen 1 (card A701): the workspaces, the open rail of design 15 as a full
// screen.

private typealias C = PhoneTheme.Color
private typealias W = PhoneTheme.Workspaces

struct WorkspacesScreen: View {
    var organization = PhoneSample.organization
    var account = PhoneSample.account
    /// The machine of the pill. A workspace on another machine says so.
    var host = PhoneSample.host
    var workspaces: [PhoneWorkspace] = PhoneSample.workspaces
    var onOpen: (PhoneWorkspace) -> Void = { _ in }

    @State private var moved = false

    var body: some View {
        VStack(spacing: 0) {
            WorkspacesHead(organization: organization, account: account, host: host)
                .overlay(alignment: .bottom) {
                    // Only while the list has moved under the head.
                    PhoneHairline().opacity(moved ? 1 : 0)
                }
            ScrollView {
                VStack(spacing: 0) {
                    let groups = PhoneWorkspaceOrder.groups(workspaces)
                    ForEach(Array(groups.enumerated()), id: \.element.group) { index, entry in
                        WorkspaceGroupHead(title: entry.group.title, count: entry.rows.count, first: index == 0)
                        ForEach(entry.rows) { row in
                            Button { onOpen(row) } label: { WorkspaceRow(workspace: row, host: host) }
                                .buttonStyle(WorkspaceRowStyle())
                                .accessibilityLabel(row.spoken(host: host))
                                .accessibilityIdentifier("workspace.\(row.id)")
                        }
                    }
                }
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: ListOffsetKey.self, value: proxy.frame(in: .named(ListOffsetKey.space)).minY)
                    }
                )
            }
            // 24 points under the last row, on top of the safe area, so the
            // last row clears the home indicator at the end of the list.
            .contentMargins(.bottom, W.listBottom, for: .scrollContent)
            .coordinateSpace(name: ListOffsetKey.space)
            .onPreferenceChange(ListOffsetKey.self) { moved = $0 < -PhoneTheme.Metric.moved }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(C.bg.ignoresSafeArea())
        .phoneKeepsSwipeBack()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.workspaces")
    }
}

// MARK: The workspaces of the hosts (card A708)

extension WorkspacesScreen {
    /// The workspaces of every paired host (9.1, 9.3): the same views as the
    /// sample, from `values`, with `actions`. Under the head, in this order:
    /// `CatchingUpBar` while `values.catchingUp`, one `PairedHostRowView` for
    /// each of `values.hostRows`, and `NotificationsOffBar` when
    /// `values.notificationsOff`. A tap on a row calls `actions.open`. The
    /// line under the organization is `values.account`, and is left out
    /// when it is nil. The init of card A701 above stays for the
    /// pictures. Simulator test of card A718: `a718_simWorkspaceRowOpensChat`.
    init(values: WorkspacesValues, actions: WorkspacesActions) {
        notBuilt("A708")
    }
}

private struct ListOffsetKey: PreferenceKey {
    static let space = "workspaces.list"
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

// MARK: Head

private struct WorkspacesHead: View {
    var organization: String
    var account: String
    var host: PhoneMachine

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        // The square grows with the text.
        let factor = PhoneTheme.factor(setting)
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: W.orgRadius * factor, style: .continuous)
                .fill(C.text)
                .frame(width: W.orgSquare * factor, height: W.orgSquare * factor)
                .overlay {
                    Text(String(organization.prefix(1)))
                        .phoneFont(W.orgLetterSize, .semibold)
                        .foregroundStyle(C.bg)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(organization)
                    .phoneFont(W.orgNameSize, .semibold)
                    .foregroundStyle(C.text)
                    .lineLimit(1)
                Text(account)
                    .phoneFont(W.orgMetaSize)
                    .foregroundStyle(C.mute)
                    // One line at the standard size; it wraps when the text is
                    // large, and is not cut.
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, W.orgGap)
            Spacer(minLength: W.orgGap)
            HostPill(machine: host)
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .frame(minHeight: W.headHeight)
    }
}

private struct HostPill: View {
    var machine: PhoneMachine

    var body: some View {
        HStack(spacing: W.pillGap) {
            PhoneDot(color: machine.color, size: PhoneTheme.Metric.hostDot)
            Text(machine.name)
                .phoneFont(W.pillSize, .medium)
                .foregroundStyle(C.text)
                .lineLimit(1)
        }
        .padding(.horizontal, W.pillSide)
        .phoneMinHeight(W.pillHeight, text: W.pillSize)
        .background(Capsule().fill(C.raised))
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Host \(machine.name)")
    }
}

// MARK: Groups and rows

private struct WorkspaceGroupHead: View {
    var title: String
    var count: Int
    var first: Bool

    var body: some View {
        HStack {
            Text(title)
                .phoneFont(W.groupSize, .medium)
                .foregroundStyle(C.mute)
            Spacer()
            Text("\(count)")
                .phoneFont(W.groupSize)
                .foregroundStyle(C.faint)
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, first ? W.groupTopFirst : W.groupTop)
        .padding(.bottom, W.groupBottom)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The wash under the finger: `hover`, radius 12, 8 from each side.
private struct WorkspaceRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, PhoneTheme.Metric.side - W.washInset)
            .background(
                RoundedRectangle(cornerRadius: W.washRadius, style: .continuous)
                    .fill(configuration.isPressed ? C.hover : .clear)
            )
            .padding(.horizontal, W.washInset)
            .contentShape(Rectangle())
    }
}

private struct WorkspaceRow: View {
    var workspace: PhoneWorkspace
    var host: PhoneMachine

    @Environment(\.dynamicTypeSize) private var setting

    private var strong: Bool {
        workspace.state == .needsYou || workspace.state == .failed || workspace.state == .unread
    }

    private var nameColor: Color {
        if strong { return C.text }
        return workspace.state == .working ? C.body : C.soft
    }

    private var detailColor: Color {
        switch workspace.state {
        case .needsYou: C.orange
        case .failed: C.del
        case .working, .unread: C.soft
        case .idle: C.mute
        }
    }

    private var hasCounts: Bool { workspace.added > 0 || workspace.removed > 0 }

    var body: some View {
        HStack(alignment: .top, spacing: W.rowDotGap) {
            PhoneDot(color: workspace.state.color, size: W.rowDot, pulses: workspace.state == .working)
                .frame(height: W.nameLine * PhoneTheme.factor(setting))
            VStack(alignment: .leading, spacing: W.rowLineGap) {
                HStack(spacing: W.detailGap) {
                    Text(workspace.name)
                        .phoneFont(W.nameSize, strong ? .semibold : .regular)
                        .foregroundStyle(nameColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    Text(workspace.age)
                        .phoneFont(W.ageSize)
                        .foregroundStyle(C.mute)
                        .lineLimit(1)
                        .fixedSize()
                }
                HStack(spacing: W.detailGap) {
                    Text(workspace.detail)
                        .phoneFont(W.detailSize)
                        .foregroundStyle(detailColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    if workspace.machine != host {
                        MachineTag(machine: workspace.machine)
                    }
                    if hasCounts {
                        Counts(added: workspace.added, removed: workspace.removed)
                    }
                }
            }
        }
        .padding(.vertical, W.rowVertical)
        .frame(maxWidth: .infinity, minHeight: W.rowMinHeight, alignment: .topLeading)
    }
}

extension PhoneWorkspace {
    /// What VoiceOver says for the row: the state first, then the counts as
    /// words.
    func spoken(host: PhoneMachine) -> String {
        var parts = [state.spoken, name, detail, age]
        if machine != host { parts.append(machine.name) }
        if added > 0 || removed > 0 { parts.append(PhoneFormat.spokenCounts(added: added, removed: removed)) }
        return parts.joined(separator: ", ")
    }
}

private struct MachineTag: View {
    var machine: PhoneMachine

    var body: some View {
        HStack(spacing: W.machineGap) {
            PhoneDot(color: machine.color, size: W.machineDot)
            Text(machine.shortName)
                .phoneFont(W.machineSize)
                .foregroundStyle(machine.color)
                .lineLimit(1)
        }
        .fixedSize()
    }
}

/// "+32 -4": the plus part in `add`, the minus part in `del`.
private struct Counts: View {
    var added: Int
    var removed: Int

    var body: some View {
        (Text("+\(PhoneFormat.count(added))").foregroundStyle(C.add)
            + Text(" ")
            + Text("-\(PhoneFormat.count(removed))").foregroundStyle(C.del))
            .phoneFont(W.countsSize, mono: true)
            .lineLimit(1)
            .fixedSize()
    }
}
