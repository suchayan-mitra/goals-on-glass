#!/bin/bash
# Installs or updates Goals on Glass on one Google TV or Android TV over Wi-Fi,
# from a Mac or Linux. It updates in place, so the cards on the TV stay. It
# never uninstalls anything. docs/getting-started.md shows the same steps by hand.
#
#   tool/install_tv.sh                      find the TV, ask, then install
#   tool/install_tv.sh 192.168.1.40:37123   use this TV
#
#   --download   install the latest release from GitHub
#   --build      build the app here first (needs Flutter)
#   --apk FILE   install this file
#   --no-open    leave the TV on whatever it is showing
#   --yes        do not ask before installing (only with an address)
set -euo pipefail

app=org.goalsonglass.app
latest=https://github.com/suchayan-mitra/goals-on-glass/releases/latest/download
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
apk='' tv='' build='' download='' open=yes sure='' mine='' temp=''

fail() {
  printf '\n%s\n' "$1" >&2
  exit 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --build) build=yes ;;
    --download) download=yes ;;
    --no-open) open='' ;;
    --yes) sure=yes ;;
    --apk)
      [[ $# -gt 1 ]] || fail '--apk needs a file.'
      apk="$2"
      shift
      ;;
    -h | --help)
      sed -n '2,/^set /{/^#/s/^# \{0,1\}//p;}' "$0"
      exit 0
      ;;
    -*) fail "Unknown option $1. Try --help." ;;
    *)
      [[ -z "$tv" ]] || fail 'Give one TV address.'
      tv="$1"
      ;;
  esac
  shift
done

# Home networks only: a private IPv4 address and a port.
valid_address() {
  local pattern='^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3}):([0-9]{1,5})$'
  [[ "$1" =~ $pattern ]] || return 1
  local a="${BASH_REMATCH[1]}" b="${BASH_REMATCH[2]}" port="${BASH_REMATCH[5]}" part
  for part in "${BASH_REMATCH[@]:1:4}"; do
    [[ "$part" == 0 || "$part" != 0* ]] || return 1
    ((part <= 255)) || return 1
  done
  ((10#$port > 0 && 10#$port <= 65535)) || return 1
  ((a == 10 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31)))
}

sha256() {
  if command -v shasum >/dev/null; then shasum -a 256 "$1"; else sha256sum "$1"; fi |
    cut -d' ' -f1
}

[[ -z "$tv" ]] || valid_address "$tv" ||
  fail 'Use the private IPv4 address and port shown on the TV, such as 192.168.1.40:37123.'
[[ -z "$sure" || -n "$tv" ]] || fail '--yes needs the address of the TV.'
[[ "$build$download" != yesyes && ( -z "$build$download" || -z "$apk" ) ]] ||
  fail 'Use only one of --download, --build and --apk.'

adb="$(command -v adb || true)"
if [[ -z "$adb" ]]; then
  for sdk in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}" "$HOME/Library/Android/sdk" "$HOME/Android/Sdk"; do
    [[ -n "$sdk" && -x "$sdk/platform-tools/adb" ]] || continue
    adb="$sdk/platform-tools/adb"
    break
  done
fi
[[ -n "$adb" ]] || fail 'Install Android SDK Platform Tools first: https://developer.android.com/tools/releases/platform-tools'

finish() {
  [[ -z "$temp" ]] || rm -rf "$temp"
  [[ -z "$mine" ]] || "$adb" disconnect "$tv" >/dev/null 2>&1 || true
}
trap finish EXIT

if [[ -n "$download" ]]; then
  temp="$(mktemp -d)"
  apk="$temp/goals-on-glass.apk"
  echo 'Downloading the latest release from GitHub.'
  for file in goals-on-glass.apk goals-on-glass.apk.sha256; do
    curl -fsSL --retry 2 -o "$temp/$file" "$latest/$file" || fail 'The download failed. Check the internet connection and try again.'
  done
  [[ "$(sha256 "$apk")" == "$(cut -d' ' -f1 "$temp/goals-on-glass.apk.sha256")" ]] || fail 'The download is damaged. Try again.'
fi

# A profile build runs as smoothly as a release and needs no signing key of
# your own.
if [[ -n "$build" ]]; then
  (cd "$root" && flutter pub get && flutter build apk --profile) </dev/null
  apk="$root/build/app/outputs/flutter-apk/app-profile.apk"
fi
if [[ -z "$apk" ]]; then
  # A downloaded APK next to this script, or else the last one built here.
  apk="$(find "$here" -maxdepth 1 -name 'goals-on-glass*.apk' | sort -V | tail -n 1)"
  [[ -n "$apk" ]] || apk="$(ls -t "$root"/build/app/outputs/flutter-apk/app-{release,profile,debug}.apk 2>/dev/null | head -n 1 || true)"
fi
[[ -n "$apk" ]] || fail 'There is no APK here. Run this again with --download, or with --build to make one.'
[[ -s "$apk" ]] || fail "Cannot read $apk."

