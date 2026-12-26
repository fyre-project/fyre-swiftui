#!/usr/bin/env bash
# Runs the tests of the package on a Mac with the oldest macOS that we support, if it has no Xcode 27, like those of GitHub. Another Mac
# packs them, and the old one runs them. With Xcode 27, `swift test` does the same.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
PACK=".build/old-macos-tests.tgz"
TESTS_DIR=".build/old-macos-tests"
LOG_DIR=".build/old-macos-test-logs"

usage() {
  cat <<'EOF'
Usage:
  ./scripts/test-old-macos.sh pack            Build the tests, and pack them into .build/old-macos-tests.tgz
  ./scripts/test-old-macos.sh run [SUITE...]  Run them all, or only suites such as FyreSwiftUITests.TypingTests

`run` needs that file in a clone of the same commit. Some tests read the sources, so both clones have the same path.
EOF
}

pack() {
  local products platform toolchain
  swift build --build-tests
  products="$(swift build --show-bin-path)"
  platform="$(xcrun --sdk macosx --show-sdk-platform-path)/Developer"
  toolchain="$(dirname "$(dirname "$(xcrun --find swift)")")"
  rm -rf "$TESTS_DIR"
  mkdir -p "$TESTS_DIR"
  # A test bundle also looks next to itself for the libraries of Xcode that it needs.
  cp -R "$products"/*.xctest "$toolchain/libexec/swift/pm/swiftpm-testing-helper" \
    "$platform"/Library/Frameworks/{Testing,_Testing_*,XCTest,XCUIAutomation}.framework \
    "$platform"/Library/PrivateFrameworks/*.framework "$platform"/usr/lib/*.dylib "$TESTS_DIR"
  tar -czf "$PACK" -C "$TESTS_DIR" .
}

# start BUNDLE [OPTION...]   Starts the tests of a bundle, and ends them after 20 minutes.
start() {
  local binary="$TESTS_DIR/$1.xctest/Contents/MacOS/$1"
  shift
  perl -e 'alarm 1200; exec @ARGV' "$TESTS_DIR/swiftpm-testing-helper" --test-bundle-path "$binary" "$binary" \
    --testing-library swift-testing "$@"
}

list_suites() {
  local bundle
  for bundle in "$TESTS_DIR"/*.xctest; do
    start "$(basename "$bundle" .xctest)" --list-tests | sed -nE 's/^([A-Za-z]+\.[A-Za-z0-9]+)\/.*/\1/p' | sort -u
  done
}

run_suite() {
  local log="$LOG_DIR/$1.log"
  # A crash can end the tests with the exit code 0.
  if start "${1%%.*}" --filter "^${1/./\\.}/" --attachments-path "$LOG_DIR" > "$log" 2>&1 &&
      grep -qE "Test run with [1-9]" "$log"; then
    echo "PASS [$1]: $(grep -E "Test run with" "$log")"
  else
    echo "FAIL [$1], see $log"
    grep -E "✘|error: " "$log" || tail -n 5 "$log"
    return 1
  fi
}

case "${1:-}" in
  pack) pack ;;
  run)
    shift
    rm -rf "$TESTS_DIR" "$LOG_DIR"
    mkdir -p "$TESTS_DIR" "$LOG_DIR"
    tar -xzf "$PACK" -C "$TESTS_DIR"
    # Each suite has a process of its own, so one that crashes or hangs does not take the others with it.
    { if (( $# > 0 )); then printf '%s\n' "$@"; else list_suites; fi; } | xargs -n 1 -P 3 ./scripts/test-old-macos.sh suite
    ;;
  suite) run_suite "$2" ;;
  -h | --help | help) usage ;;
  *)
    usage >&2
    exit 1
    ;;
esac
