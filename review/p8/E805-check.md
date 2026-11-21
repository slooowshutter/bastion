# E805 check (move_pack.rs, diff 9137dbfb..1d6180fa)

Scope: only `engine/work/src/move_pack.rs` changed. No acceptance test changed, no manifest or lock file touched, no new dependency, no `not_built("E805")` left, no `unwrap`/`expect` outside `mod tests`, no async code. The 8 unit tests that the card asks for are there.
Run: `cd engine && cargo test -p pitwall-work e805_`, once, in the foreground. It ended with no failure. cargo stops at the first test binary that fails, and the binaries after `e805_move_pack` ran and passed. I kept only the last lines of the output, so I did not see the line of each test.

Counts: 0 blocker, 2 major, 5 minor.

---

## 1. Major: a link can point outside its pack. The text check does not see links. (Confirms review item 1 and the builder's note. The fix proposed there is not enough.)

`engine/work/src/move_pack.rs:536-556` (`check_target`). The check counts depth over the target text: line 543 sets the start depth, and the loop at 544-554 changes it. It never asks what a part names. On the disk, a `..` after a link goes up from the link's target, not from the link. I ran this in /tmp with the reader's exact shapes, and each passes `check_target`:
- `d/up -> ..`, then `x -> d/up/..`: x resolves to the parent of the root.
- `y -> x/..` resolves two levels up. A chain of such links reaches `/`, and from there any path.
- `.context/attachments -> ../d/up/..` (allowed, see 3) resolves to the parent of the worktree. `attachments.rs:177-200` makes folders and opens `.part` through it, so an upload by the owner writes outside the workspace.

This breaks section 11 ("links ... never escaping their pack"; "Write outside the folders of its workspace"). The code follows the card's recipe word for word (7.5: "joined to the folder of the link"). The contract's text is what falls short.

Fix proposed by the review: "refuse a target part that names a link of this pack". It misses three cases:
- (a) Order. The writer sorts by bytes, so `a -> z/up/..` comes before the link `z/up`.
- (b) Case and Unicode. `d/UP/..` names `d/up` on APFS.
- (c) Links of the target worktree that are not in the pack. These are the shared-folder links of CONTRACTS-2.md 6.1 step 4, made in step 11 of 7.8, and the tracked links of the checkout in step 10. Example: `x -> node_modules/../.git/hooks` counts as inside, but it resolves to `<main>/.git/hooks`.

Smallest fix, text only, no disk:
- Keep `(path, target)` for each link.
- After the end byte, before the final chmod, refuse a link where a `..` part pops a part that is not a folder entry of this pack (exact bytes).
- The link's own folder parts pass by `check_place`, so `a/../b` with folder `a` is still accepted (unit test).
- Add a unit test for `d/up -> ..` with `x -> d/up/..`, and one for `x -> nm/..` where `nm` is not in the pack.

Note for the lead: step 10 (`git read-tree -u`) already lets a hostile bundle put a tracked link with any target in the worktree. So the end-to-end promise of section 11 needs a look outside this card as well.

## 2. Major (contract gap, for the lead): the writer packs names that the reader refuses

`move_pack.rs:245-272` (`walk`). The doc comment (lead, S8b) says "The writer applies no path rule of the reader". But a walked folder (`.context/` whole, a shared folder) can hold names that the reader then refuses (`check_path`, 513-530):
- a nested repository, i.e. a `.git` part. Examples: an agent clones a library into `.context/`; `pip install -e git+…` leaves `.venv/src/<pkg>/.git` in a shared `.venv`.
- a control character. Example: macOS writes `Icon\r` for any folder with a custom icon.
- on Linux, a name that is not UTF-8.

The result: the whole package is refused at the target as "the package is damaged" (7.8 step 2), after every byte was carried. Such a workspace can never move. 7.4 also says "Never in a package: … a nested repository".

