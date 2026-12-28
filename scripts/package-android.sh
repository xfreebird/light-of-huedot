#!/bin/bash
# Builds the Android app for release on this machine: the bundle Google Play takes, and an APK for the
# downloads page and the GitHub release. Both come out signed with the upload key.
#
#   scripts/package-android.sh <build number>
#
# The key comes from the environment, as in the Google Play workflow (fastlane/SIGNING.md):
#   ANDROID_KEYSTORE_PATH ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD
# JAVA_HOME must be a JDK 17. Nothing is uploaded anywhere.
set -euo pipefail

build=${1:-}
[[ "$build" =~ ^[1-9][0-9]*$ ]] || { echo "usage: scripts/package-android.sh <build number>" >&2; exit 2; }
for name in ANDROID_KEYSTORE_PATH ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD; do
    [ -n "${!name:-}" ] || { echo "$name is not set: a release build has to be signed" >&2; exit 2; }
done
[ -f "$ANDROID_KEYSTORE_PATH" ] || { echo "no key store at ANDROID_KEYSTORE_PATH" >&2; exit 2; }

root=$(cd "$(dirname "$0")/.." && pwd)
out="$root/dist/android"
mkdir -p "$out"

cd "$root/android"
BUILD_NUMBER=$build ./gradlew --console=plain :app:testDebugUnitTest :app:bundleRelease :app:assembleRelease

version=$(sed -n 's/^ *versionName = "\(.*\)"$/\1/p' app/build.gradle.kts | head -1)
name="LightOfHuedot-$version-$build"
cp app/build/outputs/bundle/release/app-release.aab "$out/$name.aab"
cp app/build/outputs/apk/release/app-release.apk "$out/$name.apk"

# A release that is not signed with the upload key is of no use to anyone: say so rather than ship it.
tools=$(ls -d "${ANDROID_HOME:-$HOME/Library/Android/sdk}"/build-tools/* | sort -V | tail -1)
"$tools/apksigner" verify --print-certs "$out/$name.apk" | sed -n 's/^Signer #1 certificate SHA-256 digest: /APK signed by /p'

echo "wrote dist/android/$name.aab and dist/android/$name.apk"
