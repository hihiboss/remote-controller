#!/bin/bash
# Builds the iPhone app, installs it on the connected iPhone and opens it.
# Needs an Apple ID in Xcode (Settings > Accounts) and an iPhone with Developer Mode turned on.
# Usage: Scripts/install-iphone-app.sh [device identifier]
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

teams="$(defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2> /dev/null || true)"
team="${DEVELOPMENT_TEAM:-$(awk '$1 == "teamID" { gsub(/[";]/, "", $3); print $3; exit }' <<< "$teams")}"
if [ -z "$team" ]; then
    echo "No Apple ID found. Sign in under Xcode > Settings > Accounts." >&2
    exit 1
fi

list="$(mktemp)"
trap 'rm -f "$list"' EXIT
xcrun devicectl list devices --json-output "$list" > /dev/null
device="${1:-$(/usr/bin/python3 - "$list" << 'EOF'
import json, sys
for device in json.load(open(sys.argv[1]))["result"]["devices"]:
    hardware = device.get("hardwareProperties", {})
    if hardware.get("deviceType") == "iPhone" and hardware.get("reality") == "physical":
        print(hardware["udid"])
        break
EOF
)}"
if [ -z "$device" ]; then
    echo "No iPhone found. Connect it with a cable, unlock it and tap Trust." >&2
    exit 1
fi

[ -d "RemoteController.xcodeproj" ] || xcodegen generate
xcodebuild build -quiet -project "RemoteController.xcodeproj" -scheme RemoteController \
    -configuration Release -derivedDataPath build -destination "id=$device" \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration "DEVELOPMENT_TEAM=$team"
xcrun devicectl device install app --device "$device" "build/Build/Products/Release-iphoneos/RemoteController.app"
echo "Installed on the iPhone."
xcrun devicectl device process launch --device "$device" com.junhuikim.remotecontroller || {
    echo "The app could not be opened yet. On the iPhone, go to Settings > General > VPN & Device Management,"
    echo "trust your Apple ID, and open Remote Controller."
}
