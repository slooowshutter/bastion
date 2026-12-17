import BastionKit
import Testing

@Test func a4608_searchAppliesOneSourceAndOneTrimmedTermAcrossKinds() {
    let entries: [BNOwnerMemory] = [
        .with { $0.words = "Review the café"; $0.kind = .brief },
        .with { $0.words = "Check contrast"; $0.kind = .rule },
        .with { $0.words = "Keep this order"; $0.kind = .brief }
    ]
    let blank = OwnerMemoryBook.Search("  \t \n")
    #expect(!blank.active)
    let expected = blank.groups(in: entries)
    #expect(expected.map(\.kind) == [.rule, .brief])
    #expect(expected.last?.entries == [entries[0], entries[2]])
    for query in [" You ", "\n yOu SAID IT\t", "said"] {
        let search = OwnerMemoryBook.Search(query)
        #expect(search.active)
        #expect(search.groups(in: entries).map(\.entries) == expected.map(\.entries))
    }
    for missing in ["Chat", "Decision", "BRIEF.md", "Guess", "From a file"] {
        #expect(OwnerMemoryBook.Search(missing).groups(in: entries).isEmpty)
    }
    #expect(OwnerMemoryBook.Search("  CAFE ").groups(in: entries).first?.entries == [entries[0]])
    #expect(OwnerMemoryBook.Search(" briefs ").groups(in: entries).first?.entries == [entries[0], entries[2]])
    #expect(OwnerMemoryBook.Search("You").groups(in: []).isEmpty)
}
