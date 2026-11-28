# D2a Chat list, candidate A: a table of blocks in AppKit
Status: merged
Part: beside part 1   Wave: tests   Writer: builder   Needs: nothing

Goal: Write one version of the chat list for test D2: a view that opens a chat of 5,000 messages in under 100 ms and shows a stream of 100 events each second with no dropped frame. Two other builders write two other versions. The lead measures all three with the same program.

Contract: `tests/chatlist/Sources/ChatBenchCore/Model.swift` (the model and the protocol `ChatListCandidate`, with a doc comment for each method), `Fixture.swift` and `Harness.swift` in the same folder, and `tests/chatlist/Tests/ChatBenchTests/AcceptanceTests.swift`. This is its own Swift package, `tests/chatlist`. It is not the app: do not look at `apple/` and do not use `BastionKit`.

You may change:
- tests/chatlist/Sources/CandidateA/

You must not change: everything else. Not `Package.swift`, not `ChatBenchCore`, not the tests, not the bench program.

What you build: the class `CandidateA` in `tests/chatlist/Sources/CandidateA/CandidateA.swift`. It exists, with every method of the protocol and a body that stops with "not built yet". Replace every body. You may add files in that folder.

How: `NSTableView` in an `NSScrollView`, one column, view-based, one row for each block (not for each message). Follow these rules, which come from the research of the project:
1. One row is one block. A finished block never changes: only the last row changes during a stream.
2. Heights are yours: `tableView(_:heightOfRow:)` returns a cached height when the block was measured at this width, else an estimate from the length of the text. Cache with the key (block ID, width, length of the text).
3. Never call `reloadData()` during a stream: it throws the height cache of the table away. A new block is `insertRows(at:)`. More text in the last block changes the text of its view and calls `noteHeightOfRows(withIndexesChanged:)` for that one row, with animation off.
4. Join the changes: `apply` appends to a pending list, and one update runs for each frame (a display link of the view, or `DispatchQueue.main.async` with a flag, so that many `apply` calls make one update).
5. Pin to the bottom yourself: note if the view was at the bottom before the update, and scroll to the end in the same pass after it.
6. A text block is a non-editable, selectable `NSTextView` (TextKit 1 is fine: `NSTextView(usingTextLayoutManager: false)`), or a selectable `NSTextField` when that is simpler. Reuse row views with `makeView(withIdentifier:owner:)`.
7. `usesAutomaticRowHeights` stays off. Row heights from Auto Layout are too slow for this.

What every candidate must do:
- A user message and an assistant message look different (for example a tinted background for the user message). A paragraph is text in the system font, 13 points, and it wraps at the width of the view. Code is in the fixed-width system font, 12 points, on a darker background, and its lines do not wrap or wrap, your choice. A tool block is one line in a box with a border.
- The view follows the system look, light or dark.
- `open` must be fast for 5,000 messages (about 15,000 blocks). So it cannot build or measure every block. Build what is visible at the end of the chat, and estimate the rest.
- `apply` only records the change and asks for one update at the next frame. It never does layout itself: it is called 100 times each second, and several calls can come inside one frame.
- When the view is at the bottom, new text keeps it at the bottom. When the person scrolled up, the view does not move.
- `selectLastBlockAndCopy` uses the selection of the view itself. It never writes to `NSPasteboard.general`: the owner works on this Mac while the test runs.
- No timer that runs for ever, no network, no file outside the temp folder.

Tests that exist and must pass: `test_d2a_candidateA` in `AcceptanceTests.swift`. Read it first: it is the exact list of what the lead checks before it measures.

Tests that you add: none are needed. The acceptance test is the same for all three candidates.

Done when (this card does not use `scripts/gate.sh`, because the package is not part of the gate):
- `swift build --package-path tests/chatlist` ends with "Build complete" and no warning from your files.
- `swift test --package-path tests/chatlist --filter d2a_` passes, two times in a row. A table view draws in the sandbox with no window on the screen. If it does not, say so in your report with the exact error.
- No `fatalError`, no `!` force unwrap and no `try!` in your files.

Not in this card: Markdown parsing, images, links, search, a context menu, the composer, the speed measure itself (the lead runs `chatbench`, in a window on the screen, which you cannot open).

Traps:
- Swift 6 language mode: everything here is `@MainActor`. Do not add `@unchecked Sendable` or `nonisolated(unsafe)` to make an error go away.
- The window of the test is never shown on the screen. A view in a window that is not on the screen still lays out and draws into a bitmap (`bitmapImageRepForCachingDisplay` and `cacheDisplay`), but it gets no display link callbacks. So `settle()` must not wait for a display link: do the pending update at once there.
- `open` is called a second time with another chat in the test. Everything of the first chat must go.
- The stream starts with `beginMessage`, then `beginBlock`. A `text` event with no block before it is ignored, as `Chat.apply` does.
- Text of the fixture has accents and Japanese characters. Count in `String` or UTF-16 with care, never in bytes.
- `scrollToEndOfDocument` and `scrollRowToVisible` can land a few points off when heights are estimates. After the scroll, measure the visible rows and scroll again until the end is really at the bottom.
- `isAtBottom` compares `documentVisibleRect.maxY` with the height of the document view, within 2 points. Mind `isFlipped`.
- When the width changes, every cached height is wrong: the key holds the width, and the visible rows are measured again.

Your report ends with **Done**, **Not done**, **Not sure**, and says which of the two commands you ran and what each printed at the end.

Review: merged in round 1. Builder time of the first round: 127 seconds. merged in round 1. Builder time: 127 seconds. The lead scanned the code for the pasteboard, the network, files and timers (none), and its acceptance test passes inside the sandbox. The speed is measured by the lead with chatbench (see the Progress table).
