#!/bin/bash
# Installs the newest release of the Mac app in /Applications and opens it. Later releases install themselves.
set -euo pipefail
cd "$(dirname "$0")"

name="Remote Controller Host"
id="com.junhuikim.remotecontroller.host"
app="/Applications/$name.app"
url="https://github.com/hihiboss/remote-controller/releases/latest/download/RemoteControllerHost.zip"
fail() { echo "$1" >&2; exit 1; }
version() { plutil -extract CFBundleShortVersionString raw "$1/Contents/Info.plist"; }

folder="$(mktemp -d)"
new="$folder/$name.app"
previous="$folder/previous.app"
succeeded=no
cleanup() {
    if [ "$succeeded" = no ] && [ -d "$previous" ]; then
        echo "The previous version is in $previous." >&2
    else
        rm -rf "$folder"
    fi
}
trap cleanup EXIT
curl --fail --silent --show-error --location --proto '=https' "$url" -o "$folder/app.zip" "$url.sig" -o "$folder/app.zip.sig"
/usr/bin/openssl x509 -in release-certificate.pem -noout -pubkey > "$folder/key.pub"
/usr/bin/openssl dgst -sha256 -verify "$folder/key.pub" -signature "$folder/app.zip.sig" "$folder/app.zip"
ditto -xk "$folder/app.zip" "$folder"
[ "$(plutil -extract CFBundleIdentifier raw "$new/Contents/Info.plist")" = "$id" ] || fail "The release contains another app."

if [ -d "$app" ]; then
    newest="$(printf '%s\n' "$(version "$app")" "$(version "$new")" | sort -V | tail -1)"
    [ "$newest" = "$(version "$new")" ] || fail "The installed version $(version "$app") is newer than the release."
    # macOS ties permissions to the signature. Entries of an app with another one would look allowed without any effect.
    if [ "$(codesign -d -r- "$app" 2> /dev/null)" != "$(codesign -d -r- "$new" 2> /dev/null)" ]; then
        tccutil reset ScreenCapture "$id"
        tccutil reset Accessibility "$id"
    fi
    pkill -f "$app/" || true
    while pgrep -f "$app/" > /dev/null; do sleep 0.2; done
    mv "$app" "$previous"
fi
if mv "$new" "$app" && open "$app" && sleep 5 && pgrep -f "$app/" > /dev/null; then
    succeeded=yes
    echo "Installed $(version "$app") and opened $app"
else
    echo "The new version does not start." >&2
    rm -rf "$app"
    [ -d "$previous" ] || exit 1
    mv "$previous" "$app"
    open "$app"
    fail "The previous version is back in /Applications."
fi
