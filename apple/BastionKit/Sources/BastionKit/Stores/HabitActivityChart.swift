import SwiftUI

struct HabitActivityTimeline {
    struct Mark: Identifiable, Equatable {
        enum Kind: String {
            case manual = "Manual report finished"
            case scheduled = "Scheduled report finished"
            case upcoming = "Scheduled report due"
        }

        let habitID: String
        let name: String
        let time: UInt64
        let index: Int
        let kind: Kind

        var id: String { "\(habitID).\(time).\(index)" }
        var label: String { "\(name). \(kind.rawValue) at \(HabitActivityTimeline.timestamp(time))" }
    }

    struct Group: Identifiable {
        let first: Mark
        var others: [Mark] = []
        var id: String { first.id }
    }

    let checked: UInt64
    let calls: [UInt64]
    let marks: [Mark]
    var start: UInt64 { checked - Limits.habitPastMs }
    var end: UInt64 { checked + Limits.habitFutureMs }

    init?(snapshot: BNHabitBook, rows: HabitRows, activity: BNHabitActivity) {
        guard activity.revision.utf8.elementsEqual(snapshot.revision.utf8),
              activity.checkedMs >= Limits.habitPastMs, activity.checkedMs <= Int64.max,
              activity.calls.count == Int(Limits.habitPastMs / Limits.habitBucketMs),
              rows.sorted.count == snapshot.habits.count,
              rows.sorted.allSatisfy({ snapshot.habits.contains($0.habit) }) else { return nil }
        checked = activity.checkedMs
        calls = activity.calls
        var events: [Mark] = []
        for row in rows.sorted {
            let name = "\(row.name) · \(row.projectName)"
            for (index, run) in row.habit.history.enumerated()
                where run.ranMs >= checked - Limits.habitPastMs && run.ranMs <= checked {
                events.append(Mark(habitID: row.id, name: name, time: run.ranMs, index: index,
                                   kind: run.manual ? .manual : .scheduled))
            }
            guard row.project != nil else { continue }
            for slot in row.slots where slot > checked && slot <= checked + Limits.habitFutureMs
                && !row.habit.skippedMs.contains(slot) {
                events.append(Mark(habitID: row.id, name: name, time: slot, index: 0, kind: .upcoming))
            }
        }
        marks = events.sorted { ($0.time, $0.id) < ($1.time, $1.id) }
    }

    static func timestamp(_ ms: UInt64) -> String {
        let seconds = Date(timeIntervalSince1970: Double(ms / 1_000)).formatted(.iso8601)
        let date = seconds.dropLast().replacingOccurrences(of: "T", with: " ")
        return date + String(format: ".%03d UTC", Int(ms % 1_000))
    }

    var ticks: [UInt64] {
        let step = Limits.habitAxisMs
        var time = start + (step - start % step) % step
        var result: [UInt64] = []
        while time <= end {
            result.append(time)
            time += step
        }
        return result
    }

    func fraction(_ ms: UInt64) -> CGFloat { CGFloat(ms - start) / CGFloat(end - start) }

    var heights: [CGFloat] {
        let peak = CGFloat(max(1, calls.max() ?? 0))
        return calls.map { CGFloat($0) / peak }
    }

    // Share a menu only when the hit areas would overlap. Guides stay at their real times.
    func groups(width: CGFloat, target: CGFloat) -> [Group] {
        var result: [Group] = []
        for mark in marks {
            if let last = result.indices.last, (fraction(mark.time) - fraction(result[last].first.time)) * width < target {
                result[last].others.append(mark)
            } else {
                result.append(Group(first: mark))
            }
        }
        return result
    }
}

@MainActor
struct HabitActivityChart: View {
    private let timeline: HabitActivityTimeline?
    private let choose: @MainActor (String) -> Void

    init(snapshot: BNHabitBook, rows: HabitRows, activity: BNHabitActivity, choose: @escaping @MainActor (String) -> Void) {
        timeline = HabitActivityTimeline(snapshot: snapshot, rows: rows, activity: activity)
        self.choose = choose
    }

    func select(_ mark: HabitActivityTimeline.Mark) {
        guard timeline?.marks.contains(mark) == true else { return }
        choose(mark.habitID)
    }

