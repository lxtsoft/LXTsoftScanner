#!/usr/bin/env bash
set -euo pipefail

APP_PATH="${1:?Usage: make_unsigned_ipa.sh <path-to-app> [output-ipa]}"
OUTPUT="${2:-LXTsoftScanner-unsigned.ipa}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/Payload"
cp -R "$APP_PATH" "$WORK/Payload/"
(cd "$WORK" && /usr/bin/zip -qry "$OLDPWD/$OUTPUT" Payload)
echo "Created $OUTPUT"
