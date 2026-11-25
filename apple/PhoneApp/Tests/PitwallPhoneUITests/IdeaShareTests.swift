import Testing
@testable import PitwallPhoneUI

/// Share of an idea: its parts in order, one empty line apart, and an empty
/// part is left out (owner, 24 Nov 2026).
@Test func ideaShare_textKeepsEachPartOnceAndDropsEmptyOnes() {
    #expect(
        IdeaShare.text(title: "Leagues", body: "- eight\n- by level", summary: " Weekly. ", url: "https://x.com/a")
            == "Leagues\n\n- eight\n- by level\n\nWeekly.\n\nhttps://x.com/a")
    #expect(IdeaShare.text(title: "Leagues", body: "", summary: "  ", url: "") == "Leagues")
}
