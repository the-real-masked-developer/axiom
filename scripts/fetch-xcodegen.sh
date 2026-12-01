#!/usr/bin/env bash
set -euo pipefail

version=2.49.0
checksum=ae5598b33a19ad1e23e775d6648f97375c3529c970905f489358a21055b65e53
archive="$RUNNER_TEMP/xcodegen.zip"
destination="$RUNNER_TEMP/axiom-xcodegen"
# Keep the release and checksum pinned; use the official asset API if the CDN fails.
if ! curl --fail --location --silent --show-error --retry 2 -o "$archive" "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip"; then
  rm -f "$archive"
  gh api -H 'Accept: application/octet-stream' repos/yonaskolb/XcodeGen/releases/assets/793459189 > "$archive"
fi
echo "$checksum  $archive" | shasum -a 256 -c -
mkdir -p "$destination"
unzip -q "$archive" -d "$destination"
generator="$(find "$destination" -type f -name xcodegen -print -quit)"
test -n "$generator"
chmod +x "$generator"
"$generator" --version
"$generator" generate --spec project.yml
