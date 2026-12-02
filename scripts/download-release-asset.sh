#!/usr/bin/env bash
set -euo pipefail

url="${1:?Usage: download-release-asset.sh URL SHA256 OUTPUT}"
checksum="${2:?Expected SHA-256 required}"
output="${3:?Output path required}"

for attempt in 1 2 3; do
  if curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
    --connect-timeout 15 --max-time 120 --output "$output" "$url?thermals_download=$(uuidgen)"; then
    printf '%s  %s\n' "$checksum" "$output" | shasum -a 256 --check
    exit 0
  fi
  printf 'Release asset download failed (attempt %s/3): %s\n' "$attempt" "$url" >&2
done
exit 1
