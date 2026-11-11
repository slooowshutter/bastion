# D2b Chat list, candidate B: SwiftUI with SwiftStreamingMarkdown
Status: merged
Part: beside part 1   Wave: tests   Writer: builder   Needs: nothing

Goal: Write one version of the chat list for test D2: a view that opens a chat of 5,000 messages in under 100 ms and shows a stream of 100 events each second with no dropped frame. Two other builders write two other versions. The lead measures all three with the same program.

Contract: `tests/chatlist/Sources/ChatBenchCore/Model.swift` (the model and the protocol `ChatListCandidate`, with a doc comment for each method), `Fixture.swift` and `Harness.swift` in the same folder, and `tests/chatlist/Tests/ChatBenchTests/AcceptanceTests.swift`. This is its own Swift package, `tests/chatlist`. It is not the app: do not look at `apple/` and do not use `PitwallKit`.

You may change:
- tests/chatlist/Sources/CandidateB/

You must not change: everything else. Not `Package.swift`, not `ChatBenchCore`, not the tests, not the bench program.

What you build: the class `CandidateB` in `tests/chatlist/Sources/CandidateB/CandidateB.swift`. It exists, with every method of the protocol and a body that stops with "not built yet". Replace every body. You may add files in that folder.

How: SwiftUI in an `NSHostingView`, with the package `SwiftStreamingMarkdown` of Microsoft (version 0.7.0, MIT) for the text of the streaming message. The package is already a dependency of the target `CandidateB` and its source is in `tests/chatlist/.build/checkouts/SwiftStreamingMarkdown/`: read its `README.md` and `Sources/MarkdownText/` for the API (look for `StreamedMarkdownView` and `MarkdownView`). You have no network, and you need none.
1. A lazy list: `ScrollView` with `LazyVStack`, or `List`, one row for each message or for each block. Your choice: take the one that opens 5,000 messages fast. Row identity is the ID of the model.
2. Each message is its own `@Observable` object, so the streaming message does not make the other rows draw again.
3. A block becomes Markdown text for the package: a paragraph is its text (escape what Markdown would read as marks), code is a fenced code block, a tool block is your own small SwiftUI view.
4. Join the changes: `apply` appends to a pending list, and one update of the model runs for each frame.
5. Pin to the bottom yourself (`ScrollViewReader` and `scrollTo`, or `scrollPosition`, or `defaultScrollAnchor(.bottom)`): at the bottom before an update means at the bottom after it.
6. If the package cannot do one of the points, use plain SwiftUI `Text` for that point and say so in your report. The lead wants to know what the package can and cannot do on macOS.

What every candidate must do:
- A user message and an assistant message look different (for example a tinted background for the user message). A paragraph is text in the system font, 13 points, and it wraps at the width of the view. Code is in the fixed-width system font, 12 points, on a darker background, and its lines do not wrap or wrap, your choice. A tool block is one line in a box with a border.
- The view follows the system look, light or dark.
- `open` must be fast for 5,000 messages (about 15,000 blocks). So it cannot build or measure every block. Build what is visible at the end of the chat, and estimate the rest.
- `apply` only records the change and asks for one update at the next frame. It never does layout itself: it is called 100 times each second, and several calls can come inside one frame.
- When the view is at the bottom, new text keeps it at the bottom. When the person scrolled up, the view does not move.
- `selectLastBlockAndCopy` uses the selection of the view itself. It never writes to `NSPasteboard.general`: the owner works on this Mac while the test runs.
- No timer that runs for ever, no network, no file outside the temp folder.

Tests that exist and must pass: `test_d2b_candidateB` in `AcceptanceTests.swift`. Read it first: it is the exact list of what the lead checks before it measures.

Tests that you add: none are needed. The acceptance test is the same for all three candidates.

Done when (this card does not use `scripts/gate.sh`, because the package is not part of the gate):
- `swift build --package-path tests/chatlist` ends with "Build complete" and no warning from your files.
- `swift test --package-path tests/chatlist --filter d2b_` passes, two times in a row. If SwiftUI does not lay out in a window that is not on the screen inside the sandbox, say so in your report with the exact error.
- No `fatalError`, no `!` force unwrap and no `try!` in your files.

Not in this card: Markdown parsing, images, links, search, a context menu, the composer, the speed measure itself (the lead runs `chatbench`, in a window on the screen, which you cannot open).

Traps:
- Swift 6 language mode: everything here is `@MainActor`. Do not add `@unchecked Sendable` or `nonisolated(unsafe)` to make an error go away.
- The window of the test is never shown on the screen. A view in a window that is not on the screen still lays out and draws into a bitmap (`bitmapImageRepForCachingDisplay` and `cacheDisplay`), but it gets no display link callbacks. So `settle()` must not wait for a display link: do the pending update at once there.
- `open` is called a second time with another chat in the test. Everything of the first chat must go.
- The stream starts with `beginMessage`, then `beginBlock`. A `text` event with no block before it is ignored, as `Chat.apply` does.
- Text of the fixture has accents and Japanese characters. Count in `String` or UTF-16 with care, never in bytes.
- SwiftUI gives no way to select text by program. If you find none, `selectLastBlockAndCopy` returns the text that the selectable view of the last block shows, and your report says that the selection itself was not driven. Do not hide this.
- `isAtBottom`, `scrollUp(by:)` and `snapshot()` need the real scroll position. The simple way is to find the `NSScrollView` that SwiftUI made inside the hosting view (walk the subviews) and to read and set its clip view. Say in the report which way you took.
- A `LazyVStack` of 5,000 rows that scrolls to its end can build every row on the way. Measure `open` in the test output: it must be far under 2 seconds there, and the lead wants under 100 ms.
- The package targets Swift 5.9. An import of it in Swift 6 mode may need `@preconcurrency import`.

Your report ends with **Done**, **Not done**, **Not sure**, and says which of the two commands you ran and what each printed at the end.

Review: merged in round 1. Builder time of the first round: 457 seconds. merged in round 1. Builder time: 457 seconds. The lead scanned the code for the pasteboard, the network, files and timers (none), and its acceptance test passes inside the sandbox. The speed is measured by the lead with chatbench (see the Progress table).
