# D2c Chat list, candidate C: a web view
Status: merged
Part: beside part 1   Wave: tests   Writer: builder   Needs: nothing

Goal: Write one version of the chat list for test D2: a view that opens a chat of 5,000 messages in under 100 ms and shows a stream of 100 events each second with no dropped frame. Two other builders write two other versions. The lead measures all three with the same program.

Contract: `tests/chatlist/Sources/ChatBenchCore/Model.swift` (the model and the protocol `ChatListCandidate`, with a doc comment for each method), `Fixture.swift` and `Harness.swift` in the same folder, and `tests/chatlist/Tests/ChatBenchTests/AcceptanceTests.swift`. This is its own Swift package, `tests/chatlist`. It is not the app: do not look at `apple/` and do not use `BastionKit`.

You may change:
- tests/chatlist/Sources/CandidateC/

You must not change: everything else. Not `Package.swift`, not `ChatBenchCore`, not the tests, not the bench program.

What you build: the class `CandidateC` in `tests/chatlist/Sources/CandidateC/CandidateC.swift`. It exists, with every method of the protocol and a body that stops with "not built yet". Replace every body. You may add files in that folder.

How: one `WKWebView` that shows the whole chat as HTML, driven from Swift.
1. The page is one HTML string with its CSS and JavaScript inside, loaded with `loadHTMLString(_:baseURL: nil)`. No file, no network, no outside script or font.
2. `open` sends the chat as JSON to the page (`callAsyncJavaScript` or `evaluateJavaScript`). The page must not build 15,000 block elements at once: build the last ones that fill the view and a few screens more, and build earlier ones when the person scrolls up (a spacer with an estimated height above them), or use CSS `content-visibility: auto` with `contain-intrinsic-size` on each message when that is fast enough. Measure both if you can and keep the faster one.
3. `open` returns when the page drew the end of the chat: the page waits for two `requestAnimationFrame` callbacks after it scrolled to the end, then posts a message to Swift (`WKScriptMessageHandler`), and `open` waits for it with a continuation.
4. `apply` appends to a pending list in Swift. One call to the page for each frame carries every pending event (a display link of the view, or `DispatchQueue.main.async` with a flag). In the page, text goes into a text node with `appendData`, never through `innerHTML`.
5. The page pins to the bottom itself: at the bottom before an update means `scrollTop = scrollHeight` after it.
6. `frameTimes()`: the page records `performance.now()` in a `requestAnimationFrame` loop that runs all the time, and this method returns the times since its last call, in seconds. The bench finds dropped frames from them. Stop that loop when the view goes away.
7. `selectLastBlockAndCopy`: in the page, select the last block with `window.getSelection()` and a `Range`, and return `getSelection().toString()`.
8. `snapshot()`: `WKWebView.takeSnapshot`, turned into an `NSBitmapImageRep`.
9. All text goes into the page as JSON data and into the DOM with `textContent`. Never build HTML from the text of a message.

What every candidate must do:
- A user message and an assistant message look different (for example a tinted background for the user message). A paragraph is text in the system font, 13 points, and it wraps at the width of the view. Code is in the fixed-width system font, 12 points, on a darker background, and its lines do not wrap or wrap, your choice. A tool block is one line in a box with a border.
- The view follows the system look, light or dark.
- `open` must be fast for 5,000 messages (about 15,000 blocks). So it cannot build or measure every block. Build what is visible at the end of the chat, and estimate the rest.
- `apply` only records the change and asks for one update at the next frame. It never does layout itself: it is called 100 times each second, and several calls can come inside one frame.
- When the view is at the bottom, new text keeps it at the bottom. When the person scrolled up, the view does not move.
- `selectLastBlockAndCopy` uses the selection of the view itself. It never writes to `NSPasteboard.general`: the owner works on this Mac while the test runs.
- No timer that runs for ever, no network, no file outside the temp folder.

Tests that exist and must pass: `test_d2c_candidateC` in `AcceptanceTests.swift`. Read it first: it is the exact list of what the lead checks before it measures.

Tests that you add: none are needed. The acceptance test is the same for all three candidates.

Done when (this card does not use `scripts/gate.sh`, because the package is not part of the gate):
- `swift build --package-path tests/chatlist` ends with "Build complete" and no warning from your files.
- `swift test --package-path tests/chatlist --filter d2c_` passes, two times in a row. A web view needs a helper process that the sandbox may refuse. If the test cannot load the page in your sandbox, say so in your report with the exact error, and make sure that it builds. The lead runs the test outside the sandbox after the review.
- No `fatalError`, no `!` force unwrap and no `try!` in your files.

Not in this card: Markdown parsing, images, links, search, a context menu, the composer, the speed measure itself (the lead runs `chatbench`, in a window on the screen, which you cannot open).

Traps:
- Swift 6 language mode: everything here is `@MainActor`. Do not add `@unchecked Sendable` or `nonisolated(unsafe)` to make an error go away.
- The window of the test is never shown on the screen. A view in a window that is not on the screen still lays out and draws into a bitmap (`bitmapImageRepForCachingDisplay` and `cacheDisplay`), but it gets no display link callbacks. So `settle()` must not wait for a display link: do the pending update at once there.
- `open` is called a second time with another chat in the test. Everything of the first chat must go.
- The stream starts with `beginMessage`, then `beginBlock`. A `text` event with no block before it is ignored, as `Chat.apply` does.
- Text of the fixture has accents and Japanese characters. Count in `String` or UTF-16 with care, never in bytes.
- A continuation must be resumed exactly one time, also when the page fails to load: handle `webView(_:didFail:)` and the end of the web content process.
- `WKUserContentController` keeps its message handler alive: use a small weak proxy object, or remove the handler in `deinit`, so the view can go away.
- `requestAnimationFrame` does not run in a web view whose window is not on the screen. So in the test `open` and `settle` would wait for ever: give each wait a limit of 250 ms and go on after it.
- The page must not be editable, and it must not open a link.

Your report ends with **Done**, **Not done**, **Not sure**, and says which of the two commands you ran and what each printed at the end.

Review: merged in round 1. Builder time of the first round: 150 seconds. merged in round 1. Builder time: 150 seconds. The lead scanned the code for the pasteboard, the network, files and timers (none), and its acceptance test passes inside the sandbox. The speed is measured by the lead with chatbench (see the Progress table).
