#!/bin/bash
# Archive Tour Guide, upload it to TestFlight, wait for Apple to process it, and submit it for review for the Friends group.
#   scripts/testflight.sh "What to Test"
# Without the text, What to Test lists the commits since the last build uploaded from here.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
asc() { python3 scripts/asc.py "$@"; }
auth=(-allowProvisioningUpdates -authenticationKeyPath "$(asc config key_path)"
  -authenticationKeyID "$(asc config key_id)" -authenticationKeyIssuerID "$(asc config issuer_id)")
build=$(asc next-build)
out=".tools/testflight/$build"
mkdir -p "$out"
git rev-parse HEAD > "$out/commit"
whats_new="${1:-}"
if [ -z "$whats_new" ]; then
  last=$(ls .tools/testflight | grep -E '^[0-9]+$' | sort -n | awk -v b="$build" '$1 < b' | while read -r n; do
    [ -f ".tools/testflight/$n/commit" ] && echo "$n"; done | tail -1 || true)
  [ -n "$last" ] && whats_new=$(git log --no-merges --format='- %s' "$(cat ".tools/testflight/$last/commit")..HEAD")
fi
xcodegen="$(command -v xcodegen || echo .tools/xcodegen/bin/xcodegen)"
"$xcodegen" --quiet --spec ios/project.yml

fail() { grep -iE "error" "$1" | sort -u | head -20 >&2 || true; echo "Failed. Full log: $1" >&2; exit 1; }

xcodebuild -project ios/TourGuide.xcodeproj -scheme TourGuide -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$out/TourGuide.xcarchive" -derivedDataPath .tools/dd-release "${auth[@]}" \
  CURRENT_PROJECT_VERSION="$build" archive > "$out/archive.log" 2>&1 || fail "$out/archive.log"
echo "Archived build $build"
xcodebuild -exportArchive -archivePath "$out/TourGuide.xcarchive" -exportOptionsPlist ios/ExportOptions.plist \
  -exportPath "$out/export" "${auth[@]}" > "$out/upload.log" 2>&1 || fail "$out/upload.log"
echo "Uploaded build $build. Waiting for Apple to process it..."
asc wait "$build"
echo "Build $build is on TestFlight."
WHATS_NEW="$whats_new" asc share "$build" Friends
echo "Build $build is in the Friends group and submitted for Beta App Review."
