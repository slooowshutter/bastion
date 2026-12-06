import SwiftUI

// Card A1101 (CONTRACTS-11.md 7.7). The Talks page of the Ideas tab: the
// switch Ideas | Talks under the Talk panel, and the rows of the talks, in the
// look of the rows of the ideas.

private typealias C = PhoneTheme.Color
private typealias W = PhoneTheme.Workspaces
private typealias I = PhoneTheme.Ideas
private typealias T = PhoneTheme.Talks

extension PhoneTheme {
    /// Card A1101: the switch of the Ideas tab, the Talks list, a talk and
    /// the Voice sheet, on the scale of the Ideas tab.
    enum Talks {
        /// A control that does nothing now (a Talk with no host).
        static let dimmed: Double = 0.4
        static let switchTop: CGFloat = 20
        static let switchHeight: CGFloat = 36
        static let switchRadius: CGFloat = 11
        static let switchInset: CGFloat = 3
        static let switchSize: CGFloat = 13.5
        /// The field under the switch, on the Ideas page.
        static let fieldTop: CGFloat = 14
        static let resumeHeight: CGFloat = 30
        static let resumeSide: CGFloat = 14
        static let resumeIcon: CGFloat = 11
        static let liveTitleSize: CGFloat = 13
        static let voiceIcon: CGFloat = 12
        static let chevron: CGFloat = 11
        // A talk.
        static let dividerTop: CGFloat = 32
        static let dividerBottom: CGFloat = 18
        static let dividerGap: CGFloat = 10
        static let summaryTop: CGFloat = 24
        static let summaryInside: CGFloat = 14
        static let summaryRadius: CGFloat = 14
        static let summaryHeadGap: CGFloat = 6
        static let linesTop: CGFloat = 22
        static let cardInside: CGFloat = 12
        static let cardRadius: CGFloat = 12
        static let cardIcon: CGFloat = 13
        static let cardGap: CGFloat = 10
        static let cardTitleSize: CGFloat = 15
        static let cardLineSize: CGFloat = 13.5
        static let barTop: CGFloat = 10
        static let barBottom: CGFloat = 10
        static let barHeight: CGFloat = 54
        static let barRadius: CGFloat = 16
        static let barSize: CGFloat = 17
        static let barIcon: CGFloat = 17
        // The Voice sheet.
        static let checkSize: CGFloat = 15
        /// Card A2803: the space between the capitals of a provider's name.
        static let providerTracking: CGFloat = 0.6
        static let rowHeight: CGFloat = 52
        static let groupTop: CGFloat = 22
    }
}

/// The pages of the Ideas tab. Card A1803: Asks, every Build it (CONTRACTS-18.md 7).
enum IdeasPage: String, CaseIterable, Sendable {
    case ideas, talks, asks

    var title: String {
        switch self {
        case .ideas: "Ideas"
        case .talks: "Talks"
        case .asks: "Asks"
        }
    }
}

/// One row of the Talks list.
struct TalkRow: Identifiable, Equatable, Sendable {
    var id: String
    /// The title of the talk, else the owner's first line.
    var title: String
    /// "12 min · 3 ideas".
    var detail: String
    /// "now", "12m", "3h", "2d", from the start of its last part.
    var age: String
    /// Its last part runs: the row says "Now".
    var running: Bool
}

/// The rows of one day or span, under its head.
struct TalkSection: Identifiable, Equatable, Sendable {
    var title: String
    var rows: [TalkRow]
    var id: String { title }
}

/// Ideas | Talks, under the Talk panel: one track, the page on screen raised.
struct IdeasPageSwitch: View {
    @Binding var page: IdeasPage

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let factor = PhoneTheme.factor(setting)
        HStack(spacing: 0) {
            ForEach(IdeasPage.allCases, id: \.self) { item in
                let on = item == page
                Button {
                    page = item
                } label: {
                    Text(item.title)
                        .phoneFont(T.switchSize, on ? .semibold : .medium)
                        .foregroundStyle(on ? C.text : C.mute)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .phoneMinHeight(T.switchHeight - 2 * T.switchInset, text: T.switchSize)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: (T.switchRadius - T.switchInset) * min(factor, 1.3), style: .continuous)
                                    .fill(C.hover)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: (T.switchRadius - T.switchInset) * min(factor, 1.3), style: .continuous)
                                            .strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
                            }
                        }
                        .contentShape(Rectangle())
                        .tapTarget(height: T.switchHeight - 2 * T.switchInset)
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(on ? [.isSelected] : [])
                .accessibilityIdentifier("ideas.page.\(item.rawValue)")
            }
        }
        .padding(T.switchInset)
        .background(RoundedRectangle(cornerRadius: T.switchRadius * min(factor, 1.3), style: .continuous).fill(C.raised))
        .animation(.easeOut(duration: 0.18), value: page)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ideas.pages")
    }
}

