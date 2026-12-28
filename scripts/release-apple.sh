#!/bin/bash
# Archives the Apple apps on this Mac and sends them to TestFlight, without touching the login keychain:
# the distribution certificates go into a keychain of this run, which is removed again at the end.
#
#   scripts/release-apple.sh <build number> [ios] [mac] [tv] [vision]     all four when none is named
#   UPLOAD=false scripts/release-apple.sh 7 mac                           archive and export only
#   scripts/release-apple.sh 7 download                                   the Mac app for the downloads page:
#                                                                         Developer ID, notarized, a disk image
#
# From the environment, as in the TestFlight workflow (fastlane/SIGNING.md):
#   ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_PATH (or ASC_KEY_P8) MATCH_PASSWORD APPLE_TEAM_ID
# The build number must be higher than every build App Store Connect already has. Nothing is sent to review.
set -uo pipefail

build=${1:-}
[[ "$build" =~ ^[1-9][0-9]*$ ]] || { echo "usage: scripts/release-apple.sh <build number> [ios] [mac] [tv] [vision]" >&2; exit 2; }
shift
platforms=("$@")
[ ${#platforms[@]} -gt 0 ] || platforms=(ios mac tv vision)
for name in ASC_KEY_ID ASC_ISSUER_ID MATCH_PASSWORD; do
    [ -n "${!name:-}" ] || { echo "$name is not set" >&2; exit 2; }
done
[ -n "${ASC_KEY_PATH:-}${ASC_KEY_P8:-}" ] || { echo "ASC_KEY_PATH or ASC_KEY_P8 must be set" >&2; exit 2; }

root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/lightofhuedot-release.XXXXXX")
keychain="$work/release.keychain-db"
password=$(openssl rand -hex 24)
before=$(security list-keychains -d user | sed 's/^ *"//; s/"$//')

restore() {
    # The keychain search list as it was, and the keychain of this run gone.
    local list=()
    while IFS= read -r line; do [ -n "$line" ] && list+=("$line"); done <<< "$before"
    security list-keychains -d user -s "${list[@]}"
    security delete-keychain "$keychain" 2>/dev/null
    rm -rf "$work"
}
trap restore EXIT

security create-keychain -p "$password" "$keychain" || exit 1
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$password" "$keychain" || exit 1
list=("$keychain")
while IFS= read -r line; do [ -n "$line" ] && list+=("$line"); done <<< "$before"
security list-keychains -d user -s "${list[@]}"

export FASTLANE_SKIP_UPDATE_CHECK=1 FASTLANE_OPT_OUT_USAGE=1 FASTLANE_HIDE_CHANGELOG=1
export BUILD_NUMBER=$build MATCH_KEYCHAIN_NAME="$keychain" MATCH_KEYCHAIN_PASSWORD="$password" SIGNING_KEYCHAIN="$keychain"

cd "$root"
mkdir -p dist/logs
status=0
for platform in "${platforms[@]}"; do
    case "$platform" in
        ios|mac|tv|vision) lane="${platform}_release" ;;
        download) lane="mac_download" ;;
        *) echo "unknown platform: $platform" >&2; status=2; continue ;;
    esac
    log="dist/logs/$lane-$build.log"
    echo "$lane: running, log in $log"
    arguments=(upload:"${UPLOAD:-true}")
    [ "$lane" = mac_download ] && arguments=()
    # The form below is for the bash of macOS, which takes an empty list for an unset one.
    if bundle exec fastlane "$lane" ${arguments[@]+"${arguments[@]}"} > "$log" 2>&1; then
        echo "$lane: done"
    else
        echo "$lane: FAILED, see $log" >&2
        status=1
    fi
done
exit $status
