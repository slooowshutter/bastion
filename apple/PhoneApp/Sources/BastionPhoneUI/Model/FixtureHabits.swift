import BastionKit

#if DEBUG || targetEnvironment(simulator)
extension BNHabitBook {
    mutating func applyFixtureChange(_ request: BNChangeHabit, to host: BNHostSnapshot, now: UInt64) -> Bool {
        let week = Limits.habitWeekMs
        guard request.expectedRevision == revision, now >= week, now >= Limits.habitEpochMs,
              now <= UInt64(Int64.max) - week else { return false }
        func project(_ task: BNHabitDraft) -> BNProject? {
            let matching = host.projects.filter { $0.projectID == task.projectID }
            guard matching.count == 1, let match = matching.first, !match.chief,
                  match.createdMs == task.projectCreatedMs else { return nil }
            return match
        }
        switch request.action {
        case .create(let task):
            guard habits.count < Limits.habitMax, BastionID.isValid(task.habitID),
                  !habits.contains(where: { $0.task.habitID == task.habitID }),
                  let original = project(task), original.name.utf8.elementsEqual(task.projectName.utf8) else { return false }
            var row = BNHabit()
            row.task = task
            row.createdMs = now
            row.nextMs = now + week - (now - Limits.habitEpochMs) % week
            habits.insert(row, at: 0)
        case .pause(let id):
            guard let index = habits.firstIndex(where: { $0.task.habitID == id }), habits[index].nextMs > 0 else { return false }
            habits[index].nextMs = 0
            habits[index].skippedMs = []
        case .runNow(let id):
            guard let index = habits.firstIndex(where: { $0.task.habitID == id }),
                  let match = project(habits[index].task) else { return false }
            var run = BNHabitRun()
            run.manual = true
            run.fromMs = now - week
            run.toMs = now
            run.ranMs = now
            run.workspaces = UInt64(host.workspaces.count {
                $0.projectID == match.projectID && ($0.state == .ready || $0.state == .archived)
            })
            habits[index].history = [run] + Array(habits[index].history.prefix(Limits.habitHistory - 1))
        default: return false
        }
        revision = BastionID.make()
        return true
    }
}
#endif
