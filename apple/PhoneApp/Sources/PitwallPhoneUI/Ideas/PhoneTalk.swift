import Foundation
import PitwallKit

// Card A1101 (CONTRACTS-11.md 7.7). A talk as the phone shows it: the rows of
// the Talks list (`list_talks`), and a whole talk (`read_talk`) with its
// parts, its lines and its ideas merged by time.

/// One line of a talk: said by the owner or by the agent.
struct PhoneTalkLine: Equatable, Sendable, Identifiable {
    /// From 1, on across the parts of a talk; a correction keeps its number.
    var seq: UInt32
    /// "owner" or "agent".
    var who: String
    var text: String
    var atMs: Int64
    var part: UInt32

    var id: UInt32 { seq }
    var owner: Bool { who == "owner" }

    /// The line as a transcript holds it: "Owner: …" or "Agent: …".
    var spoken: String { "\(owner ? "Owner" : "Agent"): \(text)" }

    init(seq: UInt32, who: String, text: String, atMs: Int64, part: UInt32) {
        self.seq = seq
        self.who = who
        self.text = text
        self.atMs = atMs
        self.part = part
    }

    init(_ line: PWTalkLine) {
        self.init(seq: line.seq, who: line.who, text: line.text, atMs: line.atMs, part: line.part)
    }
}

/// One part of a talk: the first, or a resume.
struct PhoneTalkPart: Equatable, Sendable, Identifiable {
    var part: UInt32
    var startedMs: Int64
    /// 0 while it runs.
    var endedMs: Int64
    var endReason: PWTalkEndReason
    /// ElevenLabs' summary after the end; empty until then.
    var summary: String

    var id: UInt32 { part }
    var started: Date { PhoneTalk.date(startedMs) }

    init(part: UInt32, startedMs: Int64, endedMs: Int64, endReason: PWTalkEndReason, summary: String) {
        self.part = part
        self.startedMs = startedMs
        self.endedMs = endedMs
        self.endReason = endReason
        self.summary = summary
    }

    init(_ part: PWTalkPart) {
        self.init(part: part.part, startedMs: part.startedMs, endedMs: part.endedMs, endReason: part.endReason, summary: part.summary)
    }
}

/// A talk: from `list_talks` (its last part only, no lines, no ideas) or
/// whole from `read_talk`.
struct PhoneTalk: Equatable, Sendable, Identifiable {
    var talkID: String
    var startedMs: Int64
    /// ElevenLabs' title of the first part; empty until then.
    var title: String
    /// The owner's first line, cut by the host.
    var firstLine: String
    var ideaCount: Int
    var lengthMs: Int64
    var parts: [PhoneTalkPart]
    var lines: [PhoneTalkLine]
    var ideas: [PhoneIdea]

    var id: String { talkID }

    init(
        talkID: String, startedMs: Int64, title: String, firstLine: String, ideaCount: Int, lengthMs: Int64, parts: [PhoneTalkPart],
        lines: [PhoneTalkLine] = [], ideas: [PhoneIdea] = []
    ) {
        self.talkID = talkID
        self.startedMs = startedMs
        self.title = title
        self.firstLine = firstLine
        self.ideaCount = ideaCount
        self.lengthMs = lengthMs
        self.parts = parts
        self.lines = lines
        self.ideas = ideas
    }

    init(_ talk: PWTalk) {
        self.init(
            talkID: talk.talkID, startedMs: talk.startedMs, title: talk.title, firstLine: talk.firstLine, ideaCount: Int(talk.ideaCount),
            lengthMs: talk.lengthMs, parts: talk.parts.map(PhoneTalkPart.init).sorted { $0.part < $1.part },
            lines: talk.lines.map(PhoneTalkLine.init).sorted { $0.seq < $1.seq }, ideas: talk.ideas.map(PhoneIdea.init))
    }

    var started: Date { Self.date(startedMs) }

    /// What names the talk: its title, else the owner's first line.
    var heading: String {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        let first = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        return first.isEmpty ? "A talk with no words yet" : first
    }

