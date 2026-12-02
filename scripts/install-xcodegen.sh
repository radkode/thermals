#!/usr/bin/env bash
set -euo pipefail

temp="${RUNNER_TEMP:?RUNNER_TEMP required}"
path_file="${GITHUB_PATH:?GITHUB_PATH required}"
archive="$(mktemp "$temp/thermals-xcodegen.XXXXXX")"
trap 'rm -f "$archive"' EXIT

bash "$(dirname "$0")/download-release-asset.sh" \
  https://github.com/yonaskolb/XcodeGen/releases/download/2.46.0/xcodegen.zip \
  4d9e34b62172d645eed6457cac13fc222569974098ef4ee9c3368bedf0196806 "$archive"
ditto -x -k "$archive" "$temp"
printf '%s\n' "$temp/xcodegen/bin" >> "$path_file"
