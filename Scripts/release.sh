#!/bin/bash
# Publishes the version in project.yml on GitHub. Installed Mac apps pick it up by themselves.
# Needs the release key of Scripts/create-release-key.sh in the login keychain, and the GitHub CLI.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
fail() { echo "$1" >&2; exit 1; }

version="$(sed -n 's/^ *MARKETING_VERSION: "\(.*\)"$/\1/p' project.yml)"
protocol="$(sed -n 's/^ *public static let version = \([0-9]*\)$/\1/p' Packages/RemoteKit/Sources/RemoteKit/Messages.swift)"
[[ "$version" =~ ^$protocol\.[0-9]+\.[0-9]+$ ]] || fail "Version $version must start with the protocol version $protocol."
[ -z "$(git status --porcelain)" ] || fail "Commit your changes first."
git fetch --quiet origin main
[ "$(git rev-parse HEAD)" = "$(git rev-parse FETCH_HEAD)" ] || fail "Push this commit to main first."
if gh release view "v$version" > /dev/null 2>&1; then
    fail "v$version is already published. Increase MARKETING_VERSION in project.yml."
fi

folder="$(mktemp -d)"
trap 'rm -rf "$folder"' EXIT
key="$(security find-generic-password -s "Remote Controller release key" -w | fold -w 64)"
(umask 077 && printf -- '-----BEGIN PRIVATE KEY-----\n%s\n-----END PRIVATE KEY-----\n' "$key" > "$folder/key.pem")
cat Scripts/release-certificate.pem >> "$folder/key.pem"
[ "$(/usr/bin/openssl pkey -in "$folder/key.pem" -pubout)" = "$(/usr/bin/openssl x509 -in "$folder/key.pem" -noout -pubkey)" ] ||
    fail "The release key of this Mac does not belong to Scripts/release-certificate.pem."

xcodebuild build -quiet -project "RemoteController.xcodeproj" -scheme RemoteControllerHost -configuration Release \
    -derivedDataPath "$folder/build" -destination "generic/platform=macOS" \
    "CURRENT_PROJECT_VERSION=$(git rev-list --count HEAD)"
app="$folder/build/Build/Products/Release/Remote Controller Host.app"
[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" = "$version" ] ||
    fail "Run xcodegen generate and commit the project."

Scripts/package-release.sh "$folder/key.pem" "$app" "$folder"
gh release create "v$version" "$folder/RemoteControllerHost.zip" "$folder/RemoteControllerHost.zip.sig" \
    --target "$(git rev-parse HEAD)" --title "$version" --generate-notes
