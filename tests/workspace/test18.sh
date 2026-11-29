#!/bin/bash
# Test 18 (CONTRACTS-6.md 7.7), with the real programs: the real engine, the
# real tool, the real git. A workspace with uncommitted and staged work, a
# changed .env (a copied file), a 1 GB file outside git, and a shared folder
# is archived and restored. Every byte of every file is back, `git status`
# is the same when the index letter is ignored, the shared folder was not
# touched, and nothing was lost without a choice. Then, beyond 7.7, the
# workspace is archived again and deleted with its name.
#
#   tests/workspace/test18.sh [folder of bastiond and bastion]
#
# With no folder, it builds the engine of this repository. Everything is in
# /tmp/pw-test18, removed at the end. The lead runs it by hand: it is not in
# the gate (the Rust tests e45_ are).
set -euo pipefail

top="/tmp/pw-test18"
root="$top/root"
engine=""

# Only the engine that this script started, by its process ID: other tests
# run on this Mac at the same time, and their engines look the same.
cleanup() {
    if [ -n "$engine" ]; then
        kill -TERM "$engine" 2>/dev/null || true
        wait "$engine" 2>/dev/null || true
    fi
    rm -rf "$top"
}
trap cleanup EXIT
cleanup

if [ $# -ge 1 ]; then
    bin="$1"
else
    repo="$(cd "$(dirname "$0")/../.." && pwd -P)"
    (cd "$repo/engine" && cargo build -q -p bastion-cli)
    bin="$repo/engine/target/debug"
fi
mkdir -p "$top/bin" "$root" "$top/home"
cp "$bin/bastiond" "$bin/bastion" "$top/bin/"
tool() { HOME="$top/home" "$top/bin/bastion" --root "$root" "$@"; }
fail() {
    echo "TEST 18 FAILED: $1"
    [ ! -f "$root/state/bastiond.log" ] || tail -30 "$root/state/bastiond.log"
    exit 1
}
wait_for() { # what, command...
    local what="$1" tries=0
    shift
    until "$@" >/dev/null 2>&1; do
        tries=$((tries + 1))
        [ "$tries" -le 600 ] || fail "$what did not happen in 60 seconds"
        sleep 0.1
    done
}
# Not `grep -q`: it ends at the first match, the tool then dies of a closed
# pipe, and `pipefail` calls that a failure.
has() { grep "$@" > /dev/null; }
quiet_git() { git -c user.name=test -c user.email=test@example.com -c init.defaultBranch=main "$@"; }
# `git status --porcelain` with the index letter taken out, as a restore
# gives the work back (7.5 step 3): a staged change is a change, and a staged
# new file is not tracked.
status_of() {
    git -C "$1" status --porcelain | awk '{
        x = substr($0, 1, 1); y = substr($0, 2, 1); path = substr($0, 4)
        if (x == "?" || x == "A") print "?? " path
        else if (x == " ") print " " y " " path
        else if (y == " ") print " " x " " path
        else print " " y " " path
    }' | LC_ALL=C sort
}
# Every file and link under a folder, except its .git: the path, and the
# mode of a file or the target of a link.
list_of() {
    (cd "$1" && find . -path ./.git -prune -o \( -type f -o -type l \) -print | LC_ALL=C sort | while read -r path; do
        if [ -L "$path" ]; then
            echo "$path -> $(readlink "$path")"
        else
            echo "$path $(stat -f '%Lp' "$path" 2>/dev/null || stat -c '%a' "$path")"
        fi
    done)
}
sum_of() { (cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256); }
state_of() { tool workspace list | awk -v id="$1" '$1 == id { print $2 }'; }
is_state() { [ "$(state_of "$1")" = "$2" ]; }

# A project with an origin, a secret file that git ignores and the engine
# copies, and a shared folder.
main="$top/home/alpha"
mkdir -p "$main/src"
quiet_git init -q --bare "$top/alpha.git"
quiet_git -C "$main" init -q
cat > "$main/bastion.json" <<'JSON'
{"copyList": [".env*"], "sharedFolders": ["data"]}
JSON
echo ".env*" > "$main/.gitignore"
echo "SECRET=1" > "$main/.env"
echo "# alpha" > "$main/README.md"
printf 'pub fn one() -> u32 {\n    1\n}\n' > "$main/src/lib.rs"
echo "an old file" > "$main/old.txt"
quiet_git -C "$main" add .
quiet_git -C "$main" commit -q -m first
quiet_git -C "$main" remote add origin "$top/alpha.git"
quiet_git -C "$main" push -q origin main
mkdir "$main/data"
echo "shared by every workspace" > "$main/data/shared.txt"

