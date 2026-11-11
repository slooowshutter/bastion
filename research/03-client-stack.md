# 03 - Native Mac client technology stack

Research date: 10 Nov 2026. Scope: the thin native Mac client, with iPhone reuse in mind.

Method: I read source repositories with `gh api`, Apple documentation through its Markdown endpoints, vendor blogs, and release notes. I ran read-only commands on the laptop. Each claim has a tag. VERIFIED means I read the primary source today. UNVERIFIED means memory or a secondary source. Source keys such as [G3] point to section 6.

Local facts (VERIFIED [X1]): the laptop runs macOS 26.6.2 with Swift 6.4. The selected Xcode is 27.0 beta, build 27A5218g. Xcode 26.6 (17F113) is also installed. `xcrun mcpbridge`, `agent-desktop`, and `xcodegen` are installed. `zig` and `tuist` are not installed.

Calendar facts: Xcode 27 includes Swift 6.4 and requires macOS Tahoe 26.6 or later (VERIFIED [A1]). Swift 6.4 shipped on 15 Sep 2026 (VERIFIED [W1]). macOS 27 "Golden Gate" and the final Xcode 27 shipped on 14 Sep 2026 (UNVERIFIED, secondary [N1]). Both machines in the brief still run macOS 26, so the deployment target is macOS 26.0.

---

## 1. Recommendation in 10 lines

1. **UI framework:** AppKit shell, SwiftUI leaves. AppKit owns windows, `NSSplitViewController`, the responder chain, menus, and the 4 heavy views. SwiftUI with Observation draws rows, cards, the composer, tab bars, palettes, and settings.
2. **Terminal:** SwiftTerm, pinned to `1.99.3` (the 2.0 preview), Metal renderer on, behind your own `TerminalSurface` protocol. Keep libghostty as the second backend. Run libghostty-vt 1.0 on the host as the true terminal state.
3. **Code viewer and editor:** your own `CodeView` on `NSTextView` in TextKit 1 mode, with `swift-tree-sitter` 0.10.0. Do not depend on CodeEditSourceEditor. It is stalled.
4. **Diff:** build it on `CodeView` inside a virtual block list (one row for each hunk). Fallback: `@pierre/diffs` 1.6.4 in a `WKWebView`.
5. **Chat transcript:** native `NSTableView` block list, selection inside each block, `swift-markdown` with a tail-only parse, one UI update for each frame. Run a measured 3-way test in week 1, because this is where other native apps failed.
6. **File tree and search:** `NSOutlineView` with lazy children. Fuzzy search runs in the client on a cached path list (`FuzzyMatch` 1.4.0). The command palette is an `NSPanel` with SwiftUI content.
7. **Architecture:** one Swift package shared by Mac, iPhone, and optionally the host. Swift 6 mode, `@MainActor` default for UI modules, `@Observable` stores, a pure `reduce` function for host events, a transport actor, GRDB 7.12.0 for the cache.
8. **Networking:** Network framework (`NetworkConnection` with `WebSocket`, the macOS 26 API). Apple tells developers to prefer it to `URLSessionWebSocketTask`.
9. **Distribution:** Developer ID, hardened runtime, no sandbox, `xcrun notarytool`, Sparkle 2.10.1. Keep the "Local terminal" in its own module so a sandboxed or iPhone build can drop it.
10. **Build loop:** all code in SwiftPM modules, a thin app project from XcodeGen 2.46.0, Swift Testing, swift-snapshot-testing 1.19.7, fixture replay, and agent screenshots through Xcode MCP and `agent-desktop`.

Two decisions in the brief change: CodeEditSourceEditor goes out, and libghostty-vt comes in on the host side.

---

## 2. Findings with evidence

### 2.1 UI framework

**Five components carry the app.** Each one has a clear owner.

| Component | Used for | Technology |
|---|---|---|
| Chrome | Window, split panes, tab bars, floating panels | AppKit `NSWindow`, `NSSplitViewController`, `NSPanel`, with SwiftUI content |
| Outline | Workspace sidebar, file tree | `NSOutlineView` with custom `NSTableRowView`, SwiftUI cell content |
| BlockList | Chat transcript, diff | `NSTableView`, one row for each block, manual height cache |
| CodeView | File viewer, light editor, diff hunks, code blocks | `NSTextView` (TextKit 1) with tree-sitter |
| TerminalSurface | All terminals | SwiftTerm `TerminalView` behind a protocol |

**SwiftUI improved on the Mac.**
- macOS 26: "On macOS, lists of over 100,000 items now load 6x faster." Updates are "up to 16x faster" (VERIFIED [A5]).
- macOS 27: an Apple engineer wrote in June 2026 that Apple improved `DisclosureGroup` inside `List` and asked developers to test again (VERIFIED [A28]).
- Xcode 27: `@State` is now a macro, and the change "back-deploys to iOS 17 aligned OSes". `@ContentBuilder` reduces type-check time (VERIFIED [A2]). It also works with older deployment targets (UNVERIFIED [C6]).
- Andrade's July 2026 follow-up says there is real progress, but his main point stands (UNVERIFIED, secondary [C2]).

**SwiftUI still fails on macOS 26 in these areas.**

| Area | Problem | Evidence |
|---|---|---|
| Lists | `List` does not give rows their selected or emphasized state. `.listRowBackground()` can break the selection animation. The context menu focus ring cannot change. | VERIFIED [C1], May 2026 |
| Trees | A hierarchical `List` with 4 folders of 25,000 items took "minutes" to respond on a Mac Studio M2. The author called `NSOutlineView` "blazing fast". Feedback FB14822105. | VERIFIED [A29], Aug 2024. State on macOS 26.6 is UNVERIFIED. |
| Text | You cannot select across separate `Text` views. Long Markdown chats scroll with jumps. | VERIFIED [M6], May 2026 |
| Focus and keys | A focused `TextField` consumes key events. Arrow keys cannot move a result list while you type. `onKeyPress` works only on the focused view. | VERIFIED [C1], [A31] |
| Drag and drop | The drag source cannot see the drag session. | VERIFIED [C1]. macOS 27 added an API (UNVERIFIED [C3]). |
| Toolbars | Item placement in a three-pane window is hard to predict. | VERIFIED [C1] |
| Split views | `NavigationSplitView` has "two or three columns". `HSplitView` has one initializer and no API for collapse, priority, or saved positions. This app needs 4 panes with a nested vertical split. | VERIFIED [A23], [A24] |
| Build speed | Raycast left AppKit and Swift for its UI partly because "Compile times were creeping up". | VERIFIED [C5] |

`NSSplitViewItem` has sidebar and inspector initializers, `minimumThickness`, `holdingPriority`, and a collapsed state (VERIFIED [A22]). That is the correct base for the pane layout.

The conclusion of the most-cited 2026 article is: "SwiftUI is productive, modern, and often delightful, right up until you try to make a really good Mac app." (VERIFIED [C1]). A reply quoted by Michael Tsai gives the pattern I recommend: an AppKit skeleton with SwiftUI views inside (UNVERIFIED, secondary [C4]).

**What shipping apps use.**

| App | Stack | Status |
|---|---|---|
| Ghostty 1.4.0 | Zig core, Swift app. README says SwiftUI. The `macos/` code also uses `NSWindowController`, `NSHostingView`, `NSViewRepresentable`. | VERIFIED [G1] |
| CodeEdit 0.3.6 | SwiftUI plus AppKit. `NSOutlineView` for the project navigator, SwiftTerm for the terminal, its own text view (CodeEditTextView). | VERIFIED [E3] |
| CotEditor 7.1.3 | AppKit `NSTextView`, TextKit 1 `NSLayoutManager` subclass, tree-sitter since 7.0. | VERIFIED [E9] |
| Zed 1.27.0 | Rust and GPUI. A fork of `alacritty_terminal`. tree-sitter. | VERIFIED [F1] |
| Raycast 2.0 | Swift and AppKit host, React in `WKWebView`, Node backend, Rust core. Memory went from 200-300 MB to 350-450 MB. | VERIFIED [C5] |
| cmux | Swift and AppKit, a fork of Ghostty as a submodule. 28,738 stars. | VERIFIED [G16] |
| Supacode | Swift, TCA 1.23.3, Tuist, libghostty, zmx, Sparkle. | VERIFIED [G17] |
| Xcode 27 | Native app. Its agent transcript is "completely redesigned". Apple does not say how it draws the transcript. | VERIFIED text [A1], stack UNVERIFIED |
| Nova, Tower, Proxyman | Native AppKit. | UNVERIFIED (memory) |
| Linear desktop | Web technology in a desktop wrapper. | UNVERIFIED |