    var body: some View {
        if let timeline, let last = timeline.calls.last {
            VStack(alignment: .leading, spacing: 4) {
                let minutes = Limits.habitBucketMs / 60_000
                Text(verbatim: "\(last) completed tool \(last == 1 ? "call" : "calls") in the last \(minutes) min")
                    .font(.subheadline.weight(.medium))
                Text(verbatim: "Read \(HabitActivityTimeline.timestamp(timeline.checked))")
                    .font(.caption).foregroundStyle(.secondary)
                plot(timeline)
                if timeline.marks.isEmpty {
                    Text("No reports in this window.").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("\(Image(systemName: "square.fill")) Finished   \(Image(systemName: "circle")) Due")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("habits.activity.chart")
        } else {
            Text("Activity unavailable. Refresh habits.")
        }
    }

    private func plot(_ timeline: HabitActivityTimeline) -> some View {
        GeometryReader { proxy in
            let target: CGFloat = 44
            let width = max(0, proxy.size.width - target)
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    func x(_ ms: UInt64) -> CGFloat { target / 2 + width * timeline.fraction(ms) }
                    let bottom = size.height - 20
                    var guides = Path()
                    guides.move(to: CGPoint(x: x(timeline.start), y: bottom))
                    guides.addLine(to: CGPoint(x: x(timeline.end), y: bottom))
                    for mark in timeline.marks {
                        guides.move(to: CGPoint(x: x(mark.time), y: target))
                        guides.addLine(to: CGPoint(x: x(mark.time), y: bottom))
                    }
                    context.stroke(guides, with: .color(.secondary.opacity(0.35)), lineWidth: 1)

                    // Counts are constant within a bucket. Stop exactly at the read boundary.
                    var line = Path()
                    for (i, height) in timeline.heights.enumerated() {
                        let time = timeline.start + UInt64(i) * Limits.habitBucketMs
                        let y = bottom - (bottom - target) * height
                        let point = CGPoint(x: x(time), y: y)
                        if i == 0 { line.move(to: point) } else { line.addLine(to: point) }
                        line.addLine(to: CGPoint(x: x(time + Limits.habitBucketMs), y: y))
                    }
                    context.stroke(line, with: .color(.accentColor), lineWidth: 2)
                    var read = Path()
                    read.move(to: CGPoint(x: x(timeline.checked), y: target))
                    read.addLine(to: CGPoint(x: x(timeline.checked), y: bottom))
                    context.stroke(read, with: .color(.primary), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    let spacing = width * timeline.fraction(timeline.start + Limits.habitAxisMs)
                    for tick in timeline.ticks {
                        let hour = String(format: "%02d", Int(tick / 3_600_000 % 24))
                        let label = Text(verbatim: hour).font(.system(size: max(1, min(12, spacing / 2)),
                                                                     design: .monospaced)).foregroundColor(.secondary)
                        context.draw(label, at: CGPoint(x: x(tick), y: bottom + 12))
                    }
                }
                .accessibilityLabel("Completed tool calls per interval, oldest first")
                .accessibilityValue(timeline.calls.map { String($0) }.joined(separator: ", "))
                ForEach(timeline.groups(width: width, target: target)) { group in
                    control(group, target: target)
                        .position(x: target / 2 + width * timeline.fraction(group.first.time), y: target / 2)
                }
            }
        }
        .frame(height: 130)
    }

    @ViewBuilder private func control(_ group: HabitActivityTimeline.Group, target: CGFloat) -> some View {
        let first = group.first
        let icon = Image(systemName: first.kind == .upcoming ? "circle" : "square.fill")
        if group.others.isEmpty {
            Button { select(first) } label: {
                icon.frame(width: target, height: target).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(first.label)
            .accessibilityIdentifier("habits.activity.mark.\(first.id)")
            .help(first.label)
        } else {
            let marks = [first] + group.others
            Menu {
                ForEach(marks) { mark in
                    Button(mark.label) { select(mark) }
                        .accessibilityIdentifier("habits.activity.mark.\(mark.id)")
                }
            } label: {
                HStack(spacing: 2) {
                    icon
                    if first.kind != .upcoming && marks.contains(where: { $0.kind == .upcoming }) {
                        Image(systemName: "circle")
                    }
                    Text("\(marks.count)")
                }
                .font(.caption).lineLimit(1).minimumScaleFactor(0.6)
                .frame(width: target, height: target).contentShape(Rectangle())
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .accessibilityLabel("Choose from \(marks.count) reports")
            .accessibilityIdentifier("habits.activity.group.\(first.id)")
        }
    }
}
