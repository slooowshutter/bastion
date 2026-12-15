import SwiftUI

struct HabitBoardActivityVisit: Identifiable {
    let id = UUID()
    let target: HabitBook.Target
    let snapshot: BNHabitBook

    @MainActor
    func accepts(_ habit: String, visit: UUID?, current: HabitBook.Target?, book: HabitBook, chart: UUID) -> Bool {
        guard id == visit, current == target, book.snapshot == snapshot,
              book.activityVisit == chart, book.activity?.revision == snapshot.revision else { return false }
        return snapshot.habits.contains { $0.task.habitID == habit }
    }
}

@MainActor
struct HabitBoardActivity: View {
    let book: HabitBook
    let visit: HabitBoardActivityVisit
    let projects: [BNProject]
    let close: () -> Void
    let choose: (String, UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Around now").font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("habits.activityTitle")
                Spacer()
                Button("Close", action: close)
                    .accessibilityIdentifier("habits.closeActivity")
                    .keyboardShortcut(.cancelAction)
            }
            ScrollView {
                if book.snapshot != visit.snapshot {
                    Text("Habits changed. Close this view and refresh.")
                } else if let chart = book.activity {
                    let token = book.activityVisit
                    HabitActivityChart(
                        snapshot: visit.snapshot,
                        rows: HabitRows(visit.snapshot, projects: projects),
                        activity: chart
                    ) { id in
                        choose(id, token)
                    }
                } else if let message = book.activityMessage {
                    Text(verbatim: message)
                } else {
                    ProgressView("Reading activity…")
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding()
        #if os(macOS)
        .frame(width: 520, height: 330)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }
}
