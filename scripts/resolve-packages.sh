#!/usr/bin/env bash
set -euo pipefail

derived="${1:?Usage: resolve-packages.sh DERIVED_DATA [PACKAGE_CACHE]}"
cache="${2:-$HOME/Library/Caches/org.swift.swiftpm}"
log="$(mktemp)"
archive=
trap 'rm -f "$log"; if [[ -n "$archive" ]]; then rm -f "$archive"; fi' EXIT

resolve() {
  xcodebuild -resolvePackageDependencies -project Thermals.xcodeproj -scheme Thermals \
    -derivedDataPath "$derived" -packageCachePath "$cache"
}

if resolve >"$log" 2>&1; then
  cat "$log"
  exit 0
else
  status=$?
fi
cat "$log" >&2

asset=Sparkle-for-Swift-Package-Manager.zip
grep -Fq "$asset' which is required by binary target 'Sparkle': badResponseStatusCode(618)" "$log" || exit "$status"

manifest="$derived/SourcePackages/checkouts/Sparkle/Package.swift"
[[ -f "$manifest" ]] || exit "$status"
version="$(sed -En 's/^let tag = "([0-9]+\.[0-9]+\.[0-9]+)"$/\1/p' "$manifest")"
checksum="$(sed -En 's/^let checksum = "([0-9a-f]{64})"$/\1/p' "$manifest")"
pinned="$(sed -En 's/^ +exactVersion: "?([0-9]+\.[0-9]+\.[0-9]+)"?$/\1/p' project.yml)"
if [[ -z "$version" || "$version" != "$pinned" || ! "$checksum" =~ ^[0-9a-f]{64}$ ]]; then
  echo 'Could not verify the exact Sparkle version and archive checksum' >&2
  exit "$status"
fi

url="https://github.com/sparkle-project/Sparkle/releases/download/$version/$asset"
grep -Fq "$url" "$log" || exit "$status"

echo "Retrying Sparkle $version with a fresh GitHub release redirect"
mkdir -p "$cache/artifacts"
archive="$(mktemp "$cache/artifacts/.thermals-sparkle.XXXXXX")"
bash "$(dirname "$0")/download-release-asset.sh" "$url" "$checksum" "$archive"
# SwiftPM indexes verified binary archives by the C99 identifier for the manifest URL.
cache_key="$(printf '%s' "$url" | LC_ALL=C tr -c 'a-zA-Z0-9_' '_')"
mv -f "$archive" "$cache/artifacts/$cache_key"
resolve
