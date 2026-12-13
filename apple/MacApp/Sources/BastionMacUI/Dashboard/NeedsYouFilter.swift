import SwiftUI

/// The selector shares Home's kinds. Counts include the entire queue, even when a group is hidden.
struct NeedsYouFilter {
    let head: String
    let rest: String
    private(set) var counts: [HomeNeedKind: Int] = [:]
    private(set) var chief: [NeedsYouChief] = []
    private(set) var waiting: [NeedsYouItem] = []
    private(set) var failed: [NeedsYouItem] = []
    private(set) var tests: [NeedsYouTest] = []
    private(set) var todos: [NeedsYouToDo] = []

    init(_ entries: [NeedsYouEntry], kind: HomeNeedKind?) {
        var chiefCount = 0, waits = 0, failures = 0
        for entry in entries {
            let category = HomeNeedKind(entry)
            counts[category, default: 0] += 1
            let show = kind == nil || kind == category
            switch entry {
            case .chief(let item):
                chiefCount += 1
                if show { chief.append(item) }
            case .agent(let item) where item.waits:
                waits += 1
                if show { waiting.append(item) }
            case .agent(let item):
                failures += 1
                if show { failed.append(item) }
            case .test(let item):
                if show { tests.append(item) }
            case .todo(let item):
                if show { todos.append(item) }
            }
        }
        let more = entries.count - chiefCount - waits - failures
        (head, rest) = NeedsYouWords.head(chief: chiefCount, waiting: waits, failed: failures, more: more)
    }

    /// “Later” can put a waiting agent after a failure in the source. Walk the groups as drawn.
    var rows: [NeedsYouEntry] {
        chief.map(NeedsYouEntry.chief) + waiting.map(NeedsYouEntry.agent) + failed.map(NeedsYouEntry.agent)
            + tests.map(NeedsYouEntry.test) + todos.map(NeedsYouEntry.todo)
    }

    func neighbor(of focused: String?, key: KeyEquivalent, modifiers: EventModifiers) -> String? {
        guard key == .upArrow || key == .downArrow, modifiers.intersection([.command, .control, .option, .shift]).isEmpty,
            let focused else { return nil }
        let rows = rows
        guard let index = rows.firstIndex(where: { $0.id == focused }) else { return nil }
        let next = index + (key == .downArrow ? 1 : -1)
        return rows.indices.contains(next) ? rows[next].id : nil
    }
}
