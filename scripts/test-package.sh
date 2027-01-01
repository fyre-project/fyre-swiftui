#!/usr/bin/env bash
# Runs the tests of the package on a Mac, three suites at a time, each in a process of its own. Most of these tests wait for
# SwiftUI and hardly need the processor, so this takes less than half as long as `swift test`, and a suite that crashes or hangs
# does not take the others with it.
#
# A Mac with the oldest macOS that we support, but without Xcode 27, can run them, too, like those of GitHub. Another one packs them.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
BUILD_DIR="${FYRE_TEST_BUILD_DIR:-.build}"
LOG_DIR="$BUILD_DIR/package-test-logs"
# What Swift Testing writes about a test that has failed. The sign before it depends on the fonts of the Mac.
FAILED_TEST='recorded an issue|(Test|Suite) .* failed after'
# Crash headers that can appear on their own or after a test run summary.
CRASH_LINE='[Ff]atal error(:|$)|malloc:|Segmentation fault|crashed with signal|Signal[: ]+[0-9]|SIG(ABRT|SEGV|BUS|ILL|TRAP|FPE)'
PACK="$BUILD_DIR/package-tests.tgz"
# Only there on a Mac that has unpacked the tests.
UNPACKED="$BUILD_DIR/package-tests"

usage() {
  cat <<'EOF'
Usage:
  ./scripts/test-package.sh build           Build the tests
  ./scripts/test-package.sh run [SUITE...]  Run them all, or only suites such as FyreSwiftUITests.TypingTests
  ./scripts/test-package.sh run-tests SUITE Run each test of a suite in a process of its own

  ./scripts/test-package.sh pack            Build the tests, and pack them into .build/package-tests.tgz
  ./scripts/test-package.sh unpack          Unpack that file on another Mac, in a clone of the same commit.
                                            `run` sets FYRE_PACKAGE_ROOT so source-reading tests find the clone.

The logs are in .build/package-test-logs, and those of `run-tests` in .build/package-test-logs-SUITE. Each run replaces only
its own. FYRE_TEST_BUILD_DIR names another folder than .build, for example for another version of Swift.
EOF
}

build() {
  swift build --build-tests --scratch-path "$BUILD_DIR"
}

# Says where the tests are, and what they need of Xcode. `run` starts this script again for each suite, which hears of it, too.
find_tests() {
  local platform
  if [[ -d "$UNPACKED" ]]; then
    export TESTS="$UNPACKED" HELPER="$UNPACKED/swiftpm-testing-helper" FRAMEWORKS="$UNPACKED" LIBRARIES="$UNPACKED"
  else
    platform="$(xcrun --sdk macosx --show-sdk-platform-path)/Developer"
    TESTS="$(swift build --show-bin-path --scratch-path "$BUILD_DIR")"
    HELPER="$(dirname "$(dirname "$(xcrun --find swift)")")/libexec/swift/pm/swiftpm-testing-helper"
    FRAMEWORKS="$platform/Library/Frameworks:$platform/Library/PrivateFrameworks"
    LIBRARIES="$platform/usr/lib"
    export TESTS HELPER FRAMEWORKS LIBRARIES
  fi
}

