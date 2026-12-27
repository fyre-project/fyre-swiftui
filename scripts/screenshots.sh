#!/usr/bin/env bash
# Takes the pictures of the README again. They show the page in Example/FyreShowcase/Resources/garden.vml, as the showcase app draws it.
#
#   ./scripts/screenshots.sh                 Build the app, and take all pictures
#   ./scripts/screenshots.sh build           Only build the app for all simulators
#   ./scripts/screenshots.sh take iphone     Take the pictures of one device: iphone, ipad, tv, watch, vision or mac
#
# Every device is a simulator of its own, "Fyre pictures …", without a window. The script makes it if it is not there. The one of the Mac is a window of the
# tests, which nobody sees.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

PAGE=garden
DERIVED_DATA="${DERIVED_DATA:-.build/pictures}"
PRODUCTS="$DERIVED_DATA/Build/Products"
# How long an app may need until everything has loaded. The simulator of an Apple Vision Pro is slow.
SECONDS_TO_LOAD="${SECONDS_TO_LOAD:-10}"

build() {
  local system scheme
  for system in iOS tvOS visionOS watchOS; do
    scheme=FyreShowcase
    [[ "$system" != watchOS ]] || scheme=FyreShowcaseWatch
    xcodebuild -quiet -project Example/FyreShowcase/FyreShowcase.xcodeproj -scheme "$scheme" -configuration Release \
      -destination "generic/platform=$system Simulator" -derivedDataPath "$DERIVED_DATA" ARCHS="$(uname -m)" build
  done
}

# Prints the simulator with this name, and makes it first if there is none.
simulator() {
  local name="$1" type="$2" system="$3" udid runtime
  udid="$(xcrun simctl list devices available | sed -n "s/^ *$name (\([0-9A-F-]*\)).*/\1/p" | head -1)"
  if [[ -z "$udid" ]]; then
    runtime="$(xcrun simctl list runtimes available | sed -n "s/^$system .* - \(com.apple.*\)$/\1/p" | tail -1)"
    udid="$(xcrun simctl create "$name" "$type" "$runtime")"
  fi
  echo "$udid"
}

# Saves the picture $1 as docs/images/$2.jpg, not wider or higher than $3 pixels.
save() {
  mkdir -p docs/images
  sips -s format jpeg -s formatOptions 82 -Z "$3" "$1" --out "docs/images/$2.jpg" > /dev/null
}

# Prints the time zone in which it is 9:41 in the minute $1, counted from 1970.
nine_forty_one() {
  local offset=$((9 * 60 + 41 - $1 % 1440)) sign=+
  ((offset > -720)) || offset=$((offset + 1440))
  ((offset <= 720)) || offset=$((offset - 1440))
  ((offset >= 0)) || { sign=-; offset=$((-offset)); }
  printf 'GMT%s%02d%02d' "$sign" $((offset / 60)) $((offset % 60))
}

take() {
  local device="$1" udid app looks=(light) size=1200 seconds="$SECONDS_TO_LOAD" minute=0 look picture bundle=dev.fyre.showcase
  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  case "$device" in
    iphone) udid="$(simulator "Fyre pictures iPhone" "iPhone 18 Pro" iOS)" app="$PRODUCTS/Release-iphonesimulator/FyreShowcase.app" looks=(light dark) ;;
    ipad) udid="$(simulator "Fyre pictures iPad" "iPad Pro 11-inch (M5)" iOS)" app="$PRODUCTS/Release-iphonesimulator/FyreShowcase.app" ;;
    tv) udid="$(simulator "Fyre pictures TV" "Apple TV 4K (4th generation)" tvOS)" app="$PRODUCTS/Release-appletvsimulator/FyreShowcase.app" ;;
    vision) udid="$(simulator "Fyre pictures Vision" "Apple Vision Pro" visionOS)" app="$PRODUCTS/Release-xrsimulator/FyreShowcase.app" seconds=$((SECONDS_TO_LOAD * 3)) ;;
    watch) udid="$(simulator "Fyre pictures Watch" "Apple Watch Series 12 (46mm)" watchOS)" app="$PRODUCTS/Release-watchsimulator/FyreShowcaseWatch.app" size=500 bundle=dev.fyre.showcase.watch ;;
    mac)
      FYRE_PICTURES="$work" swift test --filter PictureTests
      save "$work/$PAGE.png" "$PAGE-mac" "$size"
      return ;;
    *) echo "There is no device '$device'." >&2; exit 1 ;;
  esac
  picture="$work/picture.png"
  # An Apple Watch has no status bar that simctl knows. So its simulator starts in a time zone in which it is 9:41 soon, and the picture waits for that.
  if [[ "$device" == watch ]]; then
    minute=$(($(date +%s) / 60 + 4))
    SIMCTL_CHILD_TZ="$(nine_forty_one "$minute")" xcrun simctl boot "$udid"
  fi
  xcrun simctl bootstatus "$udid" -b > /dev/null
  trap 'rm -rf "$work"; xcrun simctl shutdown "'"$udid"'" 2> /dev/null || true' EXIT
  # Not every system has a status bar, or a dark mode that can be chosen.
  xcrun simctl status_bar "$udid" override --time 9:41 --batteryState discharging --batteryLevel 100 --wifiBars 3 --cellularBars 4 2> /dev/null || true
  xcrun simctl install "$udid" "$app"
  for look in "${looks[@]}"; do
    xcrun simctl ui "$udid" appearance "$look" 2> /dev/null || true
    xcrun simctl launch --terminate-running-process "$udid" "$bundle" --picture > /dev/null
    sleep "$seconds"
    while (($(date +%s) / 60 < minute)); do sleep 1; done
    xcrun simctl io "$udid" screenshot "$picture" 2> /dev/null
    save "$picture" "$PAGE-$device$([[ "$look" != dark ]] || echo -dark)" "$size"
  done
}

case "${1:-all}" in
  build) build ;;
  take) take "$2" ;;
  all)
    build
    for device in iphone ipad tv watch vision mac; do "$0" take "$device"; done ;;
  *) sed -n '2,9p' "$0"; exit 1 ;;
esac
