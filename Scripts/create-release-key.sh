#!/bin/bash
# Creates the key that signs releases. Run it once on the Mac that publishes them.
# The key goes to the login keychain, and its certificate to Scripts/release-certificate.pem.
# Usage: Scripts/create-release-key.sh [file for a test key instead]
set -euo pipefail
cd "$(dirname "$0")"

service="Remote Controller release key"
if [ $# -eq 0 ] && security find-generic-password -s "$service" > /dev/null 2>&1; then
    echo "This Mac already has a release key. Installed apps only accept updates signed with it." >&2
    exit 1
fi

folder="$(mktemp -d)"
trap 'rm -rf "$folder"' EXIT
/usr/bin/openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 7300 -subj "/CN=Remote Controller Release" \
    -addext "basicConstraints=critical,CA:false" -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning" \
    -keyout "$folder/key.pem" -out "$folder/certificate.pem" 2> /dev/null

if [ $# -eq 1 ]; then
    (umask 077 && cat "$folder/key.pem" "$folder/certificate.pem" > "$1")
else
    key="$(grep -v -e "-----" "$folder/key.pem" | tr -d '\n')"
    # Read from standard input, the key does not appear in the list of processes.
    security -i <<< "add-generic-password -a \"$USER\" -s \"$service\" -w \"$key\"" > /dev/null 2>&1
    [ "$(security find-generic-password -s "$service" -w)" = "$key" ] || { echo "Could not store the key." >&2; exit 1; }
    cp "$folder/certificate.pem" release-certificate.pem
    echo "Created the release key. Commit Scripts/release-certificate.pem."
fi
