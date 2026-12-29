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

DERIVED="${DERIVED_DATA_PATH:-build-device-smoke}"

CHOMA_INC="$ROOT/ThreeOneOSFive/XPF/external/ChOma/include"
if [[ -f "$CHOMA_INC/choma" && ! -d "$CHOMA_INC/choma" ]]; then
  rm -f "$CHOMA_INC/choma"
fi
if [[ ! -e "$CHOMA_INC/choma" ]]; then
  ln -sf ../src "$CHOMA_INC/choma"
fi

echo "==> Restore pinned AirLift native library"
python3 scripts/fetch_airlift.py

# Terminus uses device-only Mach layouts; gate CI on iphoneos (same as shipped IPA).
echo "==> Build 3105 for iphoneos (unsigned device smoke)"
xcodebuild \
  -project ThreeOneOSFive.xcodeproj \
  -scheme "3105" \
  -configuration Debug \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$DERIVED" \
  ARCHS=arm64 \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

APP_PATH="$(find "$DERIVED/Build/Products" -maxdepth 2 -name '3105.app' -type d | head -n 1)"
if [[ -z "$APP_PATH" || ! -d "$APP_PATH" ]]; then
  echo "iphoneos .app not found under $DERIVED"
  find "$DERIVED" -maxdepth 5 -name '*.app' || true
  exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_PATH/Info.plist")"
BUILD_NUM="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP_PATH/Info.plist")"
echo "Built app version: $VERSION ($BUILD_NUM) — device smoke OK"

# Optional UI sim launch (skipped by default; Terminus does not target iphonesimulator).
if [[ "${RUN_SIM_UI:-0}" == "1" ]]; then
  SIM_NAME="${SIMULATOR_NAME:-iPhone 16}"
  echo "==> RUN_SIM_UI=1: simulator UI launch (separate sim build not run here)"
  echo "Use Xcode Simulator with --simulate-access on a sim-only scheme if needed."
fi

echo "simulator_smoke: finished successfully (iphoneos compile gate)"