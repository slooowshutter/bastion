#!/bin/bash
# Records the raw output bytes of a program for tests/fixtures/recordings.
# tmux is the terminal that the program talks to, so terminal queries get an
# answer, and `pipe-pane` writes exactly the bytes that the program wrote.
#
#   scripts/record-terminal.sh <name> <cols> <rows> <keys file>
#
# The keys file has one step for each line:
#   sleep <seconds>
#   text <literal text to type>
#   keys <arguments of tmux send-keys, for example: Enter, Escape, C-c>
# The session starts a plain `zsh -f` with the prompt "$ " in a new empty folder,
# with a small clean environment: HOME, USER, PATH, and CLAUDE_CONFIG_DIR when set.
set -euo pipefail
name="$1"; cols="$2"; rows="$3"; keys="$4"
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/tests/fixtures/recordings"
sock="pitwall-rec-$$"
work="$(mktemp -d)"
mkdir -p "$out"
: > "$out/$name.bin"

tmux -L "$sock" -f /dev/null new-session -d -x "$cols" -y "$rows" -s rec -c "$work" \
    "sleep 1; exec env -i HOME='$HOME' USER='$USER' LOGNAME='$USER' PATH='$PATH' SHELL=/bin/zsh ${CLAUDE_CONFIG_DIR:+CLAUDE_CONFIG_DIR='$CLAUDE_CONFIG_DIR'} PS1='\$ ' TERM=xterm-256color LANG=en_US.UTF-8 /bin/zsh -f"
tmux -L "$sock" set -g default-terminal xterm-256color
tmux -L "$sock" set -g status off
tmux -L "$sock" pipe-pane -t rec -o "cat > '$out/$name.bin'"
sleep 2

while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
        "sleep "*) sleep "${line#sleep }" ;;
        "text "*)  tmux -L "$sock" send-keys -t rec -l "${line#text }" ;;
        "keys "*)  # shellcheck disable=SC2086
                   tmux -L "$sock" send-keys -t rec ${line#keys } ;;
        ""|"#"*)   ;;
        *) echo "bad step: $line" >&2; exit 2 ;;
    esac
done < "$keys"

sleep 1
tmux -L "$sock" kill-server 2>/dev/null || true
rm -rf "$work"
printf '{ "cols": %s, "rows": %s }\n' "$cols" "$rows" > "$out/$name.json"
echo "$name: $(wc -c < "$out/$name.bin" | tr -d ' ') bytes"
