#!/bin/bash
# Builds the Mac app and installs it in /Applications.
# With an Apple ID in Xcode (Settings > Accounts), the app is signed with it and keeps its permissions after updates.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

name="Remote Controller Host"
teams="$(defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2> /dev/null || true)"
team="${DEVELOPMENT_TEAM:-$(awk '$1 == "teamID" { gsub(/[";]/, "", $3); print $3; exit }' <<< "$teams")}"
signing=()
if [ -n "$team" ]; then
    signing=(-allowProvisioningUpdates "DEVELOPMENT_TEAM=$team" "CODE_SIGN_IDENTITY=Apple Development")
else
    echo "No Apple ID found in Xcode. Allow the app's permissions again after this installation."
fi

[ -d "RemoteController.xcodeproj" ] || xcodegen generate
xcodebuild build -quiet -project "RemoteController.xcodeproj" -scheme RemoteControllerHost \
    -configuration Release -derivedDataPath build -destination "platform=macOS" \
    ${signing[@]+"${signing[@]}"}

pkill -f "/Applications/$name.app/" || true
rm -rf "/Applications/$name.app"
ditto "build/Build/Products/Release/$name.app" "/Applications/$name.app"
echo "Installed /Applications/$name.app"
