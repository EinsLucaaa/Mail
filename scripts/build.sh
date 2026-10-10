#!/bin/bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"
mkdir -p dist
xcodebuild -project Mail.xcodeproj -scheme Mail -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PROJECT_ROOT/DerivedData" \
  -clonedSourcePackagesDirPath "$PROJECT_ROOT/.build/xcode-packages" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= \
  build
APP_SOURCE="$PROJECT_ROOT/DerivedData/Build/Products/Release/Mail.app"
test -x "$APP_SOURCE/Contents/MacOS/Mail"
ditto "$APP_SOURCE" "$PROJECT_ROOT/dist/Mail.app"
# Ad-hoc signing does not use an Apple account or any development certificate.
if [[ "${ADHOC_SIGN:-1}" == "1" ]]; then
  codesign --force --deep --sign - --options runtime --entitlements Resources/Mail.entitlements "$PROJECT_ROOT/dist/Mail.app"
  codesign --verify --deep --strict "$PROJECT_ROOT/dist/Mail.app"
fi
printf '\nApplication built: %s\nLaunch with: open "%s"\n' "$PROJECT_ROOT/dist/Mail.app" "$PROJECT_ROOT/dist/Mail.app"