**Native Swift compared with GPUI, Tauri, and Electron.**

| Stack | Facts today | Fit for this product |
|---|---|---|
| Swift, AppKit, SwiftUI | Swift 6.4, Xcode 27 with MCP tools for agents (build, test, `RenderPreview`, debugger) [A1] | Best. Thin client, Apple-only, iPhone reuse, system text input, accessibility, and menus without extra work. |
| Rust GPUI | `gpui` on crates.io is 0.2.2 from Oct 2025. The README says "still pre-1.0. There will often be breaking changes". Zed main has `gpui_ios` and `gpui_web` crates that are not released. (VERIFIED [F1], [F2]) | Loses. You must write every control, text input, and accessibility layer. No Xcode previews. iPhone reuse is not ready. |
| Tauri 2.12.5 (3.0 in alpha) | System `WKWebView` UI with a Rust core (VERIFIED versions [F3]) | Loses on the goal "every pixel native". Wins on the transcript and diff, where web text is strong. |
| Electron 45.2.3 | Chromium (VERIFIED version [F4]) | Loses. This is the thing to beat. |

Why native wins here: the client holds no heavy logic, the hardware target is Apple Silicon only, and the iPhone app can reuse the Swift package and most SwiftUI views. Why native can lose: rich text. Two teams reported this in 2026 ([M6], [C5]). Section 2.5 handles that risk with a measured test and one permitted fallback: a single `WKWebView` island.

### 2.2 Terminal emulator

**Surprise 1: libghostty-vt 1.0.0 shipped 4 days ago.**
- The tag `vt-1.0.0` is dated 6 Nov 2026. Ghostty `v1.4.0` is dated 27 Oct 2026 (VERIFIED [G2]).
- "The C ABI is stable from 1.0." A program built against one 1.x release works with each later 1.x release (VERIFIED [G4]).
- License: MIT, no copyleft code in the dependency tree. Platforms in CI include macOS 13+, iOS 13+ on aarch64, Linux, Windows, Android, and WebAssembly (VERIFIED [G3]).
- For Apple platforms, the project publishes an official `ghostty-vt-VERSION.xcframework.zip` for macOS, iOS, and the iOS simulator. The repository has a SwiftPM example. A build from source needs Zig 0.17.x (VERIFIED [G5], [G8]).
- Scope: parser, screen state, compressed scrollback, a render state API, key and mouse encoding, selection, search, Kitty graphics, OSC parsing, and snapshots (VERIFIED [G7]).
- Not in scope: renderer, fonts, PTY, and views. The embedder supplies them. Ghostling, the reference app, draws with Raylib (VERIFIED [G9], [G10]).
- Users: JetBrains IDEs 2026.3+ ("over 12.5 million active users"), OrbStack, cmux, and an approved Neovim change (VERIFIED as claims in [G3]).

**The full Ghostty surface is a different thing.**
- `include/ghostty.h` starts with: "The only consumer of this API is the macOS app". It says the API is "not designed for external use" (VERIFIED [G6]).
- `ghostty_surface_config_s` has `command`, `working_directory`, and `env_vars`. The surface always starts a local process. Upstream has no option to feed bytes from the host application (VERIFIED [G6], no `IO_BACKEND` symbol in the header today).
- The community fills the gap. `libghostty-spm` (MIT, 122 stars, tag `2.2.2026110702` on 7 Nov 2026) ships a prebuilt `GhosttyKit.xcframework`. It pins one upstream commit and applies 21 patches, which include `0002-host-managed-io.patch`, `0004-ios-fixes.sh`, and `0005-ios-metal-rendering.sh`. Its API is `InMemoryTerminalSession(write:resize:)` (VERIFIED [G11]).
- More than 40 agent tools embed libghostty, for example cmux, Supacode, Mux, and Factory Floor (VERIFIED list [G10]). They are terminal-first apps with a local PTY. This product is chat-first with a remote PTY. That difference matters.

**Surprise 2: SwiftTerm is in a 2.0 preview cycle.**
- Releases: `v1.20.0` on 18 Aug 2026 (last 1.x), `v1.99.0` on 8 Oct 2026 ("Preview before 2.0"), `v1.99.3` on 6 Nov 2026. No `2.0.0` tag exists yet (VERIFIED [T2]).
- License MIT, 1,760 stars. Used by Secure ShellFish, La Terminal, and CodeEdit (VERIFIED [T1]).
- Network bytes are a first-class case: "Receive bytes or text from the process or remote peer" with `TerminalView.feed(byteArray:)`. "These APIs are safe from another thread." `TerminalView.feedSender` gives a sendable handle for a background transport. User input leaves through `TerminalViewDelegate.send(source:data:)` (VERIFIED [T3]).
- Metal: "disabled by default". You turn it on with `try terminalView.setUseMetal(true)`. It works on macOS, iOS, and visionOS. The design is a cell-buffer model "inspired by Ghostty" (VERIFIED [T4]).
- Features in the README: Sixel, iTerm2, and Kitty graphics, search with a macOS find bar, OSC 8 and implicit links, selection, bidirectional text, a headless terminal, and thread-safe instances (VERIFIED [T1]).
- 2026 work: synchronized output (DEC mode 2026), Kitty keyboard flags, OSC 133, bracketed paste, OSC 7501, VoiceOver on iOS and macOS (VERIFIED [T2], [T6]).
- Gaps: issue #12 "Missing: Accessibility" is still open. Two macOS IME bugs opened on 7 Nov 2026 (#825, #826). I found no statement about programming ligatures (UNVERIFIED as missing). The project's own profile says a distance to Ghostty remains (VERIFIED [T5], [T6]).

**Other candidates.**
- `alacritty_terminal` 0.26.0 (6 Apr 2026, Apache-2.0): state only. It needs a Rust toolchain, your own FFI, and your own renderer (VERIFIED version [O1]). libghostty-vt now does the same job with a stable C ABI and an official XCFramework.
- `wezterm-term`: not on crates.io. The last tagged WezTerm release is from Feb 2024 (VERIFIED [O2]). Reject.
- xterm.js 6.0.0 (22 Dec 2025, MIT) in `WKWebView`: fast to ship and mature. `ghostty-web` gives the same API on libghostty-vt WebAssembly (VERIFIED versions [O3], [O4]). Cost: a web process for each terminal view, a JavaScript bridge for bytes and keys, and web selection instead of native selection.

**Criteria.**

| Criterion | SwiftTerm 1.99.3 | Ghostty surface (patched GhosttyKit) | libghostty-vt 1.0 + own renderer | xterm.js in WKWebView |
|---|---|---|---|---|
| Rendering | Metal, opt-in | Metal, Ghostty quality | You write it | WebGL add-on |
| Speed | Good. Own profile shows a gap to Ghostty. | Best class. Ghostty 1.4 parses ASCII at 725 MB/s [G13]. | Parser is best class. | Lowest |
| TUI correctness (`claude`, vim, htop) | Good. Test cases from esctest, xterm.js, and Ghostty [T1]. | Reference | Reference engine | Good |
| Ligatures | Not documented | Yes (Termini README [G12]) | Yours, with CoreText | Add-on (UNVERIFIED) |
| Images | Sixel, iTerm2, Kitty | Kitty | Parsed for you, you draw | Add-on (UNVERIFIED) |
| IME | Yes, 2 open bugs | Yes (`ghostty_surface_preedit`) | Yours | Web IME |
| Selection, links, search | Yes | Yes | APIs exist, you draw | Add-ons |
| Scrollback | Yes | Yes, compressed | Yes, compressed, with snapshots | Yes |
| Accessibility | Partial | Through the wrapper (UNVERIFIED) | Yours | Web |
| iOS | Official UIKit view | Patches only | Official XCFramework, your view | Yes |
| Bytes from a network stream | Official API | Patch only | Yes, by design | Yes, through a bridge |
| License | MIT | MIT | MIT | MIT |
| Toolchain | SwiftPM only | Prebuilt binary, or Zig plus patches | Official prebuilt XCFramework | None |
| API stability | Changing until 2.0 | Internal API, pinned commit | Stable C ABI | Stable |

