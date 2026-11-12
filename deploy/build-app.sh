#!/bin/bash
# Builds the release bundle of the Mac app with the engine programs of the
# last deploy inside, so that the app and that host are the same build.
#
#   deploy/deploy-host.sh <ssh host>     first: it builds the engine of this commit
#   deploy/build-app.sh                  then: the app, with those programs
#
# The app sends the build string of its own engine to a host, and a host
# takes only a client of its own build (CONTRACTS.md section 6). The bundle
# is apple/MacApp/.build/xcode/Build/Products/Release/Pitwall.app.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd -P)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
want="$(git -C "$repo" rev-parse --short=12 HEAD)"
engine="$repo/engine/target/release/pitwalld"
[ -x "$engine" ] || { echo "build-app.sh: no engine at $engine. Run deploy/deploy-host.sh first" >&2; exit 1; }
have="$("$engine" --build)"
if [ "$have" != "$want" ]; then
    echo "build-app.sh: the engine in engine/target/release is build $have, and this commit is $want. Run deploy/deploy-host.sh first" >&2
    exit 1
fi
cd "$repo/apple/MacApp"
xcodegen generate --quiet
# `clean build`: on 12 Nov an old object file of the app outlived a change
# of a type of PitwallKit, and the tests crashed. A release is built whole.
xcodebuild -project Pitwall.xcodeproj -scheme Pitwall -configuration Release -derivedDataPath .build/xcode \
    -skipPackagePluginValidation -skipMacroValidation clean build > "$repo/apple/MacApp/.build/xcode-release.log" 2>&1 \
    || { tail -20 "$repo/apple/MacApp/.build/xcode-release.log" >&2; exit 1; }
app="$repo/apple/MacApp/.build/xcode/Build/Products/Release/Pitwall.app"
inside="$("$app/Contents/Helpers/pitwalld" --build)"
[ "$inside" = "$want" ] || { echo "build-app.sh: the engine inside the bundle is build $inside, not $want" >&2; exit 1; }
echo "$app"
echo "build $inside"
