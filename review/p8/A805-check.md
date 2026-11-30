# A805 check (commit 570ffa10)

I read the diff, the card, CONTRACTS-8.md 7.8, 7.9, 7.12 and section 9, CONTRACTS-6.md 7.6, AGENTS.md and the six pictures. I compared them with `DeleteWorkspaceSheet` (a30b-delete*.png) and `WorkspaceBarView` (a13-bar.png). I built and ran nothing.

What passes: only the four files of "You may change" were edited, and the header and list hunks are inside their part 8 sections. Every `notBuilt("A805")` is gone. The diff has no force unwrap, no `try!`, no `@unchecked Sendable` and no `nonisolated(unsafe)`. The name must match exactly, with no trimming and no case folding. `even_if_changed` is true only after the refusal of 7.12 and a second typed name. Only that fixed start of the host's text is read, with a comment that says so. Any other refusal, and any refusal of a half-made copy, is shown as it came. Every host text is plain `stringValue`, never Markdown. A workspace in any state other than `READY` gets no move item. The Local engine never appears under "Move to", and "Take offline" is never offered on the Local engine. `isReadOnly` is true for `MOVING` and `MOVED`. The `MOVED` menu holds only "Show on" and "Remove the old copy…".

Counts: 0 blockers, 2 major, 8 minor.

1. **Major.** `apple/MacApp/Sources/BastionMacUI/Work/WorkspaceHeader.swift:369, 401, 408-419`. "Take offline" and "Send back to <host>" are on while a move runs, in a menu that AppKit shows.
   Evidence: `add` makes `NSMenu()` with `autoenablesItems` true, and the caller's menu (card A806) is not known. Only the submenu sets `autoenablesItems = false` (line 378). With auto-enable on, `NSMenuItem.isEnabled` has no effect. AppKit enables any item whose target answers the action, and `MoveMenuTarget` answers `fire` and has no `validateMenuItem`. So `entry.isEnabled = item.isOn` is overwritten when the menu opens, and section 9 ("All are off while a move runs in the app") fails for the top-level items. The "Move to" parent has the same problem. `fire()` also never checks `isOn`. `MoveRunner` answers `busy`, so a second move does not start, but the owner still gets a sheet and a check for nothing. The tests miss this because `performActionForItem(at:)` and `isEnabled` are read without `menu.update()`.
   Fix: make `MoveMenuTarget` conform to `NSMenuItemValidation` with `func validateMenuItem(_:) -> Bool { item.isOn }`, and add `guard item.isOn else { return }` in `fire()`. Add an `a805_` test that builds the menu with `moveRuns` true, calls `menu.update()` and expects every move item off.

2. **Major (look).** `apple/MacApp/Sources/BastionMacUI/Review/OldCopyView.swift:186-188, 333-336`. Pictures `a805-sheet-old-copy.png` and `a805-sheet-half-made.png`. The sheet has the wrong height and the problem line is in the wrong place.
   Evidence: the sheet is a fixed 440×360, while `DeleteWorkspaceSheet` is 440×280. In the first state and in the half-made sheet, about 130 pt of empty space sits between the field and the buttons. The problem line ("this workspace is moving") is pinned just above the buttons, far from the field it concerns. `DeleteWorkspaceSheet` puts it `gap` under the field. The fixed height also does not grow with the text: a long host name (four lines of body text) or a three-line second text pushes the second field into the problem line at `buttonsY - gap - textLineHeight`.
   Fix: lay the problem out `gap` under the last field, as `DeleteWorkspaceSheet` does. Make `size` 440×280. Override `intrinsicContentSize` (or set the frame height in `refresh`) to the height the content needs, so the sheet grows only when the second text and field show. Shoot the pictures again.

3. **Minor (needs the lead).** `WorkspaceHeader.swift:470`. "Cancel the move" is offered on a target row that the contract never lets you cancel.
   Evidence: a target row exists only from step 5 of `move_in_finish` (7.8 step 5). From step 5 on, `move_cancel` on the target is always `FAILED_PRECONDITION` "the move is past the point where it can be cancelled on this host" (7.9). `make` still gives a `MOVING` row with step `MOVE_IN` and no error "Go on" and "Cancel the move". The builder followed the doc comment ("Else Moving, with Go on and Cancel the move"), and the host refuses safely.
   Fix, once the lead agrees: when `workspace.step == .moveIn` and there is no error, show `[.goOn]` only.

