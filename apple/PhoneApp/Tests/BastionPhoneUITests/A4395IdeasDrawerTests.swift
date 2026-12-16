import Testing
@testable import BastionPhoneUI

@Test func a4395_ideasRespectsTheVisibleFilterInsteadOfThePreviousShortcut() {
    let ideas = IdeasFilterRequest().next(.all)
    // The X chip was tapped on the list. A fresh request is needed even though the last one was All.
    #expect(ideas.openingIdeas(showingBookmarks: true) == ideas.next(.all))
    let bookmarks = ideas.next(.x)
    #expect(bookmarks.openingIdeas(showingBookmarks: true) == bookmarks.next(.all))
    // The owner has already selected a different chip or page. Preserve it.
    #expect(bookmarks.openingIdeas(showingBookmarks: false) == bookmarks)
    #expect(ideas.openingIdeas(showingBookmarks: false) == ideas)
}

@Test func a4395_explicitRailPageWinsOverHiddenBookmarksWithoutASecondRequest() {
    let request = IdeasFilterRequest().next(.x)
    for page in IdeasPage.allCases {
        let expected = request.next(.all, page: page)
        #expect(request.openingIdeas(showingBookmarks: true, page: page) == expected)
        #expect(request.openingIdeas(showingBookmarks: false, page: page) == expected)
    }
}