    /// Its last part runs now.
    var running: Bool { parts.last.map { $0.endedMs == 0 } ?? false }

    /// When the owner last talked in it: the start of its last part. The
    /// host sorts the list by it.
    var lastStartedMs: Int64 { parts.last?.startedMs ?? startedMs }

    /// "12 min · 3 ideas"; "40 s" for a short one, no count with no idea.
    var lengthAndIdeas: String {
        let length = Self.length(ms: lengthMs)
        switch ideaCount {
        case 0: return length
        case 1: return "\(length) · 1 idea"
        default: return "\(length) · \(ideaCount) ideas"
        }
    }

    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }

    /// A length as people say it: "40 s", "12 min", "1 h 5 min".
    static func length(ms: Int64) -> String {
        let seconds = Int(max(0, ms) / 1000)
        if seconds < 60 { return "\(seconds) s" }
        let minutes = (seconds + 30) / 60
        if minutes < 60 { return "\(minutes) min" }
        let (hours, rest) = (minutes / 60, minutes % 60)
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    /// "today at 14:22", "yesterday at 21:05", "Monday at 09:10" within a
    /// week, else "3 November at 18:40" (with its year when not this one).
    static func relative(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "HH:mm"
        let time = formatter.string(from: date)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case 0: return "today at \(time)"
        case 1: return "yesterday at \(time)"
        case 2..<7:
            formatter.dateFormat = "EEEE"
            return "\(formatter.string(from: date)) at \(time)"
        default:
            formatter.dateFormat = calendar.isDate(date, equalTo: now, toGranularity: .year) ? "d MMMM" : "d MMMM yyyy"
            return "\(formatter.string(from: date)) at \(time)"
        }
    }
}

/// One thing said or saved in a talk, in the order of time.
enum TalkItem: Equatable, Sendable, Identifiable {
    case line(PhoneTalkLine)
    case idea(PhoneIdea)

    var id: String {
        switch self {
        case .line(let line): "line.\(line.seq)"
        case .idea(let idea): "idea.\(idea.ideaID)"
        }
    }
}

/// One part of a talk with what was said and saved in it.
struct TalkPartBlock: Equatable, Sendable, Identifiable {
    var part: PhoneTalkPart
    var items: [TalkItem]

    var id: UInt32 { part.part }
}

extension PhoneTalk {
    /// The parts in order, each with its lines (by `seq`) and the ideas saved
    /// during it (an idea belongs to the last part that had started when it
    /// was saved, the first one for an idea from before it), each idea at
    /// its place in time among the lines: after every line said at or before
    /// its `createdMs`.
    var timeline: [TalkPartBlock] {
        var blocks = parts.sorted { $0.part < $1.part }.map { TalkPartBlock(part: $0, items: []) }
        guard !blocks.isEmpty else { return [] }
        var linesOf = Array(repeating: [PhoneTalkLine](), count: blocks.count)
        for line in lines.sorted(by: { $0.seq < $1.seq }) {
            linesOf[blocks.lastIndex { $0.part.part <= line.part } ?? 0].append(line)
        }
        var ideasOf = Array(repeating: [PhoneIdea](), count: blocks.count)
        for idea in ideas.sorted(by: { $0.createdMs != $1.createdMs ? $0.createdMs < $1.createdMs : $0.ideaID < $1.ideaID }) {
            ideasOf[blocks.lastIndex { $0.part.startedMs <= idea.createdMs } ?? 0].append(idea)
        }
        for index in blocks.indices {
            var said = linesOf[index][...]
            var saved = ideasOf[index][...]
            var items: [TalkItem] = []
            while let line = said.first {
                if let idea = saved.first, idea.createdMs < line.atMs {
                    items.append(.idea(idea))
                    saved.removeFirst()
                } else {
                    items.append(.line(line))
                    said.removeFirst()
                }
            }
            items += saved.map(TalkItem.idea)
            blocks[index].items = items
        }
        return blocks
    }
}
