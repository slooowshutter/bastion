import BastionKit
import Testing

@Test func a3650_sharedTextOmitsBlankFieldsAndPreservesTheOrderAndInternalLines() {
    let text = IdeaShare.text(title: " Routes ", body: "• Train\n• Bus\n", summary: " \n ", url: " https://example.org/route ")
    #expect(text == "Routes\n\n• Train\n• Bus\n\nhttps://example.org/route")
    #expect(IdeaShare.text(title: "", body: "", summary: "Outline", url: "") == "Outline")
    #expect(IdeaShare.text(title: " ", body: "\t", summary: "", url: "\n").isEmpty)
}
