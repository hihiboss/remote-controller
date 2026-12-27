#!/bin/bash
# Lets a throwaway copy of the Mac app update itself from local files instead of GitHub.
# The copy has its own identifier and does not share the screen. Its window opens for a moment.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

id="com.junhuikim.remotecontroller.host.updatetest"
app="/Applications/Remote Controller Update Test.app"
folder="$(mktemp -d)"
running() { pgrep -f "$app/" || true; }
stop() { pkill -f "$app/" || true; while [ -n "$(running)" ]; do sleep 0.2; done; }
trap 'stop; defaults delete "$id"; rm -rf "$app" "$folder"' EXIT

# DEBUG lets the app read its release feed from the settings.
xcodebuild build -quiet -project "RemoteController.xcodeproj" -scheme RemoteControllerHost -configuration Release \
    -derivedDataPath build/update-test -destination "generic/platform=macOS" \
    "PRODUCT_BUNDLE_IDENTIFIER=$id" "SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG"
built="build/update-test/Build/Products/Release/Remote Controller Host.app"

for key in own other; do Scripts/create-release-key.sh "$folder/$key.pem"; done

# release <folder name> <version> <key>
release() {
    local new="$folder/$1/Remote Controller Host.app"
    mkdir "$folder/$1"
    ditto "$built" "$new"
    plutil -replace CFBundleShortVersionString -string "$2" "$new/Contents/Info.plist"
    if [ "$1" = broken ]; then
        echo 'int main() { return 1; }' | xcrun clang -x c - -o "$new/Contents/MacOS/Remote Controller Host"
    fi
    if [ "$1" = silent ]; then
        printf '#include <unistd.h>\nint main() { return sleep(600); }' |
            xcrun clang -x c - -o "$new/Contents/MacOS/Remote Controller Host"
    fi
    Scripts/package-release.sh "$folder/$3.pem" "$new" "$folder/$1"
}

# expect <folder name> <tag> <text in the log> <version afterwards> <restarted: yes or no>
expect() {
    local base="file://$folder/$1/RemoteControllerHost.zip" start before after version restarted=yes
    stop
    echo '{"tag_name": "'"$2"'", "assets": [
        {"name": "RemoteControllerHost.zip", "browser_download_url": "'"$base"'"},
        {"name": "RemoteControllerHost.zip.sig", "browser_download_url": "'"$base"'.sig"}]}' > "$folder/latest.json"
    start="$(date "+%Y-%m-%d %H:%M:%S")"
    open -g "$app"
    before="$(running)"
    if [ "$1" = unstable ]; then
        # Breaks down three seconds after its start, when it has already announced that it can take over.
        (for _ in $(seq 300); do
            sleep 0.1
            [ "$(running | wc -l)" -ge 2 ] || continue
            sleep 3
            kill -9 "$(running | grep -vx "$before")"
            break
        done) &
    fi
    for _ in $(seq 60); do
        sleep 1
        /usr/bin/log show --start "$start" --style compact \
            --predicate "category == 'update' AND processImagePath CONTAINS 'Update Test.app'" > "$folder/log"
        if grep -q "$3" "$folder/log"; then break; fi
    done
    sleep 2
    after="$(running)"
    [ "$before" = "$after" ] && restarted=no
    version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
    if ! grep -q "$3" "$folder/log" || [ "$version $restarted" != "$4 $5" ] || [ "$(wc -w <<< "$after")" -ne 1 ]; then
        echo "FAILED: $1 $2, version $version, processes before: $before, after: $after" >&2
        cat "$folder/log" >&2
        exit 1
    fi
    echo "ok: $1 $2"
}

release current 2.0.0 own
release newer 2.0.1 own
release foreign 2.0.2 other
release broken 2.0.3 own
release silent 2.0.4 own
release unstable 2.0.5 own
release protocol 3.0.0 own

defaults write "$id" isSharing -bool NO
defaults write "$id" releaseFeed "file://$folder/latest.json"
defaults write "$id" pairingKeyFile "$folder/pairing-key"
ditto "$folder/current/Remote Controller Host.app" "$app"

expect newer v2.0.1 "Updated to 2.0.1" 2.0.1 yes
expect foreign v2.0.2 "untrusted" 2.0.1 no
# An attacker could offer an old app with a valid signature as a new release.
expect current v2.0.9 "untrusted" 2.0.1 no
expect broken v2.0.3 "doesNotStart" 2.0.1 no
# Runs, but never tells that it can take over.
expect silent v2.0.4 "losesAbilities\|doesNotStart" 2.0.1 no
expect unstable v2.0.5 "doesNotStart" 2.0.1 no
expect protocol v3.0.0 "3.0.0 waits for the user" 2.0.1 no
echo "All update tests passed."
