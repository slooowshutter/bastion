#!/bin/bash
# Runs code of a card for the lead, inside the sandbox: the gate, or any
# command. The lead never runs code that a builder wrote outside the sandbox
# before the card is reviewed and merged.
#
#   scripts/card-gate.sh <ID> [--rust|--swift]      the gate of the card
#   scripts/card-gate.sh <ID> -- <command...>       any command, in the folder of the card
#
# The gate script is the copy in the folder of the card. A builder cannot
# change it: the sandbox makes scripts/ read-only for it, and
# scripts/check-card.sh fails for any change there.
set -euo pipefail
id="${1:?usage: scripts/card-gate.sh <ID> [--rust|--swift] | <ID> -- <command...>}"
shift
root="$(cd "$(dirname "$0")/.." && pwd -P)"
build="${BASTION_BUILD:-$HOME/bastion-build}"
tree="$build/$id"
if [ "${1:-}" = "--" ]; then
    shift
    exec "$root/scripts/sandboxed.sh" "$tree" "$@"
fi
exec "$root/scripts/sandboxed.sh" "$tree" /bin/bash scripts/gate.sh "$id" "$@"
