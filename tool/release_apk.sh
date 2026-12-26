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

out="$PWD/build/release"
rm -rf "$out"
mkdir -p "$out"

# The app keeps the path of the folder it was built in. Build a clean copy in a
# folder that names nobody.
copy="$(mktemp -d /tmp/goals-on-glass.XXXXXX)"
trap 'rm -rf "$copy"' EXIT
git clone --quiet . "$copy/source"
(
  cd "$copy/source"
  flutter pub get --enforce-lockfile
  flutter build apk --release --no-pub
  cp build/app/outputs/flutter-apk/app-release.apk "$out/goals-on-glass.apk"
)
if unzip -p "$out/goals-on-glass.apk" | LC_ALL=C grep -aF "$HOME" > /dev/null; then
  rm -f "$out/goals-on-glass.apk"
  fail "This APK carries the path of your home folder."
fi
signer="$("$apksigner" verify --print-certs "$out/goals-on-glass.apk")"
[[ "$signer" != *'Android Debug'* ]] || fail 'This APK carries a debug key.'
(cd "$out" && shasum -a 256 goals-on-glass.apk > goals-on-glass.apk.sha256)
printf '\n%s\n%s\n' "$signer" "$(cat "$out/goals-on-glass.apk.sha256")"
echo "Test $out/goals-on-glass.apk on a TV and a phone, then attach both files to the release."