Smallest fix (needs the lead to change that doc comment): in `walk`, leave out a child the reader would refuse, with one `tracing::info!` line, as for a FIFO. That is a name equal to `.git` in any case, a name with a control character, or a name that is not UTF-8.

## 3. Minor: no refusal for a link at a parent of a copy-list path, or at `.context/attachments` (confirms review item 2: the contract's text is met, its aim is not)

`move_pack.rs:465`. Only the exact paths are refused.
- **Copy list.** Step 11 of 7.8 runs the `COPY` step. There, `copy::copy_one` (`copy.rs:203-220`) calls `create_dir_all(parent)` and `rename` through any link among the parents. A link at `config` therefore takes the files of `config/*.json` from the main folder. A link exactly at a copy-list path is harmless: `copy_files` puts it in `left_alone`.
- **`.context`.** `.context` has no parent but the root. The real exposure is `.context/attachments`, which `attachments.rs` writes through.

With finding 1 fixed, these redirects stay inside the pack or reach a shared folder. Without that fix, they lead outside (see 1).

Smallest fix in E805: also refuse a link at `.context/attachments` in `Worktree`. For a pattern that has a `/`, also refuse a link whose path matches the pattern cut to its first k parts. A pattern with no `/` (`.env*`) can sit below any folder, so the reader cannot cover it. `copy_one` should check `moves::stays_inside` (another card, lead).

## 4. Minor: the `.context` and copy-list checks are case-sensitive (confirms review item 3, partly)

`move_pack.rs:465`: `path == ".context"`, and `copy::matches` compares characters exactly (`copy.rs:63-90`). On APFS (case-insensitive by default), a link `.CONTEXT` answers as `.context`; I ran this in /tmp. It lands there when the worktree has no `.context` yet.
- Unicode forms do not matter for `.context`, which is ASCII. They matter only for a copy-list pattern that is not ASCII, and a fix for that needs a normalization table, which is a new dependency. Leave that case.
- Related: on an HFS+ volume, `.g\u{200C}it` is `.git`, because HFS+ ignores that character. `is_control` lets it through; the contract does not ask for it.

Smallest fix: `path.eq_ignore_ascii_case(".context")`. Lower-case the pattern and the path in ASCII before `copy::matches`.

## 5. Minor: the writer can write a path twice when entries overlap

`move_pack.rs:225-242`, together with `walk` at 249-250.
- Entries `[".context/plan.md", ".context"]`: the writer writes `.context` first as a parent folder, then again as the walked folder.
- `[".context", ".context/plan.md"]`: the writer writes the file twice.

Either way the reader refuses the pack ("twice"). The doc comment does not promise to remove duplicates, but this case can happen in E806b: a copy-list file under `.context/` plus `.context` whole.

Smallest fix: answer `Io`/`TooLarge` at once for an entry whose path is equal to, or below, an entry written before. Or E806b's card says that entries never overlap.

## 6. Minor: the reader keeps every path in memory

`move_pack.rs:357` (`seen: HashMap<String, u8>`). A hostile pack can hold 200,000 paths of up to 4,096 bytes each, which is about 800 MB. Only on Linux: macOS stops a path at 1,024 bytes at the disk.

Smallest fix: keep a 128-bit hash of each path (`sha2` is a dependency already). Or accept it, since the contract's limits bound it.

## 7. Minor: folders of mode 0500 or 0000 block what comes after

`move_pack.rs:379-381` and 200.
- If `set_permissions` fails partway through the final loop, some child folders are already 0500. `remove_dir_all(into)` then fails, and `into` stays; this is logged.
- After a read that succeeds, `moves::move_into` moves names out of such a folder (`merge`), and E809a removes `unpacked/`. Both need write permission on it and fail with `EACCES`.

This follows the card ("a folder of mode 0500 still takes its files"), so it is for E807b and E809a: they should set the folder to 0700 before they move or remove. In this card: on an error, set the folders back to 0700 before `remove_dir_all`.
