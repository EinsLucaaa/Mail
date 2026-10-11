#!/bin/bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"
BUILD_KIND="${1:-simulator}"
CONFIGURED_CLIENT_ID="$(sed -n 's/^GOOGLE_IOS_CLIENT_ID = //p' Mobile/GoogleOAuth.xcconfig)"
CLIENT_ID="${GOOGLE_IOS_CLIENT_ID:-$CONFIGURED_CLIENT_ID}"
REVERSED_ID="com.googleusercontent.apps.configure-before-device-sign-in"
if [[ -n "$CLIENT_ID" ]]; then
  [[ "$CLIENT_ID" == *.apps.googleusercontent.com ]] || { echo 'GOOGLE_IOS_CLIENT_ID must be a Google iOS OAuth client ID.' >&2; exit 1; }
  REVERSED_ID="com.googleusercontent.apps.${CLIENT_ID%.apps.googleusercontent.com}"
fi
BUNDLE_ID="${IOS_BUNDLE_ID:-dev.lucaaa.mail}"
ARGS=("PRODUCT_BUNDLE_IDENTIFIER=$BUNDLE_ID" -project Mail.xcodeproj -scheme MailMobile -configuration Release -derivedDataPath DerivedDataMobile -clonedSourcePackagesDirPath .build/xcode-packages "GOOGLE_IOS_CLIENT_ID=$CLIENT_ID" "GOOGLE_REVERSED_CLIENT_ID=$REVERSED_ID")
case "$BUILD_KIND" in
  simulator)
    xcodebuild "${ARGS[@]}" -destination 'generic/platform=iOS Simulator' ARCHS=arm64 CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build
    SOURCE_APP="$PROJECT_ROOT/DerivedDataMobile/Build/Products/Release-iphonesimulator/Mail.app"
    OUTPUT="$PROJECT_ROOT/dist/iOSSimulator/Mail.app"
    ;;
  device)
    : "${APPLE_TEAM_ID:?Set APPLE_TEAM_ID to your free Personal Team ID from Xcode.}"
    DEVICE_DESTINATION='generic/platform=iOS'
    if [[ -n "${IOS_DEVICE_ID:-}" ]]; then DEVICE_DESTINATION="platform=iOS,id=$IOS_DEVICE_ID"; fi
    xcodebuild "${ARGS[@]}" -destination "$DEVICE_DESTINATION" -allowProvisioningUpdates -allowProvisioningDeviceRegistration CODE_SIGN_IDENTITY="Apple Development" "DEVELOPMENT_TEAM=$APPLE_TEAM_ID" "PRODUCT_BUNDLE_IDENTIFIER=${IOS_BUNDLE_ID:-dev.lucaaa.mail}" build
    SOURCE_APP="$PROJECT_ROOT/DerivedDataMobile/Build/Products/Release-iphoneos/Mail.app"
    OUTPUT="$PROJECT_ROOT/dist/iOSDevice/Mail.app"
    ;;
  unsigned-device)
    xcodebuild "${ARGS[@]}" -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
    SOURCE_APP="$PROJECT_ROOT/DerivedDataMobile/Build/Products/Release-iphoneos/Mail.app"
    OUTPUT="$PROJECT_ROOT/dist/iOSUnsigned/Mail.app"
    ;;
  *) echo 'Usage: scripts/build-ios.sh [simulator|device|unsigned-device]' >&2; exit 1 ;;
esac
mkdir -p "$(dirname "$OUTPUT")"
ditto "$SOURCE_APP" "$OUTPUT"
printf '\nApplication built: %s\n' "$OUTPUT"
if [[ "$BUILD_KIND" == simulator ]]; then
  printf 'Install on a booted simulator: xcrun simctl install booted "%s"\n' "$OUTPUT"
elif [[ "$BUILD_KIND" == unsigned-device ]]; then
  echo 'Unsigned device builds verify compilation only; they cannot be installed on an iPhone or iPad.'
else
  printf 'Install on your connected device: xcrun devicectl device install app --device <device-id> "%s"\n' "$OUTPUT"
fi
