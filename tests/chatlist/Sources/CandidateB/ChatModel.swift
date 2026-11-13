import ChatBenchCore
import Foundation
import Observation

@MainActor
@Observable
final class BlockModel: Identifiable {
    let id: Int
    let kind: BlockKind
    var text: String

    init(id: Int, kind: BlockKind, text: String) {
        self.id = id
        self.kind = kind
        self.text = text
    }

    /// The Markdown source the package renders for this block. A paragraph is
    /// its escaped text so that a `#` or a `*` stays a character. Code is a
    /// fenced code block.
    var markdownSource: String {
        switch kind {
        case .paragraph:
            MarkdownEscape.escape(text)
        case .code:
            "```\n" + text + "\n```"
        case .tool:
            text
        }
    }
}

@MainActor
@Observable
final class MessageModel: Identifiable {
    let id: Int
    let role: Role
    var blocks: [BlockModel]

    init(message: Message) {
        id = message.id
        role = message.role
        blocks = message.blocks.map { BlockModel(id: $0.id, kind: $0.kind, text: $0.text) }
    }
}

/// The whole chat as observable objects. One message and one block is one
/// object, so appending text to the last block tells only its own view to
/// draw again.
@MainActor
@Observable
final class ChatModel {
    var messages: [MessageModel]

    init(messages: [MessageModel]) {
        self.messages = messages
    }

    init(chat: Chat) {
        messages = chat.messages.map(MessageModel.init(message:))
    }

    /// The same change as `Chat.apply`, on the models.
    func apply(_ event: StreamEvent) {
        switch event {
        case .beginMessage(let id, let role):
            messages.append(MessageModel(message: Message(id: id, role: role, blocks: [])))
        case .beginBlock(let id, let kind):
            guard let last = messages.last else { return }
            last.blocks.append(BlockModel(id: id, kind: kind, text: ""))
        case .text(let more):
            guard let last = messages.last, let block = last.blocks.last else { return }
            block.text += more
        }
    }

    /// Text of the last block, what a copy of it would give.
    var lastBlockText: String {
        messages.last?.blocks.last?.text ?? ""
    }
}

enum MarkdownEscape {
    private static let specials: Set<Character> = [
        "\\", "`", "*", "_", "{", "}", "[", "]", "(", ")", "#", "+", "-", ".", "!", "|", ">", "~", "<",
    ]

    /// Prefixes every character that Markdown would read as a mark with a
    /// backslash, so a plain paragraph stays plain.
    static func escape(_ text: String) -> String {
        var out = String()
        out.reserveCapacity(text.utf8.count + 16)
        for character in text {
            if specials.contains(character) {
                out.append("\\")
            }
            out.append(character)
        }
        return out
    }
}
