import Foundation

/// The chat of test D2 and its stream. The same for every candidate and
/// every run: the numbers come from a fixed start.
public enum Fixture {
    public static let messageCount = 5_000
    /// The text that ends the stream. A snapshot at the end must show it.
    public static let endMark = "END-OF-STREAM"

    private struct Dice {
        var state: UInt64
        mutating func roll(_ sides: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(sides))
        }
    }

    private static let words = [
        "the", "engine", "reads", "a", "terminal", "and", "writes", "its", "log", "before", "it", "sends", "bytes", "to", "each",
        "viewer", "workspace", "branch", "commit", "test", "passes", "fails", "with", "error", "in", "file", "function", "returns",
        "value", "when", "host", "restarts", "socket", "frame", "stream", "position", "epoch", "snapshot", "résumé", "naïve", "日本語",
    ]

    private static func sentence(_ dice: inout Dice, words count: Int) -> String {
        (0..<count).map { _ in words[dice.roll(words.count)] }.joined(separator: " ")
    }

    private static func code(_ dice: inout Dice, lines: Int) -> String {
        (0..<lines).map { line in
            String(repeating: "    ", count: dice.roll(3)) + "let v\(line) = " + sentence(&dice, words: 2 + dice.roll(6)).replacingOccurrences(of: " ", with: "_") + "()"
        }.joined(separator: "\n")
    }

    /// 5,000 messages. A user message is one paragraph. An assistant message
    /// has 1 to 5 blocks: paragraphs, sometimes code of 5 to 40 lines, sometimes a tool line.
    public static func chat() -> Chat {
        var dice = Dice(state: 2026)
        var blockID = 0
        func block(_ kind: BlockKind, _ text: String) -> Block {
            blockID += 1
            return Block(id: blockID, kind: kind, text: text)
        }
        var messages: [Message] = []
        messages.reserveCapacity(messageCount)
        for id in 1...messageCount {
            if id % 2 == 1 {
                messages.append(Message(id: id, role: .user, blocks: [block(.paragraph, sentence(&dice, words: 5 + dice.roll(40)))]))
                continue
            }
            var blocks: [Block] = []
            for _ in 0..<(1 + dice.roll(5)) {
                switch dice.roll(6) {
                case 0: blocks.append(block(.code, code(&dice, lines: 5 + dice.roll(36))))
                case 1: blocks.append(block(.tool, "Bash: cargo test -p " + sentence(&dice, words: 2)))
                default: blocks.append(block(.paragraph, sentence(&dice, words: 20 + dice.roll(120))))
                }
            }
            messages.append(Message(id: id, role: .assistant, blocks: blocks))
        }
        return Chat(messages: messages)
    }

    /// A stream of `count` events for the end of `chat()`: one new assistant
    /// message, then words, with a new block each 150 events (paragraph,
    /// code, paragraph, ...). The last event is the text `endMark`.
    public static func stream(count: Int) -> [StreamEvent] {
        var dice = Dice(state: 7)
        var events: [StreamEvent] = [.beginMessage(id: messageCount + 1, role: .assistant)]
        var blockID = 1_000_000
        var kinds: [BlockKind] = []
        while events.count < count - 1 {
            if (events.count - 1) % 150 == 0 {
                blockID += 1
                let kind: BlockKind = kinds.count % 2 == 0 ? .paragraph : .code
                kinds.append(kind)
                events.append(.beginBlock(id: blockID, kind: kind))
                continue
            }
            let word = words[dice.roll(words.count)]
            // Code gets a line end now and then, so it grows down and not only right.
            let end = kinds.last == .code && dice.roll(6) == 0 ? "\n" : " "
            events.append(.text(word + end))
        }
        events.append(.text(endMark))
        return events
    }
}
