#!/usr/bin/env bash
# The Simulator normally gives the main thread nearly 8 MiB. Match the
# 1008 KiB usable stack in the iPhone launch crash, only for the app.
source "$(dirname "$0")/lib.sh"

p7_device
say "opening Home and restoring a chat with the iPhone stack size"
log="$P7_WORK/launch.log"
stack=$((1008 * 1024))
(cd "$P7_PHONE" && xcodegen generate --quiet && exec xcodebuild test \
    -project BastionPhone.xcodeproj -scheme BastionPhoneLaunch -configuration Release \
    -destination "platform=iOS Simulator,id=$P7_UDID" -derivedDataPath "$P7_DERIVED" \
    -skipPackagePluginValidation -skipMacroValidation -parallel-testing-enabled NO \
    'OTHER_LDFLAGS=$(inherited) $(LAUNCH_LDFLAGS_$(PRODUCT_NAME))' \
    "LAUNCH_LDFLAGS_Bastion=-Wl,-stack_size,$(printf '0x%x' "$stack")" \
    -only-testing:BastionPhoneUITests/A3700OpeningTests) >"$log" 2>&1 &
pid=$!
P7_PIDS+=("$pid")
wait "$pid" || fail "xcodebuild test (see $log)"
app="$P7_DERIVED/Build/Products/Release-iphonesimulator/Bastion.app/Bastion"
xcrun otool -l "$app" | grep -q "stacksize $stack$" || fail "unexpected stack size in $app"
grep -Eq "Executed [1-9][0-9]* tests?, with 0 failures" "$log" || fail "no opening test passed (see $log)"