HOME="$top/home" SHELL=/bin/sh "$top/bin/bastiond" --role local --root "$root" &
engine=$!
wait_for "the start of the engine" tool term list

project="$(tool project open "$main")" || fail "project open"
id="$(tool workspace create "$project")" || fail "workspace create"
wait_for "a ready workspace" is_state "$id" ready
folder="$root/w/$id"
name="$(tool workspace list | awk -v id="$id" '$1 == id { print $5 }')"
[ "$(cat "$folder/.env")" = "SECRET=1" ] || fail "no copy of .env"
[ "$(readlink "$folder/data")" = "$(cd "$main" && pwd -P)/data" ] || fail "no link to the shared folder"

# The work: not staged, staged, new and staged, deleted, not tracked, a
# changed copy, a note in .context, and 1 GB that git does not track.
printf '# alpha\n\nchanged, not staged\n' > "$folder/README.md"
printf 'pub fn one() -> u32 {\n    2\n}\n' > "$folder/src/lib.rs"
quiet_git -C "$folder" add src/lib.rs
echo "new and staged" > "$folder/staged-new.txt"
quiet_git -C "$folder" add staged-new.txt
rm "$folder/old.txt"
mkdir "$folder/notes"
echo "not tracked" > "$folder/notes/todo.txt"
printf '#!/bin/sh\necho tool\n' > "$folder/tool.sh"
chmod 755 "$folder/tool.sh"
echo "SECRET=2" > "$folder/.env"
echo "the plan" > "$folder/.context/plan.md"
if command -v mkfile >/dev/null 2>&1; then
    mkfile -n 1g "$folder/big.bin"
else
    truncate -s 1G "$folder/big.bin"
fi
# Bytes at its start and at its end, so that a file of zeros is not enough.
printf 'start' | dd of="$folder/big.bin" conv=notrunc 2>/dev/null
printf 'end' | dd of="$folder/big.bin" bs=1 seek=1073741821 conv=notrunc 2>/dev/null
[ "$(wc -c < "$folder/big.bin" | tr -d ' ')" = 1073741824 ] || fail "the big file is not 1 GB"

# What the workspace holds before: a copy (a clone on APFS: 1 GB costs
# nothing), the list of its files, its status, and the shared folder.
cp -cR "$folder" "$top/before" 2>/dev/null || cp -R "$folder" "$top/before"
list_of "$folder" > "$top/list.before"
status_of "$folder" > "$top/status.before"
git -C "$folder" status --porcelain > "$top/status.raw.before"
has '^M  src/lib.rs' "$top/status.raw.before" || fail "src/lib.rs is not staged before the archive"
has '^A  staged-new.txt' "$top/status.raw.before" || fail "staged-new.txt is not staged before the archive"
sum_of "$main/data" > "$top/shared.before"
head="$(git -C "$folder" rev-parse HEAD)"

# The preview: the big file is TOO_LARGE, .env is CHANGED_COPY, and
# nothing else would be lost.
tool workspace archive "$id" --preview > "$top/preview" || fail "the preview"
echo "--- the preview"
cat "$top/preview"
has '^too_large  *1073741824  big.bin$' "$top/preview" || fail "the preview does not name big.bin as TOO_LARGE"
has '^changed_copy  *9  .env$' "$top/preview" || fail "the preview does not name .env as CHANGED_COPY"
[ "$(wc -l < "$top/preview" | tr -d ' ')" = 2 ] || fail "the preview names more than the two entries"
is_state "$id" ready || fail "a preview changed the state"
list_of "$folder" | cmp -s - "$top/list.before" || fail "a preview changed a file"

# The archive, with KEEP for both (the tool keeps every entry that no option names).
started=$(date +%s)
[ "$(tool workspace archive "$id" | tail -1)" = "$id" ] || fail "the archive"
echo "--- archived in $(( $(date +%s) - started )) s"
is_state "$id" archived || fail "the workspace is not archived: $(tool workspace list)"
[ ! -e "$folder" ] || fail "the folder of an archived workspace is still there"
[ "$(wc -c < "$root/state/archive/$id/files/big.bin" | tr -d ' ')" = 1073741824 ] || fail "the big file is not kept"
[ "$(cat "$root/state/archive/$id/files/.env")" = "SECRET=2" ] || fail ".env is not kept"
[ "$(cat "$root/state/archive/$id/context/plan.md")" = "the plan" ] || fail ".context is not kept"
[ "$(git -C "$main" rev-parse "refs/heads/$name")" = "$head" ] || fail "the branch did not stay"
git -C "$main" worktree list --porcelain | has "$id" && fail "git still knows the worktree"
sum_of "$main/data" | cmp -s - "$top/shared.before" || fail "the archive touched the shared folder"
tool term open --workspace "$id" >/dev/null 2>&1 && fail "a terminal opened in an archived workspace"

