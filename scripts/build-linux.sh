#!/bin/bash
# Builds the engine for Linux as one static arm64 program (card E14,
# ARCHITECTURE.md section 3). It prints the path of `bastiond`.
#
#   scripts/build-linux.sh
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
# The Rust of rustup, not of Homebrew: only rustup has the Linux target.
export PATH="$HOME/.cargo/bin:$PATH"
target=aarch64-unknown-linux-musl

for tool in cargo-zigbuild zig; do
    command -v "$tool" > /dev/null || { echo "build-linux.sh: $tool is not installed" >&2; exit 1; }
done
( cd "$root/engine" && cargo zigbuild --release --target "$target" -p bastion-cli )

out="$root/engine/target/$target/release"
for program in bastiond bastion; do
    kind="$(file -b "$out/$program")"
    case "$kind" in
        *ELF*64-bit*aarch64*statically\ linked*) ;;
        *) echo "build-linux.sh: $out/$program is not a static arm64 ELF program: $kind" >&2; exit 1 ;;
    esac
done
echo "$out/bastiond"