is_ready() { [[ "$("$adb" -s "$1" get-state 2>/dev/null </dev/null || true)" == device ]]; }
on_tv() { { "$adb" -s "$tv" shell "$1" </dev/null 2>/dev/null || true; } | tr -d '\r'; }

# TVs with Wireless debugging on announce themselves on the network.
announced() {
  { "$adb" mdns services 2>/dev/null </dev/null || true; } |
    awk -v type="$1" 'index($2, type) == 1 { print $3 }' | sort -u |
    while read -r address; do
      if valid_address "$address"; then printf '%s\n' "$address"; fi
    done
}

if [[ -z "$tv" ]]; then
  cat <<'STEPS'
Goals on Glass: install on one TV over home Wi-Fi

On the TV
  1. Open Settings > System > About. Select Android TV OS build 7 times.
  2. Go back to System > Developer options > Wireless debugging. Turn it on.
STEPS
  read -r -p $'\nPress Return when it is on. ' _
  found="$(announced _adb-tls-connect._tcp)"
  if [[ -n "$found" ]]; then
    printf '\nFound on this network\n%s\n' "$found"
    first="$(head -n 1 <<<"$found")"
    read -r -p "Address of your TV, or Return for $first  " tv
    tv="${tv:-$first}"
  else
    read -r -p 'IP address & port on the Wireless debugging screen  ' tv
  fi
  valid_address "$tv" || fail 'Use the private IPv4 address and port shown on the TV.'
fi

if ! is_ready "$tv"; then
  mine=yes
  "$adb" connect "$tv" >/dev/null 2>&1 </dev/null || true
fi
if ! is_ready "$tv"; then
  [[ -z "$sure" ]] || fail 'This computer cannot connect. Pair it first: run this again without --yes.'
  printf '\nThis computer is not paired with that TV yet.\nOn the TV choose Pair device with pairing code and keep it on screen.\n'
  read -r -p 'IP address & port on that pop-up  ' pair
  valid_address "$pair" || fail 'Enter the address and port exactly as shown on the pop-up.'
  [[ "${pair%:*}" == "${tv%:*}" ]] || fail 'Those are two different TVs. Check both addresses.'
  "$adb" pair "$pair" || fail 'Pairing failed. Get a fresh code on the TV and try again.'
  "$adb" connect "$tv" >/dev/null 2>&1 </dev/null || true
  is_ready "$tv" || fail 'Still no connection. The port changes when Wireless debugging is turned off and on. Check it and try again.'
fi

name="$(on_tv 'getprop ro.product.manufacturer; getprop ro.product.model' | LC_ALL=C tr -cd '[:print:]\n' | paste -sd' ' -)"
version() { on_tv "dumpsys package $app" | awk -F= '/^ *versionName=/ && !seen++ { print $2 }'; }
fingerprint() {
  local path
  path="$(on_tv "pm path $app" | awk '/^package:/ && !seen++ { print substr($0, 9) }')"
  [[ -z "$path" ]] || on_tv "sha256sum '$path'" | cut -d' ' -f1
}
before="$(version)"
off='Turn Wireless debugging off on the TV when you have finished.'
wanted="$(sha256 "$apk")"
printf '\nTV         %s (%s)\nInstalled  %s\nNew file   %s\n' "$name" "$tv" "${before:-not installed}" "$apk"

if [[ -n "$before" && "$(fingerprint)" == "$wanted" ]]; then
  printf '\nThis TV already has exactly this file. Nothing to do.\n%s\n' "$off"
  exit 0
fi

if [[ -z "$sure" ]]; then
  read -r -p $'\nInstall on this TV? [y/N] ' answer
  case "$answer" in
    y | Y | yes | YES) ;;
    *)
      echo 'Cancelled. Nothing was changed.'
      exit 0
      ;;
  esac
fi

# -r updates in place and keeps the app's data.
if ! result="$("$adb" -s "$tv" install -r "$apk" 2>&1 </dev/null)" || [[ "$result" != *Success* ]]; then
  case "$result" in
    *UPDATE_INCOMPATIBLE*) fail 'The app on the TV was signed with a different key, so this file cannot update it. Nothing was changed. Use the same source as last time: --download, or --build on the same computer. Removing the old app would delete the cards on the TV.' ;;
    *VERSION_DOWNGRADE*) fail 'The TV has a newer version than this file. Nothing was changed.' ;;
    *INSUFFICIENT_STORAGE*) fail 'The TV is out of space. Nothing was changed.' ;;
    *NO_CERTIFICATES*) fail 'This file is not signed. Build one with --build.' ;;
    *) fail "The TV refused the file:"$'\n'"$result" ;;
  esac
fi

arrived="$(fingerprint)"
[[ -z "$arrived" || "$arrived" == "$wanted" ]] || fail 'The app on the TV is not the file that was sent. Try again.'
printf '\nInstalled version %s.\n' "$(version)"
if [[ -n "$open" ]]; then
  on_tv "am start -n $app/.MainActivity" >/dev/null
  echo 'Goals on Glass is open on the TV.'
else
  echo 'Open Goals on Glass from the apps row on the TV.'
fi
echo "$off"
