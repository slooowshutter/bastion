#!/bin/bash
# Runs a command inside the sandbox of a builder (scripts/builder.sb).
#
#   scripts/sandboxed.sh <folder of the card> <command> [arguments...]
#
# The command sees PITWALL_SANDBOX=1. scripts/gate.sh then tells SwiftPM and
# xcodebuild not to start their own sandbox, which cannot nest in this one.
set -euo pipefail
work="$(cd "${1:?usage: scripts/sandboxed.sh <folder> <command...>}" && pwd -P)"
shift
here="$(cd "$(dirname "$0")" && pwd)"
export PITWALL_SANDBOX=1
exec sandbox-exec -D "WORK=$work" -D "HOME=$HOME" -f "$here/builder.sb" "$@"