pack() {
  local folder platform
  build
  find_tests
  folder="$(mktemp -d "$BUILD_DIR/pack.XXXX")"
  platform="${LIBRARIES%/usr/lib}"
  cp -cR "$TESTS"/*.xctest "$HELPER" "$platform"/Library/Frameworks/{Testing,_Testing_*,XCTest,XCUIAutomation}.framework \
    "$platform"/Library/PrivateFrameworks/*.framework "$LIBRARIES"/*.dylib "$folder"
  tar -czf "$PACK" -C "$folder" .
  rm -rf "$folder"
}

# start TIME BUNDLE [OPTION...]   Starts the tests of a bundle as `swift test` does, and ends them when the time is over.
start() {
  local time="$1" binary="$TESTS/$2.xctest/Contents/MacOS/$2"
  shift 2
  ./scripts/limit.sh "$time" env FYRE_PACKAGE_ROOT="$PWD" DYLD_FRAMEWORK_PATH="$FRAMEWORKS" DYLD_LIBRARY_PATH="$LIBRARIES" \
    "$HELPER" --test-bundle-path "$binary" "$binary" --testing-library swift-testing "$@"
}

# list BUNDLE   Prints its tests, such as FyreSwiftUITests.TypingTests/keys().
list() {
  start 5m "$1" --list-tests | grep -E "^$1\." || true
}

list_suites() {
  local bundle bundles
  bundles="$(basename -s .xctest "$TESTS"/*.xctest)"
  # When the time is over before the end, the pictures are missing. The simulators draw those, too.
  for bundle in $(printf 'FyreTCKTests\n%s\n%s' "$(grep -v FyreRenderingTests <<< "$bundles")" "$bundles" | awk '!seen[$0]++'); do
    list "$bundle" | sed 's,/.*,,' | sort -u
  done
}

# Reads the names of suites or tests, and runs three at a time.
run() {
  local results="$LOG_DIR/results.txt" status=0
  rm -rf "$LOG_DIR"
  mkdir -p "$LOG_DIR"
  xargs -n 1 -P 3 ./scripts/test-package.sh one "$LOG_DIR" | tee "$results" || status=1
  echo "=== $(grep -c '^PASS' "$results") passed, $(grep -c '^FAIL' "$results") failed," \
    "$(grep -c '^NOT RUN' "$results") not run, in $((SECONDS / 60)) min"
  grep -E '^(FAIL|NOT RUN)' "$results" || true
  # No line at all is no success.
  if [[ ! -s "$results" ]]; then status=1; fi
  return "$status"
}

# Turns a suite or test name into a `.log` path that GitHub's artifact upload accepts.
# `actions/upload-artifact` forbids `" : < > | * ? \r \n`, and `/` or `\` would split the path.
log_file() {
  local name
  name="$(printf '%s' "$1" | LC_ALL=C tr '/":<>|*?\\\r\n' '._')"
  printf '%s/%s.log\n' "$LOG_DIR" "$name"
}

# Runs one suite or one test, and says how that went and how long it took.
run_one() {
  local log pattern code=0 last_line clean_failure='Test run with [1-9][0-9]* tests? .* failed after'
  log="$(log_file "$1")"
  # The dots and brackets of the name are no pattern.
  pattern="^$(printf '%s' "$1" | sed 's/[.()]/\\&/g')"
  if [[ "$1" != */* ]]; then pattern+="/"; fi
  start 20m "${1%%.*}" --filter "$pattern" --attachments-path "$LOG_DIR" > "$log" 2>&1 || code=$?
  if ((code == 124)); then
    echo "NOT RUN [$1]: the time was over after $SECONDS s, see $log"
    grep -E "$FAILED_TEST|error: |$CRASH_LINE" "$log" || true
    # After a hang, the last lines say which test was running.
    tail -n 5 "$log"
    return 1
  fi
  # A crash can end the tests with the exit code 0.
  if ((code == 0)) && grep -qE 'Test run with [1-9][0-9]* tests? .* passed after' "$log"; then
    echo "PASS [$1]: $(grep -E "Test run with" "$log")"
  else
    echo "FAIL [$1], see $log"
    grep -E "$FAILED_TEST|error: |$CRASH_LINE" "$log" || true
    # After a crash, a 0-test suite, or trailing teardown output, the last lines say what happened.
    last_line="$(awk 'NF { line = $0 } END { print line }' "$log")"
    if ((code != 1)) || [[ ! "$last_line" =~ $clean_failure ]]; then
      tail -n 5 "$log"
      if [[ ! -s "$log" ]] || ((code > 128)); then
        echo "exit code: $code"
      fi
    fi
    return 1
  fi
}

case "${1:-}" in
  build) build ;;
  pack) pack ;;
  unpack)
    rm -rf "$UNPACKED"
    mkdir -p "$UNPACKED"
    tar -xzf "$PACK" -C "$UNPACKED"
    ;;
  run)
    shift
    find_tests
    { if (($# > 0)); then printf '%s\n' "$@"; else list_suites; fi; } | run
    ;;
  run-tests)
    if (($# != 2)) || [[ -z "$2" ]]; then
      usage >&2
      exit 1
    fi
    # Not the folder of `run`, or the logs of all suites would be gone.
    LOG_DIR+="-$2"
    find_tests
    list "${2%%.*}" | grep -F "$2/" | run
    ;;
  one)
    if (($# != 3)) || [[ -z "$2" || -z "$3" ]]; then
      usage >&2
      exit 1
    fi
    LOG_DIR="$2"
    run_one "$3"
    ;;
  -h | --help | help) usage ;;
  *)
    usage >&2
    exit 1
    ;;
esac
