#!/usr/bin/env bash
# Local mac mini acceptance helper. Not used by GitHub Actions.
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.cargo/bin:$PATH"

cd "$(dirname "$0")/../.."

BUILD_DIR="${1:-build-ios-sim}"
SIM_NAME="${2:-}"
APP="build-ios-sim/Debug-iphonesimulator/DDNet.app"
BUNDLE_ID="org.ddnet.client"

if [ "${SKIP_BUILD:-0}" != "1" ]; then
	echo "Building iOS simulator app in ${BUILD_DIR}" >&2
	bash scripts/ios/cmake_ios.sh sim-arm64 DDNet "$BUNDLE_ID" Debug "$BUILD_DIR"
fi
if [ ! -d "$APP" ]; then
	echo "Missing ${APP}; run without SKIP_BUILD" >&2
	exit 1
fi

DEVICES_JSON="$(xcrun simctl list devices available -j)"
UDID="$(python3 -c '
import json
import sys

name = sys.argv[1]
devices = json.loads(sys.argv[2])["devices"]
all_iphones = [device for group in devices.values() for device in group if "iPhone" in device["name"]]
if name:
    matches = [device for device in all_iphones if device["name"] == name]
    if not matches:
        raise SystemExit(f"no iPhone simulator named {name}")
    print(matches[0]["udid"])
else:
    booted = [device for device in all_iphones if device.get("state") == "Booted"]
    if not booted:
        raise SystemExit("no booted iPhone simulator")
    print(booted[0]["udid"])
' "$SIM_NAME" "$DEVICES_JSON")"
echo "Using simulator ${UDID}" >&2

xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" "$APP"
: > ios-console.log
: > ios-stderr.log
xcrun simctl launch --stdout="$PWD/ios-console.log" --stderr="$PWD/ios-stderr.log" "$UDID" "$BUNDLE_ID"

for _ in $(seq 1 60); do
	if grep -q "Native lobby is visible" ios-console.log 2>/dev/null; then
		break
	fi
	sleep 2
done

if ! grep -q "Native lobby is visible" ios-console.log; then
	echo "iOS lobby did not become visible; see ios-console.log" >&2
	exit 1
fi

sleep 3
xcrun simctl io "$UDID" screenshot ios-lobby.png
xcrun simctl terminate "$UDID" "$BUNDLE_ID" || true
echo "iOS simulator acceptance finished: ios-lobby.png" >&2
