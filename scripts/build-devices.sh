#!/usr/bin/env bash
# Builds a release of everything for real devices, where every warning is an error, and audits the showcase app.
# The tests run in simulators, which have libraries and a processor type of their own.
#
#   ./scripts/build-devices.sh          Build for iOS, tvOS, watchOS and visionOS
#   ./scripts/build-devices.sh ios ...  Build for these platforms: ios, tvos, watchos, visionos
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

DERIVED_DATA="$PWD/.build/devices"

build() {
  local platform="$1"
  shift
  xcodebuild build -quiet -configuration Release -destination "generic/platform=$platform" \
    -derivedDataPath "$DERIVED_DATA" SWIFT_TREAT_WARNINGS_AS_ERRORS=YES CODE_SIGNING_ALLOWED=NO "$@"
}

build_all() {
  local platform="$1" sdk="$2" app="$3" module
  shift 3
  echo "=== $platform: $app"
  build "$platform" -project Example/FyreShowcase/FyreShowcase.xcodeproj -scheme "$app" "$@"
  ./scripts/audit-release.sh "$DERIVED_DATA/Build/Products/Release-$sdk/$app.app/$app"
  # The showcase app leaves out the modules that make an app ask for permission.
  for module in FyreLocation FyreMotion FyreNotifications; do
    echo "=== $platform: $module"
    build "$platform" -scheme "$module" "$@"
  done
}

[[ $# -gt 0 ]] || set -- ios tvos watchos visionos
for platform in "$@"; do
  case "$platform" in
    ios) build_all iOS iphoneos FyreShowcase ;;
    tvos) build_all tvOS appletvos FyreShowcase ;;
    # The engine has no code yet for Apple Watches before Series 9, which use arm64_32 (issue #66).
    watchos) build_all watchOS watchos FyreShowcaseWatch ARCHS=arm64 ;;
    visionos) build_all visionOS xros FyreShowcase ;;
    *)
      echo "error: there is no platform named $platform. Use ios, tvos, watchos or visionos." >&2
      exit 1
      ;;
  esac
done
