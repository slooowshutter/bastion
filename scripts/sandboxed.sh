#!/bin/bash
# Runs a command inside the sandbox of a builder (scripts/builder.sb).
#
#   scripts/sandboxed.sh <folder of the card> <command> [arguments...]
#
# The lead runs this script from its own repository, never the copy inside the
# folder of a card: a builder must not be able to change the wrapper or the
# profile that confine it. Everything that runs code of a card goes through
# here: the builder, and also the gate and the tests that the lead runs on it.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
work="$(cd "${1:?usage: scripts/sandboxed.sh <folder> <command...>}" && pwd -P)"
shift
case "$work" in
    "$HOME/pitwall-build/"?*) ;;
    *) echo "sandboxed.sh: $work is not a folder of a card under ~/pitwall-build" >&2; exit 2 ;;
esac
build="$HOME/pitwall-build"
port=7439

# The egress proxy: the one way from the sandbox to the model service.
if ! nc -z 127.0.0.1 "$port" 2>/dev/null; then
    mkdir -p "$build/logs"
    nohup python3 "$here/egress-proxy.py" "$port" "$build/logs/egress-proxy.log" > /dev/null 2>&1 &
    for _ in 1 2 3 4 5 6 7 8 9 10; do nc -z 127.0.0.1 "$port" 2>/dev/null && break; sleep 0.2; done
fi

# The `swift` that a builder finds first: it points SwiftPM at folders inside
# the card and switches off the sandbox of SwiftPM, which cannot nest in ours.
mkdir -p "$build/lead-bin"
cp -f "$here/swift-shim.sh" "$build/lead-bin/swift"
chmod 755 "$build/lead-bin/swift"

# A small, known environment: nothing of the lead's session leaks in.
exec env -i \
    HOME="$HOME" USER="$USER" LOGNAME="$USER" SHELL=/bin/bash LANG=en_US.UTF-8 TERM=xterm-256color \
    TMPDIR="${TMPDIR:-/tmp}" \
    PATH="$build/lead-bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$HOME/.opencode/bin" \
    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
    PITWALL_SANDBOX=1 PITWALL_WORK="$work" \
    CARGO_HOME="$work/.cargo-home" CARGO_NET_OFFLINE=true \
    HTTPS_PROXY="http://127.0.0.1:$port" HTTP_PROXY="http://127.0.0.1:$port" \
    https_proxy="http://127.0.0.1:$port" http_proxy="http://127.0.0.1:$port" \
    NO_PROXY=localhost,127.0.0.1 no_proxy=localhost,127.0.0.1 \
    /bin/bash -c 'cd "$PITWALL_WORK" && exec sandbox-exec -D "WORK=$PITWALL_WORK" -D "HOME=$HOME" -f "$0" "$@"' "$here/builder.sb" "$@"