**Recommendation.** Start with SwiftTerm behind a `TerminalSurface` protocol (`feed(bytes)`, `onInput`, `resize`, `search`, `snapshotText`). Reasons:
1. The two hard needs, network-fed bytes and iPhone support, are official SwiftTerm APIs. In libghostty they need a patch set from one maintainer or your own renderer.
2. The toolchain stays pure SwiftPM. Agents can read, build, and debug all of it.
3. The project is very active: 4 releases since 8 Oct 2026.
4. The same class serves the "Local" target. `LocalProcessTerminalView` runs a PTY on the laptop (VERIFIED [T1]).

Set an exit test now. Record real byte streams from `claude`, `codex`, vim, htop, and a 150 MB `cat`. Replay them into each backend. If SwiftTerm fails on quality or speed, change the backend, not the app. The best long-term backend is probably libghostty-vt with your own Metal view, because of the stable ABI and full pixel control.

**Use libghostty-vt on the host now.** The 1.0 snapshot API can "Encode a terminal's full state and restore it". One restore path gives "a terminal you can draw before the old history arrives" (VERIFIED [G7]). This is the mechanism for "a reconnecting client must catch up exactly". zmx already uses libghostty-vt this way, and Supacode uses zmx (VERIFIED [G10], [G17]). One warning: "The snapshot byte format is versioned separately from the library and isn't covered by the ABI promise" (VERIFIED [G7]). With SwiftTerm on the client, the host must send the state as VT sequences, which each emulator can replay. A related design note on raw streaming plus snapshot catch-up is in [G15].

OSC 7501 is a new terminal sequence for program status (idle, working, done, blocked, error), published on 6 Oct 2026. libghostty parses it, and SwiftTerm merged support. Claude Code and Codex have proofs of concept only (VERIFIED [G14], [G13], [T2]). Do not depend on it yet.

### 2.3 Code viewer and editor

**Surprise 3: CodeEditSourceEditor is stalled.**
- Last release `0.15.2` on 16 Sep 2025. Last commit on 31 Dec 2025. The README still says it "is not ready for production use" (VERIFIED [E1]).
- CodeEditTextView: last release `0.12.1` and last commit on 30 Jul 2025 (VERIFIED [E2]).
- CodeEdit: last release `v0.3.6` on 26 Aug 2025. One commit landed in 2026 (VERIFIED [E3]).
- CodeEditLanguages: last release `0.1.20` on 20 Nov 2024 (VERIFIED [E8]).

**Other options.**
- STTextView `2.4.1` (8 Sep 2026): active, TextKit 2, macOS 14+ and iOS 16+, line numbers, multi-cursor, plugins. License: GPL v3 or a paid commercial license (VERIFIED [E4]). Personal use under GPL is fine. Distribution of a closed app needs the paid license.
- Runestone `0.5.2` (25 Mar 2026): MIT, iOS only (`.iOS(.v14)`), tree-sitter built in, new commits in Nov 2026 (VERIFIED [E5]). It stays the iPhone candidate.
- CotEditor `7.1.3` (27 Oct 2026): proof that `NSTextView` with TextKit 1 and tree-sitter is a shipping-quality path in 2026. Version 7.0 added tree-sitter for more than 20 languages (VERIFIED [E9]).
- Monaco `0.57.0` and CodeMirror 6 (`@codemirror/view` 6.43.15): MIT, strong, web-only (VERIFIED versions [E11]).
- TextKit 2: Apple still invests. macOS 27 adds `NSTextSelectionManager` and fixes subclassing of `NSTextContentManager` (VERIFIED [A2]). Reports on large documents are mixed ([E4], [M7]).

**Tree-sitter packages.**
- `tree-sitter/swift-tree-sitter` `0.10.0` (18 Mar 2026): the Swift binding (VERIFIED [E6]).
- `ChimeHQ/Neon`: lazy, minimal-invalidation highlighting on top of tree-sitter. The last tag is `0.6.0` from Jan 2024, the main branch is newer, and an Aug 2026 commit says "prepare for transfer" (VERIFIED [E7]). Read it for the design. Vendor it only if it stays maintained.
- Grammars: add each language as its own SwiftPM grammar package. Start with 10 languages.

**Recommendation: the right first step.**
1. Build `CodeView`: an `NSTextView` created in TextKit 1 mode, non-contiguous layout on, read-only by default, with a line-number gutter.
2. Parse and highlight on a background task with `swift-tree-sitter`. Paint plain text first. Apply colors when ready.
3. Light edits use the same view. A save sends the file revision. The host rejects a stale revision (brief decision).
4. Large files: load by range from the host. Above a size limit (start with 2 MB or 50,000 lines), show plain text without highlighting.
5. LSP later: language servers run on the host, next to the code. The client only draws results. `ChimeHQ/LanguageClient` `0.8.2` is a reference (VERIFIED [E10]).
6. Upgrade path: STTextView if editing grows, or a web editor in one pane if you accept that trade.

### 2.4 Diff view

- I found no maintained native Swift library for a diff view. A GitHub search today returned one app with 1 star (VERIFIED search, 10 Nov 2026).
- `@pierre/diffs` `1.6.4` (Apache-2.0) is the best ready-made component: split or stacked layout, Shiki highlighting, "Flexible annotation framework for injecting comments", and "Add your own accept/reject changes UI". It is a web library (VERIFIED [E12]).
- Monaco has a diff editor. CodeMirror has `@codemirror/merge` 6.12.3 (VERIFIED versions [E11]).

**Recommendation.** Build the diff from two parts you already need:
- The host computes the diff and sends structured hunks plus both file versions on request.
- The client shows a BlockList. Rows are: file header, hunk header with actions (revert, comment, send to agent), hunk body, comment thread.
- A hunk body is one `CodeView` for unified mode, or two aligned `CodeView` columns for side-by-side mode. Text selection works inside a hunk.
- Syntax colors come from a tree-sitter parse of each full file version, mapped to hunk lines.
- Changed words inside a line: compute them in the client with the standard library `CollectionDifference` on tokens.
- Do not use color alone for added and removed lines. Show `+` and `-` marks in the gutter.

This design gives inline comments and per-hunk actions without text attachments, and it virtualizes a diff of 50 files. If the first version is too slow to build, put `@pierre/diffs` in a `WKWebView` for the Changes tab only and replace it later.

### 2.5 Chat transcript

**Library status.**
- `swift-markdown-ui`: "MarkdownUI is in maintenance mode." The last push was in Dec 2025 (VERIFIED [M1]).
- Textual `0.5.0` (15 Jun 2026): the successor, pure SwiftUI, macOS 15+. Open issue #47: it "parses the entire string from scratch every time", so streaming is slow. Open macOS issues: a keyboard focus trap (#93), no selection in code blocks (#49), and a crash when content updates during a selection (#87) (VERIFIED [M2]).
- `microsoft/SwiftStreamingMarkdown` `v0.7.0` (2 Aug 2026): MIT, iOS 16+ and macOS 14+, SwiftUI, built on `swift-markdown`. It has `StreamedMarkdownView`, tables, code blocks, LaTeX, and images. Microsoft profiled it on an iPhone XS. Quality on macOS is UNVERIFIED (VERIFIED facts [M3]).
- `LiYanan2004/MarkdownView` `3.0.0` (5 Jul 2026): MIT, SwiftUI, built on `swift-markdown` (VERIFIED [M4]).
- `swiftlang/swift-markdown`: the parser to use. It wraps cmark-gfm (VERIFIED [M5]).