# The restore.
started=$(date +%s)
[ "$(tool workspace restore "$id")" = "$id" ] || fail "the restore"
echo "--- restored in $(( $(date +%s) - started )) s"
is_state "$id" ready || fail "the workspace is not ready: $(tool workspace list)"
[ ! -e "$root/state/archive/$id" ] || fail "the archive still holds something: $(find "$root/state/archive/$id")"

# Every byte of every file is back, compared file by file. The lists are
# the same too: no file is missing, and none came.
list_of "$folder" > "$top/list.after"
diff "$top/list.before" "$top/list.after" || fail "the files are not the same as before"
files=0
while read -r path; do
    if [ -L "$top/before/$path" ]; then
        [ "$(readlink "$top/before/$path")" = "$(readlink "$folder/$path")" ] || fail "the link $path points somewhere else"
    else
        cmp -s "$top/before/$path" "$folder/$path" || fail "the bytes of $path are not back"
    fi
    files=$((files + 1))
done < <(cd "$top/before" && find . -path ./.git -prune -o \( -type f -o -type l \) -print)
echo "--- $files files compared byte by byte, 1 GB among them"
[ "$(cat "$folder/.env")" = "SECRET=2" ] || fail "the changed .env is not back"

# `git status` is the same when the index letter is ignored, and the work
# came back unstaged.
status_of "$folder" > "$top/status.after"
diff "$top/status.before" "$top/status.after" || fail "git status is not the same as before"
git -C "$folder" status --porcelain > "$top/status.raw.after"
has '^ M src/lib.rs' "$top/status.raw.after" || fail "the staged change did not come back as a change"
has '^?? staged-new.txt' "$top/status.raw.after" || fail "the staged new file did not come back untracked"
[ -z "$(git -C "$folder" diff --cached --name-only)" ] || fail "something is staged after the restore"
[ "$(git -C "$folder" rev-parse HEAD)" = "$head" ] || fail "HEAD moved"
[ "$(git -C "$folder" branch --show-current)" = "$name" ] || fail "the workspace is not on its branch"
echo "--- git status, before (index letter ignored) and after"
cat "$top/status.after"

# The shared folder was not touched, and the main folder is as it was.
sum_of "$main/data" | cmp -s - "$top/shared.before" || fail "the restore touched the shared folder"
[ "$(readlink "$folder/data")" = "$(cd "$main" && pwd -P)/data" ] || fail "no link to the shared folder after the restore"
[ -z "$(git -C "$main" status --porcelain)" ] || fail "the main folder is not clean: $(git -C "$main" status --porcelain)"

# Nothing was lost without a choice: the preview of now names the same two.
tool workspace archive "$id" --preview > "$top/preview.after" || fail "the second preview"
diff "$top/preview" "$top/preview.after" || fail "the second preview is not the first"

# Beyond 7.7: archive again, then delete. Only with the name.
[ "$(tool workspace archive "$id" | tail -1)" = "$id" ] || fail "the second archive"
tool workspace delete "$id" "not-$name" >/dev/null 2>&1 && fail "a delete with another name worked"
is_state "$id" archived || fail "a refused delete changed the state"
tool workspace delete "$id" "$name" || fail "the delete"
[ -z "$(state_of "$id")" ] || fail "the workspace is still listed"
[ ! -e "$root/state/archive/$id" ] || fail "the kept files are still there"
[ -z "$(git -C "$main" for-each-ref "refs/bastion/cp/$id/")" ] || fail "the checkpoint refs are still there"
[ "$(git -C "$main" rev-parse "refs/heads/$name")" = "$head" ] || fail "the branch did not stay after the delete"
sum_of "$main/data" | cmp -s - "$top/shared.before" || fail "the delete touched the shared folder"

checks="$(tool doctor || true)"
echo "$checks" | has '^ok *workspaces' || fail "doctor: workspaces: $(echo "$checks" | grep workspaces)"

echo "TEST 18 PASSED: uncommitted and staged work, a changed .env, 1 GB outside git and a shared folder: archived, restored, every byte back. Then archived and deleted"
