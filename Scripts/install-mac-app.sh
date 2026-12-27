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
# Keeps a previous version that could not be put back.
trap '[ -d "$previous" ] && [ ! -d "$app" ] || rm -rf "$folder"' EXIT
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
if ! { mv "$new" "$app" && open "$app" && sleep 5 && pgrep -f "$app/" > /dev/null; }; then
    rm -rf "$app"
    [ -d "$previous" ] || fail "The app does not start."
    mv "$previous" "$app" || fail "The app does not start. The previous version is in $previous."
    open "$app"
    fail "The app does not start. The previous version is back."
fi
echo "Installed $(version "$app") and opened $app"
