#!/bin/bash
# Creates the key that signs releases. Run it once on the Mac that publishes them.
# The key goes to the login keychain, where macOS asks the user before every use.
# Its certificate goes to Scripts/release-certificate.pem.
# Usage: Scripts/create-release-key.sh [file for a test key instead]
set -euo pipefail
[ $# -le 1 ] || { echo "Usage: $0 [file for a test key instead]" >&2; exit 1; }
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
    # `security -i` cuts off lines at 4096 characters.
    [ ${#key} -lt 3000 ] || { echo "The key is too long to store." >&2; exit 1; }
    # Read from standard input, the key does not appear in the list of processes.
    # With -T "", no program may read the key without asking the user.
    security -i <<< "add-generic-password -a \"$USER\" -s \"$service\" -T \"\" -w \"$key\" \"$HOME/Library/Keychains/login.keychain-db\"" > /dev/null
    cp "$folder/certificate.pem" release-certificate.pem
    echo "Created the release key. Commit Scripts/release-certificate.pem."
fi
