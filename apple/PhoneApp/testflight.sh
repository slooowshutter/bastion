#!/bin/bash
# Builds the iPhone app for a real phone and uploads it to App Store Connect
# ("Bastion IDE", com.marclamy.bastion). Apple processes it in 10 to 30
# minutes; then it shows in TestFlight for the internal testers.
#   apple/PhoneApp/testflight.sh
# Signing and upload need the owner's team (C92DPD8ME2): either Xcode signed
# in to his account, or an App Store Connect API key (Admin) given by
#   ASC_KEY_PATH=<AuthKey_XXXX.p8> ASC_KEY_ID=<key ID> ASC_ISSUER_ID=<issuer>
# The key file stays outside the repository. The archive is signed
# automatically. The export is signed by hand with the App Store profile
# "Bastion App Store" (installed in ~/Library/Developer/Xcode/UserData/
# Provisioning Profiles), which holds the one valid distribution certificate:
# on 21 Nov automatic signing picked a revoked one of the login keychain and
# failed with "Signing certificate is invalid".
# The build number is the time of the build, so each upload is new.
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
out=".build/testflight"
build="$(date -u +%Y%m%d%H%M)"
rm -rf "$out" && mkdir -p "$out"
auth=()
if [ -n "${ASC_KEY_PATH:-}" ]; then
    auth=(-authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
fi
xcodegen generate --quiet
echo "::step 1/2 Archive build $build"
xcodebuild -project BastionPhone.xcodeproj -scheme BastionPhone -configuration Release \
    -destination "generic/platform=iOS" -archivePath "$out/Bastion.xcarchive" \
    -derivedDataPath "$out/dd" -allowProvisioningUpdates ${auth[@]+"${auth[@]}"} \
    -skipPackagePluginValidation -skipMacroValidation \
    CURRENT_PROJECT_VERSION="$build" archive > "$out/archive.log" 2>&1 \
    || { tail -30 "$out/archive.log" >&2; exit 1; }
cat > "$out/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>C92DPD8ME2</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Apple Distribution</string>
  <key>provisioningProfiles</key><dict><key>com.marclamy.bastion</key><string>Bastion App Store</string></dict>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
echo "::step 2/2 Upload build $build"
xcodebuild -exportArchive -archivePath "$out/Bastion.xcarchive" -exportOptionsPlist "$out/export.plist" \
    -exportPath "$out/export" -allowProvisioningUpdates ${auth[@]+"${auth[@]}"} > "$out/upload.log" 2>&1 \
    || { tail -30 "$out/upload.log" >&2; exit 1; }
echo "Uploaded build $build. It shows in TestFlight when Apple has processed it."
