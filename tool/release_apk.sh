#!/bin/bash
# Builds the public APK, the one file that runs on TVs and on Android phones,
# and checks it before anyone downloads it. docs/releasing.md has the rest.
#
#   GOALS_KEY_PROPERTIES=/private/folder/key.properties tool/release_apk.sh
#
# The signing key stays outside the project. Without the variable, the build
# reads android/key.properties, which Git ignores.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() {
  printf '\n%s\n' "$1" >&2
  exit 1
}

keys="${GOALS_KEY_PROPERTIES:-$PWD/android/key.properties}"
[[ -f "$keys" ]] || fail "No signing key at $keys. See docs/releasing.md."
export GOALS_KEY_PROPERTIES="$keys"
[[ -z "$(git status --porcelain)" ]] || fail 'Commit first, so that the APK matches a published version.'

sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
apksigner="$(find "$sdk/build-tools" -name apksigner | sort -V | tail -n 1)"
[[ -n "$apksigner" ]] || fail 'Install the Android SDK build tools first.'

flutter pub get --enforce-lockfile
flutter build apk --release --no-pub

out=build/release
rm -rf "$out"
mkdir -p "$out"
cp build/app/outputs/flutter-apk/app-release.apk "$out/goals-on-glass.apk"
signer="$("$apksigner" verify --print-certs "$out/goals-on-glass.apk")"
[[ "$signer" != *'Android Debug'* ]] || fail 'This APK carries a debug key.'
(cd "$out" && shasum -a 256 goals-on-glass.apk > goals-on-glass.apk.sha256)
printf '\n%s\n%s\n' "$signer" "$(cat "$out/goals-on-glass.apk.sha256")"
echo "Test $out/goals-on-glass.apk on a TV and a phone, then attach both files to the release."
