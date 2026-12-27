#!/bin/bash
# Installs the newest release of the Mac app in /Applications and opens it. Later releases install themselves.
set -euo pipefail
cd "$(dirname "$0")"

name="Remote Controller Host"
app="/Applications/$name.app"
url="https://github.com/hihiboss/remote-controller/releases/latest/download/RemoteControllerHost.zip"

folder="$(mktemp -d)"
trap 'rm -rf "$folder"' EXIT
curl --fail --silent --show-error --location --proto '=https' "$url" -o "$folder/app.zip" "$url.sig" -o "$folder/app.zip.sig"
/usr/bin/openssl x509 -in release-certificate.pem -noout -pubkey > "$folder/key.pub"
/usr/bin/openssl dgst -sha256 -verify "$folder/key.pub" -signature "$folder/app.zip.sig" "$folder/app.zip"
ditto -xk "$folder/app.zip" "$folder"

if [ -d "$app" ]; then
    # macOS ties permissions to the signature. Entries of an app with another one would look allowed without any effect.
    if [ "$(codesign -d -r- "$app" 2> /dev/null)" != "$(codesign -d -r- "$folder/$name.app" 2> /dev/null)" ]; then
        tccutil reset ScreenCapture com.junhuikim.remotecontroller.host
        tccutil reset Accessibility com.junhuikim.remotecontroller.host
    fi
    pkill -f "$app/" || true
    while pgrep -f "$app/" > /dev/null; do sleep 0.2; done
    rm -rf "$app"
fi
ditto "$folder/$name.app" "$app"
open "$app"
echo "Installed and opened $app"