/// One talk in the list: its title and its age, then its length and its ideas.
struct TalkRowView: View {
    var row: TalkRow

    var body: some View {
        VStack(alignment: .leading, spacing: W.rowLineGap) {
            HStack(alignment: .firstTextBaseline, spacing: W.detailGap) {
                Text(verbatim: row.title)
                    .phoneFont(W.nameSize, .medium)
                    .foregroundStyle(C.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if row.running {
                    HStack(spacing: W.machineGap) {
                        PhoneDot(color: C.add, size: W.machineDot, pulses: true)
                        Text(TalkRowView.now)
                            .phoneFont(W.ageSize, .medium)
                            .foregroundStyle(C.add)
                    }
                    .fixedSize()
                } else {
                    Text(row.age)
                        .phoneFont(W.ageSize)
                        .foregroundStyle(C.mute)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            Text(verbatim: row.detail)
                .phoneFont(W.detailSize)
                .foregroundStyle(C.soft)
                .lineLimit(1)
        }
        .padding(.vertical, W.rowVertical)
        .frame(maxWidth: .infinity, minHeight: W.rowMinHeight, alignment: .leading)
    }

    nonisolated static let now = "Now"
}

/// The Talks page: the note of the list, then the talks by day.
struct TalksPage: View {
    var sections: [TalkSection]
    var note: IdeasNote?
    var open: @MainActor @Sendable (String) -> Void
    var refresh: @MainActor @Sendable () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let note {
                IdeasNoteLine(text: note.text(.talks), failed: note.isFailure, refresh: refresh)
            }
            if sections.isEmpty, note == nil {
                Text(TalksPage.empty)
                    .phoneFont(I.stepSize, lineHeight: I.stepLine)
                    .foregroundStyle(C.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, PhoneTheme.Metric.side)
                    .padding(.top, W.groupTopFirst)
                    .accessibilityIdentifier("talks.empty")
            }
            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                WorkspaceGroupHead(title: section.title, count: section.rows.count, first: index == 0)
                ForEach(Array(section.rows.enumerated()), id: \.element.id) { place, row in
                    Button { open(row.id) } label: { TalkRowView(row: row) }
                        .buttonStyle(PhoneCardRowStyle(first: place == 0, last: place == section.rows.count - 1))
                        .accessibilityLabel(Self.spoken(row))
                        .accessibilityHint("Opens the talk")
                        .accessibilityIdentifier("talk.\(row.id)")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("talks.list")
    }

    static let empty = "Every talk shows here with what was said, and you can take any of them up again. Tap Talk to start one."

    nonisolated static func spoken(_ row: TalkRow) -> String {
        [row.title, row.detail, row.running ? "talking now" : row.age].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// The sections of the list: Today, Yesterday, Previous 7 days and
    /// Earlier, by the start of each talk's last part, in the host's order.
    nonisolated static func sections(_ talks: [PhoneTalk], now: Date, calendar: Calendar = .current) -> [TalkSection] {
        var sections: [TalkSection] = []
        for talk in talks {
            let last = PhoneTalk.date(talk.lastStartedMs)
            let title = IdeasScreen.sectionTitle(last, now: now, calendar: calendar)
            let row = TalkRow(
                id: talk.talkID, title: talk.heading, detail: talk.lengthAndIdeas,
                age: PhoneFormat.age(seconds: max(0, Int(now.timeIntervalSince(last)))), running: talk.running)
            if let index = sections.firstIndex(where: { $0.title == title }) {
                sections[index].rows.append(row)
            } else {
                sections.append(TalkSection(title: title, rows: [row]))
            }
        }
        return sections
    }
}

/// The line above a list that is not there: why, and "Try again" after a failure.
struct IdeasNoteLine: View {
    var text: String
    var failed: Bool
    var refresh: @MainActor @Sendable () async -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: PhoneTheme.Metric.side) {
            Text(text)
                .phoneFont(W.detailSize)
                .foregroundStyle(C.mute)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("ideas.note")
            if failed {
                Button { Task { await refresh() } } label: {
                    Text(PairingTexts.tryAgain)
                        .phoneFont(W.detailSize, .medium)
                        .foregroundStyle(C.text)
                        .tapTarget()
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityIdentifier("ideas.tryAgain")
            }
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, W.groupTopFirst)
    }
}
