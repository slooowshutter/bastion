#!/bin/bash
# Signs the Mac app for Apple's notarization (CONTRACTS-25.md section 3). The
# release workflow and deploy/build-app.sh both use it, so a hand build and a
# release are the same app, but for the number and Apple's ticket.
#
#   apple/MacApp/sign-app.sh <Bastion.app> <identity>
#
# <identity> is a Developer ID Application: its name or its SHA-1. Each item
# is signed once, from the inside out, and never with --deep (Apple: "Don't
# pass the --deep option"). Every item gets the hardened runtime and a secure
# timestamp, which notarization wants, so this needs the network. No
# entitlement is kept from the build, so no get-task-allow can stay: the app
# gets only those of Bastion.entitlements beside this script (part 28: the
# microphone, which the hardened runtime refuses without it).
#
# <identity> "-" signs ad hoc, with no runtime and no timestamp: a build for
# this Mac alone (3.5). Library validation would refuse Sparkle.framework in
# an ad-hoc program with the runtime.
set -euo pipefail

if [ "$#" -ne 2 ]; then
    echo "usage: sign-app.sh <Bastion.app> <identity>" >&2
    exit 2
fi
app="$1"
identity="$2"
[ -d "$app/Contents/MacOS" ] || { echo "sign-app.sh: $app is not an app bundle" >&2; exit 1; }
entitlements="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/Bastion.entitlements"
[ -f "$entitlements" ] || { echo "sign-app.sh: no $entitlements" >&2; exit 1; }
sparkle="$app/Contents/Frameworks/Sparkle.framework"

# Sparkle's XPC services are for a sandboxed app. One that is not sandboxed
# "may choose to remove these services" (Sparkle, sandboxing): two items less.
rm -rf "$sparkle/Versions/B/XPCServices" "$sparkle/XPCServices"

if [ "$identity" = "-" ]; then
    sign=(codesign --force --sign -)
else
    sign=(codesign --force --options runtime --timestamp --sign "$identity")
fi
# Sparkle's three items keep the identifiers that Sparkle gave them: codesign
# keeps the one of the signature it replaces.
"${sign[@]}" --identifier com.marclamy.bastion.bastiond "$app/Contents/Helpers/bastiond"
"${sign[@]}" --identifier com.marclamy.bastion.bastion "$app/Contents/Helpers/bastion"
"${sign[@]}" "$sparkle/Versions/B/Autoupdate"
"${sign[@]}" "$sparkle/Versions/B/Updater.app"
"${sign[@]}" "$sparkle"
"${sign[@]}" --identifier com.marclamy.bastion.mac --entitlements "$entitlements" "$app"

codesign --verify --deep --strict "$app"
# The app asks for the microphone at the first tap of a chat's mic: without
# the entitlement, the hardened runtime would refuse it with no question.
if ! codesign -d --entitlements - --xml "$app" 2>/dev/null | grep -q 'com.apple.security.device.audio-input'; then
    echo "sign-app.sh: the signature of $app has no com.apple.security.device.audio-input" >&2
    exit 1
fi
[ "$identity" = "-" ] && exit 0

# Every Mach-O of the bundle carries the team of the app's signature and the
# runtime flag. A program that this script does not know would fail here,
# before Apple refuses it.
team="$(codesign -dv "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
if [ -z "$team" ] || [ "$team" = "not set" ]; then
    echo "sign-app.sh: the signature of $app has no team. Is $identity a Developer ID Application?" >&2
    exit 1
fi
bad=0
while IFS= read -r -d '' file; do
    file -b "$file" | grep -q '^Mach-O' || continue
    if ! info="$(codesign -dv --verbose=4 "$file" 2>&1)"; then
        echo "sign-app.sh: $file is not signed: $info" >&2
        bad=1
        continue
    fi
    if ! grep -qx "TeamIdentifier=$team" <<< "$info"; then
        echo "sign-app.sh: $file is not signed by the team $team" >&2
        bad=1
    fi
    if ! grep -Eq '^CodeDirectory .* flags=0x[0-9a-f]+\([^)]*runtime' <<< "$info"; then
        echo "sign-app.sh: $file has no hardened runtime" >&2
        bad=1
    fi
done < <(find "$app" -type f -print0)
exit "$bad"
