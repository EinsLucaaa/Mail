#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
SIMULATOR_ID="${1:?Usage: scripts/test-ios.sh <simulator-UUID>}"
xcodebuild -project Mail.xcodeproj -scheme MailMobile -configuration Debug \
  -destination "platform=iOS Simulator,id=$SIMULATOR_ID" \
  -derivedDataPath DerivedDataMobile -clonedSourcePackagesDirPath .build/xcode-packages \
  ARCHS=arm64 CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= test
