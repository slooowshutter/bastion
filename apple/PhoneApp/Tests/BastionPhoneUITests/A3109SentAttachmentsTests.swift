import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func sentEntry(_ id: String, text: String = "", files: [String] = [], author: PromptAuthor = .owner) -> ChatEntry {
    var item = BNItem()
    item.kind = .userMessage
    item.itemID = id
    if !text.isEmpty {
        var block = BNPromptBlock()
        block.text = text
        item.blocks.append(block)
    }
    for (index, name) in files.enumerated() {
        var block = BNPromptBlock()
        block.attachment.path = ".context/attachments/part-\(index)/\(name)"
        item.blocks.append(block)
    }
    var entry = ChatEntry(id: id, turnID: "turn-\(id)", tsMs: 0, body: .item(item))
    entry.author = author
    return entry
}

@MainActor private func sentChat(_ id: String, _ entries: [ChatEntry]) -> PhoneRoot.ChatContent {
    var state = ChatState()
    state.chat.chatID = id
    state.entries = entries
    return PhoneRoot.chatContent(of: .init(
        chatID: id, state: state, machine: .home, answers: [:], failed: [], timeZone: .gmt, locale: Locale(identifier: "en_US_POSIX")))
}

@MainActor @Test func a3109_fileOnlyAndMixedPromptsKeepTheNamesInOrderBesideTheText() throws {
    let names = ["z.png", "a.txt", "a.txt"]
    let text = "  Keep *my* text\n"
    let content = sentChat("chat", [
        sentEntry("photo", files: ["Screen shot.jpg"]),
        sentEntry("mixed", text: text, files: names),
        sentEntry("plain", text: "Hello"),
        sentEntry("other", text: "From another author", files: ["hidden.txt"], author: .agent),
    ])
    #expect(content.blocks.map(\.id) == ["photo", "mixed", "plain", "other"])
    #expect(content.attachmentNames == ["photo": ["Screen shot.jpg"], "mixed": names])
    func bubble(_ id: String) throws -> OwnerMessage {
        let entry = try #require(content.blocks.first { $0.id == id })
        guard case .owner(let time, let body) = entry.block else { throw PhoneTestFailure("Missing owner bubble") }
        return OwnerMessage(time: time, text: body, attachmentNames: content.attachmentNames[id] ?? [])
    }
    let photo = try bubble("photo")
    #expect(photo.text.isEmpty)
    #expect(photo.spoken == "You, \(photo.time), Attachment, Screen shot.jpg")
    let mixed = try bubble("mixed")
    #expect(mixed.text == text)
    #expect(mixed.spoken == "You, \(mixed.time), \(text), Attachment, z.png, Attachment, a.txt, Attachment, a.txt")
    let plain = try bubble("plain")
    #expect(plain.spoken == "You, \(plain.time), Hello")
}

@MainActor @Test func a3109_sameItemIDOnAnotherConversationNeverInheritsAFilename() {
    let first = [sentEntry("item", files: ["first.pdf"])]
    #expect(sentChat("a", first).attachmentNames["item"] == ["first.pdf"])
    #expect(sentChat("a", first).attachmentNames["item"] == ["first.pdf"])
    #expect(sentChat("b", [sentEntry("item", text: "New message")]).attachmentNames.isEmpty)
    #expect(sentChat("b", [sentEntry("item", files: ["second.png"])]).attachmentNames["item"] == ["second.png"])
    #expect(sentChat("a", first).attachmentNames["item"] == ["first.pdf"])
}
