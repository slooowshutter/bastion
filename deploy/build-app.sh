#!/bin/bash
# Builds the release bundle of the Mac app by hand, with the engine of this
# commit inside (CONTRACTS-25.md 3.6). It is version 0: it never updates by
# itself, and Bastion → Check for Updates… installs the newest release (1.4).
#
#   cd engine && BASTION_BUILD=$(git rev-parse --short=12 HEAD) cargo build --release -p bastion-cli
#   deploy/build-app.sh
#
# The bundle is apple/MacApp/.build/xcode/Build/Products/Release/Bastion.app.
# It is signed by apple/MacApp/sign-app.sh, as a release is, which asks Apple
# for a secure timestamp: signing needs the network.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd -P)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
want="$(git -C "$repo" rev-parse --short=12 HEAD)"
engine="$repo/engine/target/release/bastiond"
build_it="cd engine && BASTION_BUILD=$want cargo build --release -p bastion-cli"
[ -x "$engine" ] || { echo "build-app.sh: no engine at $engine. Build it: $build_it" >&2; exit 1; }
have="$("$engine" --build)"
if [ "$have" != "$want" ]; then
    echo "build-app.sh: the engine in engine/target/release is build $have, and this commit is $want. Build it: $build_it" >&2
    exit 1
fi
cd "$repo/apple/MacApp"
# A fresh checkout has no .build yet, and the log below goes into it.
mkdir -p .build
xcodegen generate --quiet
# `clean build`: on 12 Nov an old object file of the app outlived a change
# of a type of BastionKit, and the tests crashed. A release is built whole.
xcodebuild -project Bastion.xcodeproj -scheme Bastion -configuration Release -derivedDataPath .build/xcode \
    -skipPackagePluginValidation -skipMacroValidation clean build > "$repo/apple/MacApp/.build/xcode-release.log" 2>&1 \
    || { tail -20 "$repo/apple/MacApp/.build/xcode-release.log" >&2; exit 1; }
app="$repo/apple/MacApp/.build/xcode/Build/Products/Release/Bastion.app"
# The Keychain knows an app with no team by its exact build (partition
# cdhash:), so each update asked again for the host tokens. A Developer ID
# of the team makes every build the same app to it (teamid:).
devid="$(security find-identity -v -p codesigning | awk '/"Developer ID Application: / { print $2; exit }')"
if [ -n "$devid" ]; then
    "$repo/apple/MacApp/sign-app.sh" "$app" "$devid"
else
    echo "build-app.sh: this Mac has no Developer ID Application, so the app is signed ad hoc, with no hardened runtime: a build for this Mac alone" >&2
    "$repo/apple/MacApp/sign-app.sh" "$app" -
fi
inside="$("$app/Contents/Helpers/bastiond" --build)"
[ "$inside" = "$want" ] || { echo "build-app.sh: the engine inside the bundle is build $inside, not $want" >&2; exit 1; }
echo "$app"
echo "build $inside"
