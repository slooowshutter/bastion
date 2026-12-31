import BastionKit
import Foundation
import Testing

// Fix of 23 Dec 2026: the Mac's status bar checks the title and the workspace of every chat to read at each redraw, and
// each check compiled its patterns again: 145 ms of a redraw with 47 such chats.

@Test func fixclick_aTitleThatIsCheckedAgainCostsAlmostNothing() {
    let titles = (0..<100).map { "A workspace with an ordinary title \($0)" }
    var start = timespec(), end = timespec()
    // The processor time of this thread, so a busy Mac does not change it. 2,000 checks took 3 seconds of it.
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &start)
    for _ in 0..<20 {
        for title in titles where ToolCallText.sensitive(title) { Issue.record("\(title) is plain") }
    }
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &end)
    let seconds = Double(end.tv_sec - start.tv_sec) + Double(end.tv_nsec - start.tv_nsec) / 1e9
    #expect(seconds < 0.6, "2,000 checks took \(seconds) s")
}

@Test func fixclick_aTitleThatHidesSomethingIsHiddenEachTime() {
    for value in ["password: hunter2", "read .env", "ghp_0123456789", "https://example.invalid", "{"] {
        for _ in 0..<3 {
            #expect(ToolCallText.sensitive(value), "\(value)")
            #expect(ToolCallText.safe(value) != value)
        }
    }
    // A plain title that was checked says nothing about a longer one that starts the same.
    #expect(!ToolCallText.sensitive("Read the notes"))
    #expect(ToolCallText.sensitive("Read the notes in .env"))
}
