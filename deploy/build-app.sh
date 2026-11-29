#!/bin/bash
# Builds the release bundle of the Mac app with the engine programs of the
# last deploy inside, so that the app and that host are the same build.
#
#   deploy/deploy-host.sh <ssh host>     first: it builds the engine of this commit
#   deploy/build-app.sh                  then: the app, with those programs
#
# A host takes a client of another build (CONTRACTS-7.md 2.1), but an older
# host lacks the newest commands: deploy the host first. The bundle is
# apple/MacApp/.build/xcode/Build/Products/Release/Bastion.app.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd -P)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
want="$(git -C "$repo" rev-parse --short=12 HEAD)"
engine="$repo/engine/target/release/bastiond"
[ -x "$engine" ] || { echo "build-app.sh: no engine at $engine. Run deploy/deploy-host.sh first" >&2; exit 1; }
have="$("$engine" --build)"
if [ "$have" != "$want" ]; then
    echo "build-app.sh: the engine in engine/target/release is build $have, and this commit is $want. Run deploy/deploy-host.sh first" >&2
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
# of the team makes every build the same app to it (teamid:). Without one,
# the certificate of deploy/signing-keychain.sh still keeps privacy grants.
# Its helpers are signed already.
devid="$(security find-identity -v -p codesigning | awk '/"Developer ID Application: / { print $2; exit }')"
keychain="$HOME/Library/Keychains/bastion-signing.keychain-db"
if [ -n "$devid" ]; then
    codesign --force --sign "$devid" --identifier com.marclamy.bastion.mac --timestamp=none "$app"
elif [ -f "$keychain" ]; then
    security unlock-keychain -p "" "$keychain"
    codesign --force --sign "Bastion Engine Signing" --identifier com.marclamy.bastion.mac --timestamp=none "$app"
fi
inside="$("$app/Contents/Helpers/bastiond" --build)"
[ "$inside" = "$want" ] || { echo "build-app.sh: the engine inside the bundle is build $inside, not $want" >&2; exit 1; }
echo "$app"
echo "build $inside"
