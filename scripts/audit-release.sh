#!/usr/bin/env bash
# The four checks of client-spec 11.4 that a release has to pass, and one of our own:
#   1. The code compiles without a warning.
#   2. SwiftLint has nothing to report.
#   3. A release build holds no code that belongs in debug builds only.
#   4. A release build links none of the frameworks that make an app ask for permission (client-spec 8.4).
#   5. A release build holds nothing of FyreTestSupport, which is only for tests.
#
#   ./scripts/audit-release.sh            Check the package and the starter app on macOS
#   ./scripts/audit-release.sh BINARY...  Run checks 3 to 5 on these binaries
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

# Names that only exist between `#if DEBUG` and `#endif`.
DEBUG_ONLY=(
  FyreDiagnosticsOverlay
  FyreNodeHighlightOverlay
  devToolsOptions
  activeDevToolsInfo
  consoleDiagnostics
  highlightedNodeID
  setHighlightedNode
)

# Names in FyreTestSupport.
TEST_ONLY=(
  HostedWindow
  OneAtATimeTrait
  BackgroundApp
)

# An app that needs one of these adds FyreLocation, FyreMotion or FyreNotifications, or links it itself.
# PhotosUI is not one of them: its photo picker runs outside of the app and needs no permission.
PRIVACY_FRAMEWORKS="CoreLocation|CoreMotion|UserNotifications|Contacts|Photos"

# They are no part of SwiftUI. An app that needs one adds a library for it.
ADD_ON_FRAMEWORKS="Charts|MapKit|StoreKit|WebKit"

# AVFoundation plays the videos of `<VideoPlayer>`, and that needs no permission. The camera and the microphone do.
PRIVACY_CLASSES="AVCaptureDevice|AVCaptureDeviceInput|AVCaptureSession|AVAudioRecorder"

work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

fail() {
  echo "error: $*" >&2
  exit 1
}

# Writes every name in binary $1 to file $2: all symbols, private ones too, and the names of types,
# which stay when the symbols are stripped. Swift shortens a symbol's name when a word in it repeats,
# so a search through the symbols as they are would miss some.
list_names() {
  nm "$1" | xcrun swift-demangle > "$2"
  strings -a "$1" >> "$2"
}

audit() {
  local binary="$1" name linked
  list_names "$binary" "$work_dir/names"
  for name in "${DEBUG_ONLY[@]}"; do
    ! grep -q "$name" "$work_dir/names" || fail "$binary holds the debug-only $name"
  done
  for name in "${TEST_ONLY[@]}"; do
    ! grep -q "$name" "$work_dir/names" || fail "$binary holds $name of FyreTestSupport, which is only for tests"
  done
  otool -L "$binary" > "$work_dir/linked"
  ! linked="$(grep -oE "/($PRIVACY_FRAMEWORKS|$ADD_ON_FRAMEWORKS)\.framework/" "$work_dir/linked")" ||
    fail "$binary links $linked"
  ! linked="$(nm -u "$binary" | grep -oE "OBJC_CLASS_\\\$_($PRIVACY_CLASSES)$")" ||
    fail "$binary uses $linked"
  echo "$binary holds no code for debug builds or tests, and links no framework that only an add-on needs."
}

if [[ $# -gt 0 ]]; then
  for binary in "$@"; do audit "$binary"; done
  exit
fi

./scripts/lint.sh

# These builds have folders of their own, because the flag makes everything compile again.
strict=(-Xswiftc -warnings-as-errors)
package="$PWD/.build/strict"
starter="$PWD/.build/strict-starter"
swift build "${strict[@]}" --scratch-path "$package" --build-tests
swift build "${strict[@]}" --scratch-path "$package" -c release
swift build "${strict[@]}" --scratch-path "$starter" -c release --package-path Example/FyreStarter

# If somebody renames one of the types, the search for it would never find anything again. So every
# name has to be in the debug build.
list_names "$package/debug/FyrePreviewApp" "$work_dir/names"
for name in "${DEBUG_ONLY[@]}"; do
  grep -q "$name" "$work_dir/names" || fail "the debug build has no $name. Update the list in $0"
done

# The same for the names in FyreTestSupport, in the tests that link it.
list_names "$package/debug/FyreLibraryTests.xctest/Contents/MacOS/FyreLibraryTests" "$work_dir/names"
for name in "${TEST_ONLY[@]}"; do
  grep -q "$name" "$work_dir/names" || fail "the tests have no $name. Update the list in $0"
done

audit "$package/release/FyrePreviewApp"
audit "$starter/release/FyreStarter"