**Surprise 4: native transcripts are where others gave up.**
- Artem Loenko, 17 May 2026: SwiftUI gave "jumpy scrolling" and no selection of a whole message, "By design". `NSTextView` gave CPU spikes during streaming. `NSCollectionView` cells "blink no matter what". Pure TextKit 2: "Streaming is still terrible." WebKit worked (VERIFIED [M6]).
- Raycast 2.0 moved its whole UI to React in `WKWebView` (VERIFIED [C5]).
- Counter-evidence: Microsoft ships a streaming SwiftUI renderer [M3]. Xcode 27 has a new agent transcript, but its technology is not public [A1].
- A common compromise is selection inside one block plus a copy button for the message (UNVERIFIED, secondary).

**How native chat apps keep 60 to 120 fps while tokens stream.** These are design rules, not quotes:
1. Virtualize by block, not by message. A block is a paragraph, a code block, a table, an image, a tool card, or a thinking section.
2. Freeze finished blocks. Only the last block of the streaming message changes.
3. Parse only the tail. Keep the Markdown source offset of the last stable block and parse again from there.
4. Coalesce. Buffer deltas and apply them one time for each display frame. At 120 Hz the main thread has 8 ms.
5. Keep row identity stable. Call `noteHeightOfRows(withIndexesChanged:)` for the tail row only. Never call `reloadData()` during a stream, because it clears the row height cache (UNVERIFIED, Apple docs through a search summary).
6. Cache heights with the key (block id, width, content version).
7. Do slow work off the main thread: Markdown parse, attributed text, tree-sitter colors, image decode and downsample.
8. Pin to the bottom yourself. If the view was at the bottom before the update, scroll in the same layout pass.
9. Give each message its own `@Observable` model, so one streaming message does not invalidate the others.

**Recommendation.**
- Data: the shared package owns a `Block` model and an incremental `MarkdownBlockParser` on `swift-markdown`. It has no UI imports. The iPhone app and a web fallback can both use it.
- View: `NSTableView`, one column, view-based, manual heights. Text blocks start as non-editable, selectable `NSTextView` instances, one for each visible block. That gives selection, links, Look Up, and accessibility without extra work. Tool cards, thinking sections, and images are SwiftUI views in `NSHostingView` rows.
- Selection: inside one block in version 1, plus "Copy message" and "Copy as Markdown".
- Do not start with Textual or `swift-markdown-ui`.
- Decide with numbers in week 1 (section 5, prototype 3). If native loses the test, use a `WKWebView` transcript fed by the same `Block` model. Keep every other pane native.

### 2.6 File tree and search

- `NSOutlineView` "does not store its own data, instead it retrieves data values as needed from a data source" (VERIFIED [A22]). It creates views only for visible rows (UNVERIFIED, memory). CodeEdit uses it for its project navigator and its find navigator (VERIFIED [E3]).
- SwiftUI `List` with children was unusable at 100,000 nodes in the 2024 report [A29]. Apple improved lists in macOS 26 and disclosure groups in macOS 27 ([A5], [A28]). I did not measure macOS 26.6 today.

**Recommendation.**
- File tree: `NSOutlineView`. The host lists one directory at a time when a row expands. The host sends change events only for expanded directories. Git status marks and line counts are cell decorations.
- Workspace sidebar: the same Outline component, with status groups as sections. 200 rows is a small load. You get arrow keys, type-select, multi-select, drag to reorder, and context menus.
- Fuzzy file finder: the host sends the path list for a workspace one time (50,000 paths is about 2 to 3 MB before compression) and then sends changes. The client matches on each keystroke on a background task. `ordo-one/FuzzyMatch` `1.4.0` (Apache-2.0, pure Swift, zero dependencies) gives scores and highlight ranges (VERIFIED [L8]). Its speed on 50,000 paths is UNVERIFIED. Measure it.
- Content search: runs on the host and streams results.
- Command palette: a non-activating `NSPanel` with a SwiftUI field and result list. It reads from one command registry (section 2.8).

### 2.7 App architecture

**Language settings.**
- Swift 6 language mode in every module.
- UI modules use main-actor default isolation (SE-0466, Swift 6.2). Turn on `NonisolatedNonsendingByDefault` (SE-0461) (VERIFIED status [W2], [W3]). The SwiftPM spelling `.defaultIsolation(MainActor.self)` is UNVERIFIED today.
- Swift 6.4 adds `async` calls in `defer`, `withTaskCancellationShield`, and finer Observation tracking (SE-0506) (VERIFIED [W1], [W5]). `Observations`, an async sequence of transactional changes, exists from Swift 6.2 (VERIFIED [W4]).

**Shared package layout.**

| Module | Content | Builds on |
|---|---|---|
| `IDEProtocol` | Codable events and commands, frame codec, sequence numbers, protocol version | macOS, iOS, Linux |
| `IDEModels` | Value types: workspace, chat, message, block, hunk, terminal session | macOS, iOS, Linux |
| `IDEStore` | `@Observable` stores, pure `reduce(state, event)` functions, resume logic | macOS, iOS |
| `IDETransport` | `Transport` protocol, Network framework implementation | macOS, iOS |
| `IDECache` | GRDB schema and queries | macOS, iOS |
| `IDEUI` | SwiftUI leaf views shared by Mac and iPhone | macOS, iOS |
| `MacShell` | AppKit chrome, Outline, BlockList, CodeView hosts | macOS |
| `LocalTarget` | Local PTY and SSH. Optional. | macOS |

Keep `IDEProtocol` and `IDEModels` free of Apple-only imports. Then a Swift host daemon can import them, and a Linux build can prove it. If the host uses another language, generate both sides from one schema file.

**Client store.**
- A `HostConnection` actor owns the transport, decodes frames, tracks `lastSeq`, and reconnects with a resume request.
- Stores are `@MainActor @Observable` classes, one for each domain: workspace list, one chat, file tree, checks. Narrow stores keep invalidation narrow.
- Events apply through pure `reduce` functions. Apply all events from one read in one pass. Pure reducers make replay tests simple.
- Terminal bytes never enter a store. Binary frames go from the connection directly to `TerminalFeedSender`.
- TCA is an option (Supacode uses 1.23.3 [G17]). I do not recommend it here. It adds swift-syntax macro build time, and host events already give a single direction of data flow.

**Local cache.**
- GRDB `7.12.0` (1 Nov 2026, MIT) with a `DatabasePool` (VERIFIED version [L1]). Store workspaces, chats, blocks, and the last sequence number. At launch, draw from the cache, then catch up.
- Store images and attachments as files.
- Not SwiftData: weaker control of schema and threads, and no value for a cache of host data (UNVERIFIED opinion). `sqlite-data` `1.13.0` is a higher-level layer on GRDB if you want property-wrapper queries later (VERIFIED version [L2]).

**State restoration and windows.**
- The host owns product state. The client restores only view state: window frames, split positions, selected workspace and tab, scroll anchors.
- Use `NSWindow.setFrameAutosaveName`, `NSSplitView.autosaveName`, and one small table in GRDB keyed by a window id (UNVERIFIED API names from memory).
- Multi-window: each window has its own window state object. All windows share one connection and one set of stores for each host.

### 2.8 macOS 26 design

**Liquid Glass rules from Apple (VERIFIED [A17], [A18]).**
- "Don't use Liquid Glass in the content layer."
- "Use Liquid Glass effects sparingly."
- "Only use clear Liquid Glass for components that appear over visually rich backgrounds."
- "Reduce your use of custom backgrounds in controls and navigation elements."

**APIs (VERIFIED [A19], [A20], [A21]).** SwiftUI: `glassEffect(_:in:)`, `GlassEffectContainer`, `backgroundExtensionEffect()`. AppKit: `NSGlassEffectView` (`contentView`, `cornerRadius`, `tintColor`, `style`, `effectIsInteractive`) and `NSGlassEffectContainerView`.

