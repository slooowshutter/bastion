import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias N = PhoneTheme.NeedsYou

struct NeedsYouDoneToday: View {
    struct Entry: Identifiable {
        let id: NeedsYouAnswerKey
        let workspace: String
        let machine: String
        let answer: String
        let date: Date
        let expires: Date?

        func visible(at now: Date, calendar: Calendar) -> Bool {
            date <= now && calendar.isDate(date, inSameDayAs: now) && (expires.map { $0 > now } ?? true)
        }
    }

    let model: PhoneModel
    let filter: NeedsYouFilter
    var answers: NeedsYouAnswers?
    var presented: @MainActor () -> Bool = { false }
    @Environment(\.calendar) private var calendar
    @State private var expanded = false

    struct Review {
        let source: PhoneToolActivity.Identity
        let generation: Int
        let device: String
        let machine: String
        let clock: PhoneModel.HostClock
        let space: BNWorkspace
        let project: BNProject
        let progress: BNWorkspaceProgress

        func local(_ ms: UInt64) -> Date {
            Date(timeIntervalSince1970: Double(ms) / 1000 - clock.offset)
        }
    }

    // Only the live progress stream can confirm an answer. Neither sending it
    // nor losing its open row says what the Mac actually saved.
    static func reviews(in model: PhoneModel, filter: NeedsYouFilter, now: Date) -> [Review] {
        guard filter.kind == .all || filter.kind == .test else { return [] }
        var reviews: [Review] = []
        for record in model.hosts {
            guard filter.recordID.map({ $0.utf8.elementsEqual(record.id.utf8) }) ?? true,
                  filter.projectID.map({ $0.recordID.utf8.elementsEqual(record.id.utf8) }) ?? true,
                  let (host, source, generation) = model.agentSource(on: record.id),
                  let pin = source.hostID, let connection = source.connectionID, let epoch = source.epoch else { continue }
            let identity = PhoneToolActivity.Identity(recordID: host.id, hostID: pin, connection: connection,
                                                      generation: generation, epoch: epoch)
            guard let clock = model.turnClock(on: identity)?.host else { continue }
            for space in host.work.workspaces {
                let id = space.workspaceID
                guard !id.isEmpty, let progress = host.work.progress[id], !progress.tests.isEmpty,
                      progress.tests.count <= Limits.testItemsMax, progress.workspaceID.utf8.elementsEqual(id.utf8),
                      progress.unknownFields.data.isEmpty,
                      filter.projectID.map({ $0.projectID.utf8.elementsEqual(space.projectID.utf8) }) ?? true,
                      let project = NeedsYouTestTarget.project(on: host, workspace: id, created: space.createdMs,
                                                              branch: space.branch, projectID: space.projectID),
                      project.createdMs > 0, project.createdMs <= space.createdMs else { continue }
                let review = Review(source: identity, generation: source.commandGeneration, device: source.deviceID,
                                    machine: source.machine, clock: clock, space: space, project: project, progress: progress)
                if review.local(progress.updatedMs) <= now { reviews.append(review) }
            }
        }
        return reviews
    }

    static func entries(in model: PhoneModel, filter: NeedsYouFilter, now: Date, calendar: Calendar) -> [Entry] {
        entries(in: reviews(in: model, filter: filter, now: now), now: now, calendar: calendar)
    }

    private static func entries(in reviews: [Review], now: Date, calendar: Calendar) -> [Entry] {
        var entries: [Entry] = []
        for review in reviews {
            let progress = review.progress
            let space = review.space
            let items = Dictionary(grouping: progress.tests, by: \.id)
            for test in progress.tests {
                guard !test.id.isEmpty, items[test.id]?.count == 1, test.unknownFields.data.isEmpty,
                      !test.title.isEmpty, test.title.utf8.count <= Limits.testTextMaxBytes,
                      test.answeredMs >= space.createdMs, test.answeredMs <= progress.updatedMs else { continue }
                let answer: String
                let expires: Date?
                switch test.answer {
                case .works where test.laterUntilMs == 0 && test.note.isEmpty:
                    answer = "Works"
                    expires = nil
                case .doesNotWork where test.laterUntilMs == 0 && test.note.utf8.count <= Limits.testNoteMaxBytes:
                    answer = "Does not work"
                    expires = nil
                case .later where test.note.isEmpty && test.laterUntilMs > test.answeredMs
                        && test.laterUntilMs - test.answeredMs == UInt64(Limits.testLaterFor * 1000):
                    answer = "Later"
                    expires = review.local(test.laterUntilMs)
                default: continue
                }
                let entry = Entry(id: .init(recordID: review.source.recordID, workspaceID: space.workspaceID, itemID: test.id),
                                  workspace: space.label, machine: review.machine, answer: answer,
                                  date: review.local(test.answeredMs), expires: expires)
                if entry.visible(at: now, calendar: calendar) { entries.append(entry) }
            }
        }
        return entries.sorted { left, right in
            if left.date != right.date { return left.date > right.date }
            let a = left.id, b = right.id
            return (a.recordID, a.workspaceID, a.itemID) < (b.recordID, b.workspaceID, b.itemID)
        }
    }

    var body: some View {
        let now = Date()
        let reviews = Self.reviews(in: model, filter: filter, now: now)
        let rows = Self.entries(in: reviews, now: now, calendar: calendar)
        if !rows.isEmpty, let day = calendar.dateInterval(of: .day, for: now) {
            // Midnight and a Later deadline can pass without a progress event.
            let dates = Set([now, day.end] + rows.compactMap(\.expires)).sorted()
            TimelineView(.explicit(dates)) { tick in
                let visible = rows.filter { $0.visible(at: tick.date, calendar: calendar) }
                if !visible.isEmpty { section(visible) }
            }
        }
        if let answers, let visit = answers.listVisit {
            NeedsYouReopenTest(model: model, answers: answers, visit: visit, filter: filter, reviews: reviews, presented: presented)
                .id(visit)
            if !filter.isActive {
                NeedsYouChiefHistory(model: model, answers: answers, visit: visit, presented: presented)
                    .id(visit)
            }
        }
    }

    private func section(_ rows: [Entry]) -> some View {
        VStack(alignment: .leading, spacing: N.buttonGap) {
            Button { expanded.toggle() } label: {
                HStack(spacing: N.buttonGap) {
                    Image(systemName: "checkmark.circle").foregroundStyle(C.add)
                    Text("Done today").fixedSize(horizontal: false, vertical: true)
                    Text("\(rows.count)").monospacedDigit().foregroundStyle(C.soft)
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }
                .phoneFont(N.stepSize, .semibold)
                .foregroundStyle(C.text)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel("Done today")
            .accessibilityValue("\(rows.count), \(expanded ? "expanded" : "collapsed")")
            .accessibilityIdentifier("needsYou.doneToday")
            if expanded {
                ForEach(rows) { row in
                    let details = "\(row.machine) · \(row.answer) · \(row.date.formatted(date: .omitted, time: .shortened))"
                    VStack(alignment: .leading, spacing: N.labelGap) {
                        Text(verbatim: row.workspace).phoneFont(N.stepSize, .medium).foregroundStyle(C.text)
                        Text(verbatim: details).phoneFont(N.linkSize).foregroundStyle(C.soft)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: "\(row.workspace), \(details)"))
                    .accessibilityIdentifier("needsYou.doneToday.entry")
                }
            }
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, N.cardVertical)
    }
}
