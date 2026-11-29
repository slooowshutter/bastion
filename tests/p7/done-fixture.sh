#!/usr/bin/env bash
# The tests in the Simulator that need no host: the screens in fixture mode
# (A718SimTests/test_a718_simFixture…), NavigationUITests, and the hosted
# tests of the real Keychain (BastionPhoneSimTests, DeviceKeysSimTests).
#   tests/p7/done-fixture.sh
# Ends with one line: "done-fixture: passed" or "done-fixture: failed (...)".
source "$(dirname "$0")/lib.sh"

p7_device
p7_build
p7_fresh_install
for test in a718_simFixtureChat a718_simKeyboardKeepsNewestInView a718_simFixtureTerminal; do
    p7_ui "$test"
done
for target in BastionPhoneUITests/NavigationUITests BastionPhoneSimTests; do
    say "tests $target"
    log="$P7_WORK/$(echo "$target" | tr / .).log"
    (cd "$P7_PHONE" && exec xcodebuild test-without-building -project BastionPhone.xcodeproj -scheme BastionPhone \
        -destination "platform=iOS Simulator,id=$P7_UDID" -derivedDataPath "$P7_DERIVED" -only-testing:"$target") >"$log" 2>&1 &
    pid=$!
    P7_PIDS+=("$pid")
    wait "$pid" || fail "$target (see $log)"
    grep -q "Executed [1-9][0-9]* tests\?, with 0 failures" "$log" || fail "$target ran no test or failed (see $log)"
done
