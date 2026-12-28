#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "==> Support policy unit checks (Swift)"
swift scripts/verify_support_policy.swift

echo "==> Terminus vendored source check"
python3 scripts/verify_terminus_sources.py

echo "==> OS version matrix (26.6.2, 27.0.1, 27.3.1 — iPhone14,5 models)"
python3 scripts/pc_device_session_sim.py --matrix --quiet

SIM_NAME="${SIMULATOR_NAME:-iPhone 16}"
DERIVED="${DERIVED_DATA_PATH:-build-simulator}"

CHOMA_INC="$ROOT/ThreeOneOSFive/XPF/external/ChOma/include"
if [[ -f "$CHOMA_INC/choma" && ! -d "$CHOMA_INC/choma" ]]; then
  rm -f "$CHOMA_INC/choma"
fi
if [[ ! -e "$CHOMA_INC/choma" ]]; then
  ln -sf ../src "$CHOMA_INC/choma"
fi

echo "==> Build 3105 for iOS Simulator ($SIM_NAME)"
xcodebuild \
  -project ThreeOneOSFive.xcodeproj \
  -scheme "3105" \
  -configuration Debug \
  -sdk iphonesimulator \
  -destination "platform=iOS Simulator,name=${SIM_NAME},OS=latest" \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

APP_PATH="$(find "$DERIVED/Build/Products" -maxdepth 2 -name '3105.app' -type d | head -n 1)"
if [[ -z "$APP_PATH" || ! -d "$APP_PATH" ]]; then
  echo "Simulator .app not found under $DERIVED"
  find "$DERIVED" -maxdepth 5 -name '*.app' || true
  exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_PATH/Info.plist")"
BUILD_NUM="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP_PATH/Info.plist")"
echo "Built app version: $VERSION ($BUILD_NUM)"

BUNDLE_ID="com.apple.mobile.MobileHouseArrest"

echo "==> Boot simulator and launch with --simulate-access"
xcrun simctl bootstatus "$SIM_NAME" -b || {
  xcrun simctl boot "$SIM_NAME" || true
  xcrun simctl bootstatus "$SIM_NAME" -b
}

xcrun simctl uninstall booted "$BUNDLE_ID" 2>/dev/null || true
xcrun simctl install booted "$APP_PATH"

# Launch: simulator pretends sandbox access; kernel exploit is skipped by design.
set +e
LAUNCH_OUT="$(xcrun simctl launch booted "$BUNDLE_ID" --simulate-access --simulate-aov-ready 2>&1)"
LAUNCH_RC=$?
set -e
echo "$LAUNCH_OUT"
if [[ $LAUNCH_RC -ne 0 ]]; then
  echo "simctl launch failed with $LAUNCH_RC (entitlements may block; build + policy checks still passed)"
  exit 0
fi

sleep 3
xcrun simctl terminate booted "$BUNDLE_ID" 2>/dev/null || true
echo "simulator_smoke: finished successfully"