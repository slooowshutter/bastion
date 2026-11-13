#!/bin/bash
# Makes apple/PitwallKit/Sources/PitwallKit/Proto/pitwall.pb.swift from the
# schema. With --check it writes nothing and fails when the file is stale.
# The plugin protoc-gen-swift is built once from the pinned swift-protobuf.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
kit="$root/apple/PitwallKit"
out="$kit/Sources/PitwallKit/Proto"
checkout="$kit/.build/checkouts/swift-protobuf"
plugin="$checkout/.build/release/protoc-gen-swift"

if [ ! -x "$plugin" ]; then
    [ -d "$checkout" ] || swift package --package-path "$kit" resolve
    swift build -c release --product protoc-gen-swift --package-path "$checkout" >&2
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
protoc -I "$root/proto" --plugin="protoc-gen-swift=$plugin" \
    --swift_opt=Visibility=Public --swift_opt=FileNaming=DropPath \
    --swift_out="$tmp" pitwall/v1/pitwall.proto

if [ "${1:-}" = "--check" ]; then
    cmp -s "$tmp/pitwall.pb.swift" "$out/pitwall.pb.swift" || {
        echo "pitwall.pb.swift is stale. Run scripts/gen-proto-swift.sh" >&2
        exit 1
    }
    echo "pitwall.pb.swift matches the schema"
else
    mkdir -p "$out"
    cp "$tmp/pitwall.pb.swift" "$out/pitwall.pb.swift"
    echo "wrote $out/pitwall.pb.swift"
fi