**What a custom-drawn app should adopt.**
- Glass for the floating layer only: the sidebar, the tab bar strip, the command palette, popovers, and floating cards over content.
- Opaque surfaces for content: transcript, code, diff, and terminal. Text stays sharp and the Metal layer stays cheap.
- System behavior: obey Reduce Transparency, Increase Contrast, and Reduce Motion. Test light and dark.
- Do not hard-code window corner radii. macOS 27 changes them (UNVERIFIED, secondary). The macOS 27 SDK adds `concentricCornerRadii` on `GeometryProxy` (VERIFIED [A2]).

**Window chrome.**
- Use a real titled window: `styleMask` with `.titled`, `.closable`, `.miniaturizable`, `.resizable`, `.fullSizeContentView`. Set `titlebarAppearsTransparent = true` and `titleVisibility = .hidden`. With `.fullSizeContentView`, the content view takes the full window (VERIFIED [A27]). A borderless window loses full screen, tiling, and Stage Manager behavior (UNVERIFIED).
- Traffic lights: read their frames from `standardWindowButton(_:)` and lay out your tab bar around them. An empty `NSToolbar` with a compact style gives a taller title bar and the standard inset. Moving the buttons by hand is common but not supported, and you must repeat it after each resize (UNVERIFIED).
- Custom views in the title bar: `NSTitlebarAccessoryViewController`. On the macOS 27 SDK it can draw outside its bounds (VERIFIED [A2]).
- Drag regions: `WindowDragGesture` in SwiftUI (VERIFIED [A25]) or `performDrag(with:)` in AppKit.

**Floating panels.** Use `NSPanel` with `.nonactivatingPanel`, "a panel ... that does not activate the owning app" (VERIFIED [A26]). Put SwiftUI content in an `NSHostingView`. Raycast renders popovers and tooltips as native windows so they can extend beyond the app window (VERIFIED [C5]).

**Keyboard-first navigation.**
- One command registry: id, title, default shortcut, handler, enabled state.
- The registry feeds the main menu, the command palette, and a key bindings file. The main menu gives discovery, VoiceOver access, and user remapping in System Settings.
- The AppKit shell handles chords and focus moves between 6 regions: sidebar, transcript, composer, right top, right bottom, terminal.
- A terminal takes almost all keys. Define one escape chord to leave it.

**Accessibility basics that must not be skipped.**
1. Each custom control has a role, a label, and a value.
2. Full keyboard access: each region is in the key view loop and shows a focus ring.
3. Transcript rows and diff rows speak useful text in VoiceOver.
4. Text contrast is at least 4.5:1 in both themes.
5. The UI obeys Reduce Motion, Reduce Transparency, and Increase Contrast.
6. Meaning never depends on color alone.

Xcode 27 adds `XCUIVoiceOverService` to test VoiceOver from UI tests (VERIFIED [A1]). There is a second gain: agents verify the UI through the accessibility tree, so a correct tree makes the app testable by agents.

### 2.9 Networking

**Apple's guidance is direct.** TN3151: "Unless you have a specific reason to use `URLSession`, use Network framework for new WebSocket code." (VERIFIED [A6]). The Apple DTS engineer who wrote it added in July 2023: "developers using the `URLSession` WebSocket API encounter way more reliability problems than folks using the Network framework one" (VERIFIED [A7]).

**The macOS 26 API.**
- `NetworkConnection<ApplicationProtocol>` is new in macOS 26.0 and iOS 26.0. It has `onStateUpdate`, `onViabilityUpdate`, `onBetterPathUpdate`, `onPathUpdate`, and `currentPath` (VERIFIED [A8]).
- `WebSocket` is a protocol in the stack with `subprotocols(_:)`, `additionalHeaders(_:)`, `autoReplyPing(_:)`, and `maximumMessageSize(_:)` (VERIFIED [A9]).
- `QUIC` exists with `Stream` and `Datagrams` types (VERIFIED [A10]).
- `URLSessionWebSocketTask` has a smaller surface: `send`, `receive`, `sendPing`, `cancel(with:reason:)`, and `maximumMessageSize` (VERIFIED [A11]). Its documentation page lists no path or viability events.

**Security rules that affect the choice.**
- ATS "doesn't apply to calls your app makes to lower-level networking interfaces like the Network framework" (VERIFIED [A12]). With `URLSession`, since macOS 14, "ATS no longer allows connections to IP addresses by default" (VERIFIED [A13]).
- Local network privacy: a local network belongs to a broadcast-capable interface. "Such interfaces include Wi-Fi and Ethernet, but not cellular (WWAN) or VPN." (VERIFIED [A14]). A Tailscale address does not cause the Local Network prompt. A direct LAN address or Bonjour does. For that path, add `NSLocalNetworkUsageDescription`.
- Tailscale encrypts the tunnel, so plain `ws://` to the tailnet address is acceptable for version 1. Use `wss://` when other people bring hosts.

**Third-party libraries.**
- swift-nio `2.105.0` and websocket-kit `2.16.2` are healthy (VERIFIED versions [L11]). Use them only if a client must run on Linux.
- Starscream: last release `4.0.8` in Mar 2024, last push in May 2024 (VERIFIED [L11]). Do not use it.

**Recommendation.**
- Network framework with `NetworkConnection` and `WebSocket`, behind a small `Transport` protocol.
- Set `maximumMessageSize` explicitly. Send large files in chunks.
- QUIC is the later option. Separate streams would stop a terminal flood from delaying chat events. Keep the decision "one WebSocket" for version 1.
- Reconnect: react to viability loss, a failed or waiting state, 2 missed heartbeats, and wake from sleep. Use backoff with jitter from 0.25 s to 8 s, and reset it on a path change. Send `lastSeq` on resume.
- Energy: when the window is hidden, slow the heartbeat and stop non-visible subscriptions. The host holds the truth.
- iPhone: "the system suspends your app shortly after the user moves it to the background" (VERIFIED [A6]). The phone needs push notifications for "agent needs input". The resume protocol covers the rest.

### 2.10 Distribution

**Personal use first.**
- Sign with a Developer ID Application certificate. Turn on the hardened runtime. Do not use the App Sandbox. A local PTY and SSH need none.
- Notarize from a script (VERIFIED commands [A16], tools present [X1]):
  - `xcrun notarytool store-credentials "notarytool-password"` (one time)
  - `xcrun notarytool submit App.zip --keychain-profile "notarytool-password" --wait`
  - `xcrun stapler staple App.app`
- Apple says notarization "typically takes less than an hour" (VERIFIED [A16]).
- Sparkle `2.10.1` (25 Oct 2026) needs macOS 12 or later. `generate_appcast` builds the feed (VERIFIED [L3]). Use EdDSA signing with `SUPublicEDKey` and `SUFeedURL` (UNVERIFIED key names from memory). Farol, Bosun, and Supacode all ship Sparkle 2.9 or 2.10 (VERIFIED [G17], [G10] repositories).
- Hardened runtime entitlements: none for PTY, SSH, or sockets. Add `com.apple.security.device.audio-input` and `NSMicrophoneUsageDescription` for dictation (UNVERIFIED names). Child processes of the Local terminal inherit the app's privacy identity, so file prompts show the IDE name (UNVERIFIED).
- Keychain: store the host pairing secret there. macOS has a file-based keychain and a data protection keychain. For the second, the entitlements "must be authorized by a provisioning profile" (VERIFIED [A15]). Use the data protection keychain with a Developer ID profile, so the same code runs on iPhone.
- Compliance: the client stores only its own pairing secret. It never stores agent login tokens (brief).
- macOS 27 notes for later: `launchd` no longer loads quarantined property lists, and Rosetta is going away. Neither affects an arm64 client (VERIFIED [A2]).

**If it goes to other users.** The same Developer ID path works. Add a crash reporter, a public update feed, and a license review. One license needs action: STTextView, if you adopt it (GPL v3 or paid) [E4]. SwiftTerm, GRDB, and Ghostty are MIT. FuzzyMatch and `@pierre/diffs` are Apache-2.0.

**If it goes to the Mac App Store.** The store requires the App Sandbox. A sandboxed shell is not useful, so the Local terminal target cannot ship there (UNVERIFIED detail). A remote-only client can ship with `com.apple.security.network.client`. Sparkle is not used in the store. The iPhone app has the same limit: no local PTY. This is why `LocalTarget` is a separate module in section 2.7.

