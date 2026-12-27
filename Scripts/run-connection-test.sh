#!/bin/bash
# Connects the iPhone app in a simulator to the Mac app running on this Mac.
# Usage: Scripts/run-connection-test.sh [simulator name]
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

key_file="$HOME/Library/Application Support/Remote Controller Host/pairing-key"
address="$(ifconfig | awk '/inet 100\./ { print $2; exit }')"
[ -f "$key_file" ] || { echo "Open Remote Controller Host first." >&2; exit 1; }
[ -n "$address" ] || { echo "Tailscale is not connected." >&2; exit 1; }

key="$(base64 < "$key_file" | tr '+/' '-_' | tr -d '=\n')"
export TEST_RUNNER_PAIRING_LINK="remotecontroller://pair?name=Test%20Mac&host=$address&port=47800&key=$key"

simulator="${1:-iPhone 17 Pro}"
rm -rf "build/connection-test.xcresult" "build/screenshots"
# Start from a fresh install, so that the gesture guide appears.
xcrun simctl bootstatus "$simulator" -b > /dev/null
xcrun simctl uninstall "$simulator" com.junhuikim.remotecontroller
status=0
xcodebuild test -quiet -project "RemoteController.xcodeproj" -scheme RemoteController \
    -derivedDataPath build -destination "platform=iOS Simulator,name=$simulator" \
    -only-testing:RemoteControllerUITests/ConnectionTests \
    -resultBundlePath "build/connection-test.xcresult" || status=$?
xcrun xcresulttool export attachments --path "build/connection-test.xcresult" --output-path "build/screenshots"
exit "$status"