4. **Minor (text).** `OldCopyView.swift:63`, the body text of the half-made sheet. "its rows" is database jargon that no owner understands. "The checkpoints … stay" misleads: 7.9 keeps only the git refs, and the checkpoint rows are removed, so the app no longer lists them. The text also never says that the original workspace is safe.
   Fix: "This removes the half-made copy of <name> from <host>: its folder and its chats there. The workspace on the other host is not touched. Its branch stays. This cannot be undone."

5. **Minor (text).** `OldCopyView.swift:61`, the body text of the old-copy sheet. "its folder and its files" says the same thing twice and leaves out what CONTRACTS-6.md 7.6 also removes: the chats and checkpoints of that copy on that host. "The workspace stays where it moved to." reads awkwardly. This text says "from <host>" while the half-made text says "on <host>".
   Fix: "This removes the old copy of <name> from <host>: its folder, and its chats and checkpoints on <host>. The moved workspace is not touched. Its branch stays. This cannot be undone."

6. **Minor (text).** `OldCopyView.swift:72`. "The old copy changed after the move: 3 files." reads like a log line.
   Fix: "3 files of the old copy changed after the move. Removing it loses those changes. Type the name again to remove it anyway." Use "1 file of the old copy changed…" for one file, and update the builder's own test `a805_oneFileIsNotFiles` (`contains("1 file.")`) to match.

7. **Minor (accessibility).** `OldCopyView.swift:211-212, 222-225` and `WorkspaceHeader.swift:563-572`.
   Evidence: neither name field has an accessibility label. VoiceOver reads only the placeholder "tie-break" for both fields, so the second field cannot be told apart from the first. The bar of the bytes is a plain `NSView` with no role and no value.
   Fix: `nameField.setAccessibilityLabel(nameLabel.stringValue)` and `againField.setAccessibilityLabel("Type the name again to remove it anyway")`. On the track: `setAccessibilityElement(true)`, `setAccessibilityRole(.progressIndicator)`, `setAccessibilityValue(model.fraction)` and the label `model.text`.

8. **Minor.** `OldCopyView.swift:194-195`. The model writes back into the field the owner is typing in.
   Evidence: each `.typed` that the model echoes back changes `model.typed`, so `didSet` sets `nameField.stringValue` while the field is being edited. That replaces the editor's text and likely moves the caret to the end, so typing in the middle of the name jumps. `DeleteWorkspaceSheet` never writes its field from the model.
   Fix: write only when `nameField.stringValue != model.typed`, and the same for `againField`.

9. **Minor (tests).** `apple/MacApp/Tests/BastionMacUITests/A805ExtraTests.swift`.
   Evidence: no test checks that an off item cannot be picked from the menu as AppKit shows it (finding 1). None checks that `typedAgain` equal to the name, with no refusal first, leaves `evenIfChanged` false, or that a second refusal clears a stale `typedAgain`.
   Fix: add those three tests.

10. **Minor (look).** `WorkspaceHeader.swift:501-502, 566, 570`. Picture `a805-bar-running.png`. The empty part of the track (`raised` on `surface`) is almost invisible, so the bar reads as a short amber stroke floating at the far right. The move sheet's own bar (`MoveSheet.MoveBar`) is 6 pt high with a `blue` fill, so the same move changes look when the sheet hands over to the row. The sizes 160 and 4 are not in `Theme`.
   Fix: use the sheet bar's height and fill, a track that can be seen (`Theme.Color.line` or as the sheet's bar), and ask the lead for a `Theme` metric of the width.

Pictures seen: a805-sheet-old-copy, a805-old-copy-changed, a805-sheet-half-made, a805-half-made-bar, a805-bar-running, a805-bar-moving-elsewhere. The bars match `WorkspaceBarView`: same dot, font, buttons and padding. The sheets match `DeleteWorkspaceSheet` in font, colors and buttons, but not in height or in where the problem line sits (finding 2).