### 2.11 Build and test loop for AI agents

**Project structure.**
- All code lives in SwiftPM modules. SwiftPM finds new files without any project file edit.
- One thin app target holds the entry point, `Info.plist`, entitlements, assets, and the Sparkle embed. Generate its project with XcodeGen `2.46.0` from a `project.yml` (MIT, already installed) (VERIFIED [L4], [X1]).
- Tuist `4.215.1` is stronger for large teams and Supacode uses it (VERIFIED [L5], [G17]). It is more than this project needs.
- Plain SwiftPM cannot produce a signed app bundle with entitlements without extra scripts (UNVERIFIED).
- Swift 6.4: "Swift Package Manager (SwiftPM) now uses Swift Build as its default build platform" (VERIFIED [W1]). `swift build` and Xcode now share one build engine.

**Tests.**
- Swift Testing for all logic: reducers, the frame codec, the Markdown block parser, diff mapping, resume. Run with `swift test`. No Xcode UI is needed.
- New in this toolchain: `swift test --maximum-repetitions N --repeat-until fail` finds flaky tests (VERIFIED [A1]).
- Snapshot tests: swift-snapshot-testing `1.19.7` (21 Oct 2026, MIT) (VERIFIED version [L6]). Render `NSView` and SwiftUI views at fixed sizes in light and dark. Record on one machine, because text rendering differs between OS versions (UNVERIFIED).
- Fixtures: record real host event logs and terminal byte streams. Tests, previews, and the app's replay mode all read the same files.

**How an agent verifies a UI change.**
1. `swift build` and `swift test` in the package. This takes seconds.
2. `xcodebuild -scheme App -destination 'platform=macOS' build`. XcodeBuildMCP `v2.7.1` wraps this for agents (VERIFIED version [L9]).
3. Previews as images: the Xcode MCP tool `RenderPreview` returns a rendered preview. Xcode 26.3 opened Xcode's tools to external agents through the Model Context Protocol (VERIFIED [A4]). Xcode 27 added `#Preview(arguments:)` grids and fixed `RenderPreview` for macOS preview groups (VERIFIED [A1]). `xcrun mcpbridge` is the stdio bridge, and it is on the laptop (VERIFIED [X1]). The usual setup command is `claude mcp add --transport stdio xcode -- xcrun mcpbridge` (UNVERIFIED, third-party guides).
4. Real app: start it with `--fixture <file> --window-size 1440x900`. Take a screenshot and an accessibility snapshot with `agent-desktop`, which is installed (VERIFIED [X1]). Peekaboo `v4.9.8` is an alternative (VERIFIED version [L10]).
5. Regression gate: the snapshot tests.

Warning: Screen Recording and Accessibility permissions need one human click on each machine where agents run. Agents cannot grant them.

Xcode 27 Beta 5 and later add an MCP server that runs without an open workspace: `sudo xcrun mcp-server enable` (VERIFIED [A1]). The beta on the laptop does not have this command (VERIFIED [X1]). Install the final Xcode 27 release.

**Build time.**
- Keep modules small and keep UI imports out of `IDEProtocol`, `IDEModels`, and `IDEStore`.
- Avoid macro-heavy dependencies.
- Turn on "Enable Compilation Caching". It "accelerates build times ... when switching between branches or performing clean builds" (VERIFIED [A3]). This matters because each agent works in its own worktree.
- Xcode 27's `@ContentBuilder` improves SwiftUI type-check time (VERIFIED [A2]).
- Xcode ships agent skills. `xcrun mcpbridge run-agent skills export` writes them as files (VERIFIED [X1]).

---

## 3. Options compared

### 3.1 UI framework

| Option | Pixel control | Speed at scale | iPhone reuse | Agent build loop | Verdict |
|---|---|---|---|---|---|
| SwiftUI only | Medium | Weak for trees, long text, focus | High | Good | No |
| AppKit only | High | High | Low | Good, more code | No |
| **AppKit shell, SwiftUI leaves** | High | High | Medium to high | Good | **Yes** |
| Rust GPUI | Highest | High | Low today | No previews, pre-1.0 | No |
| Tauri or Electron | Medium (CSS) | Medium | Medium (web) | Best hot reload | No, except one web island if needed |

### 3.2 Terminal

| Option | Effort | Risk | Verdict |
|---|---|---|---|
| **SwiftTerm 1.99.3** | Low | API moves until 2.0, IME bugs, speed below Ghostty | **Start here** |
| Ghostty surface, patched GhosttyKit | Low to medium | Internal API, 21 patches, one maintainer, binary download | Second backend if SwiftTerm fails the exit test |
| libghostty-vt 1.0 + own Metal view | High (weeks) | You own the renderer | Likely long-term target. **Use on the host now.** |
| xterm.js in WKWebView | Low | Not native, bridge cost | Emergency fallback |
| alacritty_terminal or wezterm-term by FFI | High | Rust toolchain, no C API | No |

### 3.3 Code viewer and editor

| Option | License | Platform | Status | Verdict |
|---|---|---|---|---|
| **Own `CodeView` on NSTextView (TextKit 1) + swift-tree-sitter** | Yours, MIT parts | macOS | Proven by CotEditor 7 | **First step** |
| STTextView 2.4.1 | GPL v3 or paid | macOS, iOS | Active | Upgrade path |
| CodeEditSourceEditor 0.15.2 | MIT | macOS | Stalled since Dec 2025 | No |
| Runestone 0.5.2 | MIT | iOS | Active | iPhone |
| Monaco 0.57.0 or CodeMirror 6 in WKWebView | MIT | All | Active | Only if you accept a web pane |
| Custom TextKit 2 editor | Yours | macOS, iOS | High effort | Later, if needed |

### 3.4 Diff

| Option | Inline comments | Hunk actions | Native | Effort | Verdict |
|---|---|---|---|---|---|
| **BlockList + `CodeView` hunks** | Yes, as rows | Yes, as rows | Yes | Medium | **Yes** |
| `@pierre/diffs` 1.6.4 in WKWebView | Yes | Yes | No | Low | Fallback |
| Monaco diff editor | Limited | Custom work | No | Low | No |
| Two synced full-file text views | Hard | Hard | Yes | Medium | No |

### 3.5 Chat transcript

| Option | Streaming speed | Selection | Risk | Verdict |
|---|---|---|---|---|
| SwiftUI `List` + Textual or MarkdownUI | Weak [M2] | In one text view only | High | No |
| SwiftUI + SwiftStreamingMarkdown | Good on iPhone, macOS not proven | In one block | Medium | Test candidate B |
| **`NSTableView` blocks + text views + SwiftUI cards** | Good if the 9 rules hold | In one block | Medium | **Plan A, test candidate A** |
| One TextKit 2 document for the chat | Poor in reports [M6] | Across messages | High | No |
| `WKWebView` transcript | Good | Across messages | Low for text, higher memory | Test candidate C, the fallback |

### 3.6 Other choices

| Topic | Choice | Rejected | Reason |
|---|---|---|---|
| File tree | `NSOutlineView` | SwiftUI `List` with children | Scale evidence [A29] |
| Fuzzy match | FuzzyMatch 1.4.0 in the client | Host round trip for each key | Zero network latency |
| Store | `@Observable` + pure reducers | TCA | Less build time, same data flow |
| Cache | GRDB 7.12.0 | SwiftData, files only | Control and speed |
| Network | `NetworkConnection` + `WebSocket` | `URLSessionWebSocketTask`, Starscream | Apple guidance [A6], stale library |
| Updates | Sparkle 2.10.1 | Manual copies | Standard and maintained |
| Project | SwiftPM + XcodeGen 2.46.0 | Tuist, hand-edited project | Smallest tool that works |
| Tests | Swift Testing + snapshots + fixtures | XCUITest as the main loop | Speed for agents |

---

## 4. Risks and unknowns

