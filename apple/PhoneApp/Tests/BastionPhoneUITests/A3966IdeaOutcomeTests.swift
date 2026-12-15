import SwiftUI
import Testing
@testable import BastionPhoneUI

@MainActor @Test func a3966_failedCopyShowsAWarningAndCannotExpireALaterConfirmation() throws {
    let notices = PhoneIdeaNotices()
    let undo = PhoneArchiveUndo()
    notices.active = true
    let owner = 1
    func visible() -> PhoneIdeaNotices.Notice? { notices.visible(owner: owner, undo: undo) }
    notices.linkCopied(false, owner: owner)
    let failure = try #require(visible())
    #expect(failure.symbol == "exclamationmark.triangle")
    #expect(failure.text == "Couldn’t copy the idea link")
    #expect(notices.visible(owner: owner + 1, undo: undo) == nil)
    let banner = PhoneDrawerIdeaToast(notices: notices, owner: owner, undo: undo)
        .frame(width: 320).environment(\.dynamicTypeSize, .accessibility1)
    #expect(ImageRenderer(content: banner).cgImage != nil)

    notices.linkCopied(true, owner: owner)
    notices.expire(failure.id)
    let copy = try #require(visible())
    #expect(copy.symbol == "checkmark.circle")
    #expect(copy.text == "Copied a link to this idea")
    let idea = a1001_sample("Results")
    notices.confirmed(idea, owner: owner)
    notices.expire(copy.id)
    #expect(visible()?.symbol == "checkmark.circle")
    #expect(visible()?.text.contains(idea.title) == true)
    notices.deleted(idea.ideaID, owner: owner)
    #expect(visible()?.symbol == "checkmark.circle")
    #expect(visible()?.text == "Idea deleted")
    notices.active = false
    #expect(visible() == nil)
}
