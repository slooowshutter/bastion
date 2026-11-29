#!/bin/bash
# The `swift` of a builder inside the sandbox (scripts/sandboxed.sh puts it
# first on PATH). For build, test, run and package it adds: no SwiftPM
# sandbox (one sandbox cannot nest in another), and cache, config and
# security folders inside the folder of the card.
real=/usr/bin/swift
case "${1:-}" in
    build|test|run|package)
        sub="$1"; shift
        home="${BASTION_WORK:?}/.swiftpm-home"
        exec "$real" "$sub" --disable-sandbox --cache-path "$home/cache" --config-path "$home/config" --security-path "$home/security" "$@" ;;
    *) exec "$real" "$@" ;;
esac