1. **Transcript quality (highest risk).** Two 2026 reports say native rich text chat is very hard ([M6], [C5]). The plan has a measured test and a web fallback. The cost of the fallback is one web process and a mixed look.
2. **SwiftTerm 2.0 is not final.** The API changed in 1.99 and can change again. IME bugs are open. Mitigation: pin `1.99.3`, hide it behind `TerminalSurface`, keep byte recordings as tests.
3. **libghostty surface is an internal API.** Each upstream change can break the patch set. Mitigation: use it only as a second backend.
4. **The snapshot format is not stable.** Both ends would need the same libghostty-vt version. Mitigation: send VT sequences for catch-up until both ends use libghostty-vt.
5. **OS movement.** The app is built with the macOS 27 SDK and runs on macOS 26. Glass, corner radii, and menus differ between the two. Test on both before the laptop moves to macOS 27.
6. **The laptop uses a beta Xcode.** Build 27A5218g lacks `xcrun mcp-server`. Mitigation: install the final Xcode 27.
7. **One WebSocket.** A large file transfer or a terminal flood can delay chat events. Mitigation: chunking, priorities, and flow control in the protocol, or QUIC streams later.
8. **AppKit skill of agents.** Agents may write SwiftUI better than AppKit (UNVERIFIED). Mitigation: the 5 components are small in number, each has tests and fixtures, and Xcode ships skills.
9. **Permissions for agent screenshots.** Screen Recording and Accessibility need a human click. A screenshot needs a logged-in graphical session on the host.
10. **TextKit 1 is the older engine.** It is not deprecated, but Apple invests in TextKit 2. `CodeView` hides the choice.
11. **Licenses.** STTextView is GPL or paid. Decide before any distribution.
12. **Not measured today:** SwiftUI `List` at 50,000 nodes on macOS 26.6, FuzzyMatch on 50,000 paths, SwiftTerm Metal frame times, `NSTextView` with a 50,000-line file, and SwiftStreamingMarkdown on macOS.
13. **Unknown:** when SwiftTerm 2.0 ships, if upstream Ghostty will add host-managed input and output to the surface, and if `claude` 2.1.x will emit OSC 7501.

---

## 5. What to prototype first

Build one fixture set first: 200 workspaces, one chat with 5,000 messages, a 100 tokens per second stream, a 50-file diff, a 50,000-path tree, and recorded terminal bytes. Each prototype reads it.

| # | Prototype | Time | Pass criteria |
|---|---|---|---|
| 1 | **Shell:** custom window chrome, `NSSplitViewController` with 4 panes, Outline sidebar with 200 workspaces, custom tab bar, palette `NSPanel` | 2 days | Smooth live resize at 120 Hz. First frame under 300 ms from a warm launch. Full keyboard path between the 6 regions. |
| 2 | **Terminal:** SwiftTerm 1.99.3 with Metal, fed from recordings and from a WebSocket echo server. Same recordings into patched GhosttyKit. | 2 days | `claude`, `codex`, vim, and htop draw correctly. Japanese IME works. A 150 MB `cat` does not block the UI. Reconnect replay gives the same screen text. |
| 3 | **Transcript test:** candidates A, B, and C from table 3.5 on the same fixture | 3 days | Open the 5,000-message chat in under 100 ms. No hitch above one frame during the stream in Instruments. The view stays pinned to the bottom. Memory stays under 300 MB. Selection and copy work. |
| 4 | **CodeView and diff:** open a 20,000-line file, highlight off the main thread, show the 50-file diff as a BlockList | 3 days | First paint under 100 ms. Colors arrive without a visible jump. Scrolling stays at 120 Hz. One inline comment and one hunk action work. |
| 5 | **Store and resume:** `HostConnection`, reducers, GRDB cache, random socket kills | 2 days | After each resume, client state equals host state in a repeated Swift Testing test. Launch from cache shows the sidebar before the network connects. |
| 6 | **Agent loop:** `--fixture` launch, `agent-desktop` screenshot, snapshot tests, Xcode MCP preview render, notarized build script | 1 day | An agent changes a view, proves it with a screenshot, and passes the snapshot gate with no human action. |

Do prototypes 2 and 3 early. They decide the two choices that can still change.

---

## 6. Sources

All were read on 10 Nov 2026 unless marked.

**Local checks**
- [X1] Commands on the laptop: `sw_vers`, `xcodebuild -version`, `swift --version`, `xcrun --find mcpbridge`, `xcrun mcpbridge --help`, `xcrun --find mcp-server`, `which agent-desktop xcodegen tuist zig`.

**Apple**
- [A1] Xcode 27 Release Notes: https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes
- [A2] macOS 27 Release Notes: https://developer.apple.com/documentation/macos-release-notes/macos-27-release-notes
- [A3] Xcode 26 Release Notes: https://developer.apple.com/documentation/xcode-release-notes/xcode-26-release-notes
- [A4] Xcode 26.3 Release Notes: https://developer.apple.com/documentation/xcode-release-notes/xcode-26_3-release-notes
- [A5] WWDC25 session 256, What's new in SwiftUI: https://developer.apple.com/videos/play/wwdc2025/256/
- [A6] TN3151, Choosing the right networking API: https://developer.apple.com/documentation/technotes/tn3151-choosing-the-right-networking-api
- [A7] Apple Developer Forums thread 731038: https://developer.apple.com/forums/thread/731038
- [A8] `NetworkConnection`: https://developer.apple.com/documentation/network/networkconnection
- [A9] Network `WebSocket`: https://developer.apple.com/documentation/network/websocket
- [A10] Network `QUIC`: https://developer.apple.com/documentation/network/quic
- [A11] `URLSessionWebSocketTask`: https://developer.apple.com/documentation/foundation/urlsessionwebsockettask
- [A12] Preventing Insecure Network Connections: https://developer.apple.com/documentation/security/preventing-insecure-network-connections
- [A13] `NSAllowsLocalNetworking`: https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsallowslocalnetworking
- [A14] TN3179, Understanding local network privacy: https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy
- [A15] TN3137, On Mac keychain APIs and implementations: https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains
- [A16] Customizing the notarization workflow: https://developer.apple.com/documentation/security/customizing-the-notarization-workflow
- [A17] Human Interface Guidelines, Materials: https://developer.apple.com/design/human-interface-guidelines/materials
- [A18] Adopting Liquid Glass: https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass
- [A19] `NSGlassEffectView`: https://developer.apple.com/documentation/appkit/nsglasseffectview
- [A20] `glassEffect(_:in:)`: https://developer.apple.com/documentation/swiftui/view/glasseffect(_:in:)
- [A21] `backgroundExtensionEffect()`: https://developer.apple.com/documentation/swiftui/view/backgroundextensioneffect()
- [A22] `NSSplitViewItem`: https://developer.apple.com/documentation/appkit/nssplitviewitem and `NSOutlineView`: https://developer.apple.com/documentation/appkit/nsoutlineview
- [A23] `NavigationSplitView`: https://developer.apple.com/documentation/swiftui/navigationsplitview
- [A24] `HSplitView`: https://developer.apple.com/documentation/swiftui/hsplitview
- [A25] `WindowDragGesture`: https://developer.apple.com/documentation/swiftui/windowdraggesture
- [A26] `NSWindow.StyleMask.nonactivatingPanel`: https://developer.apple.com/documentation/appkit/nswindow/stylemask-swift.struct/nonactivatingpanel
- [A27] `NSWindow.StyleMask.fullSizeContentView`: https://developer.apple.com/documentation/appkit/nswindow/stylemask-swift.struct/fullsizecontentview
- [A28] Forums thread 832946, List with DisclosureGroup: https://developer.apple.com/forums/thread/832946
- [A29] Forums thread 761829, hierarchical List performance: https://developer.apple.com/forums/thread/761829
- [A31] `onKeyPress(_:action:)`: https://developer.apple.com/documentation/swiftui/view/onkeypress(_:action:)
- [N1] macOS 27 release date (secondary, search summary only): https://www.macrumors.com/2026/09/10/macos-27-golden-gate-release-date/

**Swift**
- [W1] Swift 6.4 Released: https://www.swift.org/blog/swift-6.4-released/
- [W2] SE-0466: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0466-control-default-actor-isolation.md
- [W3] SE-0461: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0461-async-function-isolation.md
- [W4] SE-0475: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0475-observed.md
- [W5] SE-0506: https://github.com/swiftlang/swift-evolution/blob/main/proposals/0506-advanced-observation-tracking.md

