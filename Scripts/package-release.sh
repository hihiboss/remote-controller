#!/bin/bash
# Signs a built Mac app with a release key and packs it the way HostApp/Updater.swift expects it.
# Usage: Scripts/package-release.sh <PEM file with key and certificate> <app> <output folder>
set -euo pipefail
identity="$1" app="$2" output="$3"

folder="$(mktemp -d)"
keychain="$folder/release.keychain-db"
password="$(uuidgen)"
list="$(security list-keychains -d user)"
[ -n "$list" ]
others=()
while IFS= read -r path; do others+=("$path"); done < <(sed 's/^ *"//; s/"$//' <<< "$list")
# Deleting the keychain also takes it off the search list.
trap 'security delete-keychain "$keychain" || true; rm -rf "$folder"' EXIT

security create-keychain -p "$password" "$keychain"
security unlock-keychain -p "$password" "$keychain"
/usr/bin/openssl pkcs12 -export -in "$identity" -out "$folder/release.p12" -passout "pass:$password"
security import "$folder/release.p12" -k "$keychain" -P "$password" -T /usr/bin/codesign > /dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" > /dev/null
# codesign only looks at keychains on the search list.
security list-keychains -d user -s "$keychain" "${others[@]}"
certificate="$(/usr/bin/openssl x509 -in "$identity" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')"
# The linker notes the folders of the build for debuggers, and with them the name of the user.
strip -S -no_code_signature_warning "$app/Contents/MacOS/"*
codesign --force --options runtime --timestamp=none --sign "$certificate" "$app"
# Only the identifier of the app may contain the name, after a dot.
# grep ends with 1 if it could read everything and found nothing.
result=0
LC_ALL=C grep -rqaE "/Users/|/var/folders/|(^|[^.])$(id -un)" "$app" || result=$?
if [ "$result" != 1 ]; then
    echo "The app contains the name of this user or folders of this Mac." >&2
    exit 1
fi

archive="$output/RemoteControllerHost.zip"
rm -f "$archive" "$archive.sig"
ditto -c -k --norsrc --keepParent "$app" "$archive"
/usr/bin/openssl dgst -sha256 -sign "$identity" -out "$archive.sig" "$archive"