**Ghostty and libghostty**
- [G1] Ghostty repository and README: https://github.com/ghostty-org/ghostty
- [G2] Ghostty tags (`vt-1.0.0`, `v1.4.0`): https://github.com/ghostty-org/ghostty/tags
- [G3] Mitchell Hashimoto, Libghostty 1.0, 6 Nov 2026: https://mitchellh.com/writing/libghostty-1-0
- [G4] libghostty-vt documentation and stability page: https://lib.ghostty.org/vt/ and https://lib.ghostty.org/vt/stability.html
- [G5] `PACKAGING-LIBGHOSTTY.md`: https://github.com/ghostty-org/ghostty/blob/main/PACKAGING-LIBGHOSTTY.md
- [G6] `include/ghostty.h`: https://github.com/ghostty-org/ghostty/blob/main/include/ghostty.h
- [G7] `include/ghostty/vt.h` and `vt/snapshot.h`: https://github.com/ghostty-org/ghostty/blob/main/include/ghostty/vt.h and https://github.com/ghostty-org/ghostty/blob/main/include/ghostty/vt/snapshot.h
- [G8] Swift XCFramework example: https://github.com/ghostty-org/ghostty/tree/main/example/swift-vt-xcframework
- [G9] Ghostling: https://github.com/ghostty-org/ghostling
- [G10] awesome-libghostty: https://github.com/Uzaaft/awesome-libghostty
- [G11] libghostty-spm and its patches: https://github.com/Lakr233/libghostty-spm and https://github.com/Lakr233/libghostty-spm/tree/main/Patches/ghostty
- [G12] Termini: https://github.com/arach/Termini
- [G13] Ghostty 1.4.0 release notes: https://ghostty.org/docs/install/release-notes/1-4-0
- [G14] OSC 7501 program status, 6 Oct 2026: https://mitchellh.com/writing/program-status-osc7501
- [G15] Reconnectable terminal exploration: https://github.com/ghostty-org/ghostty/issues/12175
- [G16] cmux: https://github.com/manaflow-ai/cmux
- [G17] Supacode and its `Tuist/Package.resolved`: https://github.com/supabitapp/supacode

**SwiftTerm and other terminals**
- [T1] SwiftTerm repository and README: https://github.com/migueldeicaza/SwiftTerm
- [T2] SwiftTerm releases: https://github.com/migueldeicaza/SwiftTerm/releases
- [T3] Migrating from 1.0 to 2.0: https://github.com/migueldeicaza/SwiftTerm/blob/main/Sources/SwiftTerm/Documentation.docc/MigratingFrom1To2.md
- [T4] GPU rendering: https://github.com/migueldeicaza/SwiftTerm/blob/main/Sources/SwiftTerm/Documentation.docc/GPURendering.md
- [T5] CPU profile: https://github.com/migueldeicaza/SwiftTerm/blob/main/Docs/io-cpu-profile.md
- [T6] SwiftTerm issues 12, 825, 826, 421, 498, 526: https://github.com/migueldeicaza/SwiftTerm/issues
- [O1] `alacritty_terminal`: https://crates.io/crates/alacritty_terminal
- [O2] WezTerm releases: https://github.com/wezterm/wezterm/releases
- [O3] xterm.js releases: https://github.com/xtermjs/xterm.js/releases
- [O4] ghostty-web: https://github.com/coder/ghostty-web

**Editors and diff**
- [E1] CodeEditSourceEditor: https://github.com/CodeEditApp/CodeEditSourceEditor
- [E2] CodeEditTextView: https://github.com/CodeEditApp/CodeEditTextView
- [E3] CodeEdit: https://github.com/CodeEditApp/CodeEdit
- [E4] STTextView and its license: https://github.com/krzyzanowskim/STTextView
- [E5] Runestone: https://github.com/simonbs/Runestone
- [E6] swift-tree-sitter: https://github.com/tree-sitter/swift-tree-sitter
- [E7] Neon: https://github.com/ChimeHQ/Neon
- [E8] CodeEditLanguages: https://github.com/CodeEditApp/CodeEditLanguages
- [E9] CotEditor and its releases: https://github.com/coteditor/CotEditor
- [E10] LanguageClient: https://github.com/ChimeHQ/LanguageClient
- [E11] npm registry: https://www.npmjs.com/package/monaco-editor , https://www.npmjs.com/package/@codemirror/view , https://www.npmjs.com/package/@codemirror/merge
- [E12] `@pierre/diffs`: https://github.com/pierrecomputer/pierre/tree/main/packages/diffs and https://diffs.com

**Markdown and transcript**
- [M1] swift-markdown-ui: https://github.com/gonzalezreal/swift-markdown-ui
- [M2] Textual and issues 47, 49, 87, 93: https://github.com/gonzalezreal/textual and https://github.com/gonzalezreal/textual/issues/47
- [M3] SwiftStreamingMarkdown: https://github.com/microsoft/SwiftStreamingMarkdown
- [M4] MarkdownView: https://github.com/LiYanan2004/MarkdownView
- [M5] swift-markdown: https://github.com/swiftlang/swift-markdown
- [M6] Artem Loenko, Native all the way, until you need text, 17 May 2026: https://justsitandgrin.im/posts/native-all-the-way-until-you-need-text/
- [M7] Gus Mueller on the same article: https://shapeof.com/archives/2026/5/artem_loenko_on_native_text_rendering.html

**SwiftUI on the Mac, commentary**
- [C1] Paulo Andrade, Using SwiftUI to Build a Mac-assed App in 2026, 6 May 2026: https://pfandrade.me/blog/mac-assed-swiftui-app/
- [C2] Daring Fireball on the follow-up: https://daringfireball.net/linked/2026/07/12/andrade-swiftui
- [C3] MacGeneration, July 2026: https://www.macg.co/macos/2026/07/swiftui-en-manque-de-maturite-sur-mac-apple-apporte-de-nouvelles-reponses-309799
- [C4] Michael Tsai roundup: https://mjtsai.com/blog/2026/05/08/building-shopie-for-mac-with-swiftui/
- [C5] Raycast, A Technical Deep Dive into the New Raycast, 14 May 2026: https://www.raycast.com/blog/a-technical-deep-dive-into-the-new-raycast
- [C6] WWDC26 SwiftUI summary (secondary): https://dev.to/arshtechpro/wwdc26-whats-new-in-swiftui-a-developers-breakdown-1333

**Other frameworks**
- [F1] Zed repository (`Cargo.toml`, `crates/gpui/README.md`): https://github.com/zed-industries/zed
- [F2] `gpui` on crates.io: https://crates.io/crates/gpui
- [F3] Tauri releases: https://github.com/tauri-apps/tauri/releases
- [F4] Electron releases: https://github.com/electron/electron/releases

**Libraries and tools**
- [L1] GRDB releases: https://github.com/groue/GRDB.swift/releases
- [L2] sqlite-data: https://github.com/pointfreeco/sqlite-data
- [L3] Sparkle 2.10.1: https://github.com/sparkle-project/Sparkle/releases/tag/2.10.1
- [L4] XcodeGen 2.46.0: https://github.com/yonaskolb/XcodeGen/releases/tag/2.46.0
- [L5] Tuist releases: https://github.com/tuist/tuist/releases
- [L6] swift-snapshot-testing releases: https://github.com/pointfreeco/swift-snapshot-testing/releases
- [L7] swift-testing: https://github.com/swiftlang/swift-testing
- [L8] FuzzyMatch: https://github.com/ordo-one/FuzzyMatch
- [L9] XcodeBuildMCP: https://github.com/getsentry/XcodeBuildMCP
- [L10] Peekaboo: https://github.com/steipete/Peekaboo
- [L11] swift-nio, websocket-kit, Starscream: https://github.com/apple/swift-nio , https://github.com/vapor/websocket-kit , https://github.com/daltoniam/Starscream
- [L12] swift-composable-architecture: https://github.com/pointfreeco/swift-composable-architecture
