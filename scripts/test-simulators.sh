#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT_PATH="$ROOT_DIR/Example/FyreShowcase/FyreShowcase.xcodeproj"
DERIVED_DATA="${FYRE_SHOWCASE_TEST_DERIVED_DATA:-$ROOT_DIR/.build/simulator-tests-derived-data}"
LOG_DIR="${FYRE_SHOWCASE_TEST_LOG_DIR:-$ROOT_DIR/.build/simulator-test-logs}"

usage() {
  cat <<'EOF'
Fyre SwiftUI Multiplatform Test Runner
Runs native macOS Swift Testing plus Xcode simulator unit/hosting tests across
iOS, tvOS, watchOS, and visionOS simulators. On an iPhone it also runs the UI
tests, which tap and type in the showcase app.

Usage:
  ./scripts/test-simulators.sh all                Run macOS + iOS + tvOS + watchOS + visionOS tests
  ./scripts/test-simulators.sh simulators         Run iOS + tvOS + watchOS + visionOS simulator tests
  ./scripts/test-simulators.sh macos              Run SwiftPM `swift test` + macOS `FyreShowcaseTests`
  ./scripts/test-simulators.sh ios [device]       Run unit and, on an iPhone, UI tests on an iOS 18+ Simulator
  ./scripts/test-simulators.sh tvos [device]      Run `FyreShowcaseTests` on a tvOS 18+ Simulator
  ./scripts/test-simulators.sh watchos [device]   Run `FyreShowcaseWatchTests` on a watchOS 11+ Simulator
  ./scripts/test-simulators.sh visionos [device]  Run `FyreShowcaseTests` on a visionOS 2+ Simulator
  ./scripts/test-simulators.sh tvos watchos ...   Run several of these, one after the other
  ./scripts/test-simulators.sh ios@oldest ...     Run the tests on the oldest iOS that we support, and in the same way
                                                  `tvos@oldest`, `watchos@oldest` and `visionos@oldest`

Device selectors accept a Simulator UDID, device name substring, or "Name@OS"
(e.g. "iPhone 18 Pro", "iPad Pro 13-inch", "Apple Watch Ultra 4@27.0").

Environment variables:
  FYRE_SHOWCASE_TEST_DERIVED_DATA  Override DerivedData path
  FYRE_SHOWCASE_TEST_LOG_DIR       Override per-platform log output directory
EOF
}

ensure_project() {
  "$ROOT_DIR/scripts/xcode-project.sh" || echo "warning: using the Xcode project as it is" >&2
}

# Prints "UDID|NAME|OS_NAME|OS_VERSION" for the newest compatible simulator.
resolve_simulator() {
  local platform_key="$1"
  local selector="${2:-}"

  python3 - "$platform_key" "$selector" <<'PY'
import json, re, subprocess, sys

platform_key = sys.argv[1].lower()
selector = sys.argv[2].strip()

platform_map = {
    "ios": ("iOS", (18, 0), "iPhone"),
    "tvos": ("tvOS", (18, 0), "Apple TV"),
    "watchos": ("watchOS", (11, 0), "Apple Watch"),
    "visionos": ("visionOS", (2, 0), "Apple Vision"),
}

if platform_key not in platform_map:
    sys.stderr.write(f"error: unknown simulator platform '{platform_key}'\n")
    sys.exit(1)

expected_os, min_ver, default_prefix = platform_map[platform_key]
raw = subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"], text=True)
data = json.loads(raw)

def parse_ver(v):
    return tuple(int(p) for p in re.findall(r"\d+", v))

def meets_min(v):
    padded = v + (0,) * max(0, len(min_ver) - len(v))
    return padded[:len(min_ver)] >= min_ver

selector_name = selector
selector_ver = None
if "@" in selector:
    selector_name, selector_ver = selector.split("@", 1)
    selector_name = selector_name.strip()
    selector_ver = selector_ver.strip()

candidates = []
for runtime, devices in data.get("devices", {}).items():
    m = re.search(r"SimRuntime\.([A-Za-z]+)-([\d-]+)$", runtime)
    if not m:
        continue
    os_name = m.group(1)
    if os_name == "xrOS":
        os_name = "visionOS"
    os_ver_str = m.group(2).replace("-", ".")
    os_ver = parse_ver(os_ver_str)
    if os_name != expected_os or not meets_min(os_ver):
        continue
    for d in devices:
        if not d.get("isAvailable", True):
            continue
        udid = d["udid"]
        name = d["name"]
        booted = d.get("state") == "Booted"
        if selector:
            if selector_ver and os_ver_str != selector_ver:
                continue
            if selector_name.lower() != udid.lower() and selector_name.lower() not in name.lower():
                continue
        else:
            if not name.startswith(default_prefix):
                continue
        # Prefer already-booted compatible simulator, then highest OS version, then flagship name
        priority = (
            1 if booted else 0,
            os_ver,
            1 if ("Pro" in name or "Ultra" in name or "4K" in name) else 0,
            name,
        )
        candidates.append((priority, udid, name, os_name, os_ver_str))

if not candidates:
    min_str = ".".join(str(x) for x in min_ver)
    sys.stderr.write(
        f"error: no available {expected_os} {min_str}+ simulator matched selector '{selector or default_prefix}'\n"
    )
    sys.exit(1)

candidates.sort(key=lambda item: item[0], reverse=True)
_, udid, name, os_name, os_ver_str = candidates[0]
print(f"{udid}|{name}|{os_name}|{os_ver_str}")
PY
}

# Creates a simulator with the oldest system that we support, and prints its UDID.
create_oldest_simulator() {
  python3 - "$1" <<'PY'
import json, subprocess, sys

platform, version = {
    "ios": ("iOS", "18"), "tvos": ("tvOS", "18"), "watchos": ("watchOS", "11"), "visionos": ("xrOS", "2"),
}[sys.argv[1]]

def simctl(*arguments):
    return subprocess.check_output(["xcrun", "simctl", *arguments], text=True).strip()

runtimes = [
    runtime for runtime in json.loads(simctl("list", "runtimes", "available", "-j"))["runtimes"]
    if runtime["platform"] == platform and runtime["version"].split(".")[0] == version
]
if not runtimes:
    name = platform.replace("xrOS", "visionOS")
    sys.exit(f"error: Xcode has no simulator with {name} {version}. CONTRIBUTING.md says how to get one.")
oldest = min(runtimes, key=lambda runtime: [int(part) for part in runtime["version"].split(".")])
device = oldest["supportedDeviceTypes"][0]
print(simctl("create", device["name"], device["identifier"], oldest["identifier"]))
PY
}

print_failure_summary() {
  local log_file="$1"
  python3 - "$log_file" <<'PY' >&2
from collections import deque
import re, sys

path = sys.argv[1]
pattern = re.compile(r"(^|: )error: |[Ff]atal error: |✘|encountered an error|exceeded execution time|TEST FAILED|Testing failed")
matched = deque(maxlen=40)
tail = deque(maxlen=40)

with open(path, "r", encoding="utf-8", errors="replace") as f:
    for line in f:
        tail.append(line)
        if pattern.search(line):
            matched.append(line)

sys.stdout.writelines(matched if matched else tail)
PY
}

RESULTS=()
# The simulator that this script has created, as long as it is there.
CREATED=""
delete_created_simulator() {
  [[ -z "$CREATED" ]] || xcrun simctl delete "$CREATED"
  CREATED=""
}
trap delete_created_simulator EXIT

run_macos_tests() {
  mkdir -p "$LOG_DIR"
  echo "=== [macOS] Running SwiftPM test suite (swift test) ==="
  local spm_log="$LOG_DIR/macos-swiftpm.log"
  local pictures="$LOG_DIR/macos-swiftpm-pictures"
  rm -rf "$pictures"
  mkdir "$pictures"
  if (cd "$ROOT_DIR" && swift test --attachments-path "$pictures") >"$spm_log" 2>&1; then
    local summary
    summary="$(grep -E "Test run with" "$spm_log" | tr '\n' ' ' | sed 's/[[:space:]]*$//')"
    echo "PASS [macOS SwiftPM]: $summary"
    RESULTS+=("PASS | macOS SwiftPM | $summary")
  else
    echo "FAIL [macOS SwiftPM] (log: $spm_log)" >&2
    print_failure_summary "$spm_log"
    RESULTS+=("FAIL | macOS SwiftPM | see $spm_log")
    return 1
  fi

  ensure_project
  run_scheme "macOS FyreShowcaseTests" FyreShowcase "platform=macOS" macos-showcase "Test run with [1-9]" \
    -default-test-execution-time-allowance 120 \
    ONLY_ACTIVE_ARCH=YES
}

# run_simulator_tests PLATFORM[@oldest] [DEVICE]
run_simulator_tests() {
  local platform_key="${1%@oldest}"
  local log_name="${1/@/-}"
  local selector="${2:-}"

  ensure_project
  mkdir -p "$LOG_DIR"

  if [[ "$1" == *@oldest ]]; then
    selector="$(create_oldest_simulator "$platform_key")" || return 1
    CREATED="$selector"
  fi
  local resolved
  resolved="$(resolve_simulator "$platform_key" "$selector")" || return 1
  local udid name os_name os_ver
  IFS='|' read -r udid name os_name os_ver <<< "$resolved"

  local scheme="FyreShowcase"
  if [[ "$platform_key" == "watchos" ]]; then
    scheme="FyreShowcaseWatch"
  fi

  local device="$name $os_ver"
  local destination="platform=${os_name} Simulator,id=${udid}"
  local status=0

  # xcodebuild starts it too, but then sometimes opens the app before the simulator is ready for that.
  echo "=== [$os_name ($device)] Starting the simulator ==="
  xcrun simctl bootstatus "$udid" -b >/dev/null || true

  # The engine has simulator libraries for Apple silicon only (issue #66).
  run_scheme "$os_name ($device)" "$scheme" "$destination" "${log_name}-simulator" "Test run with [1-9]" \
    -default-test-execution-time-allowance 120 \
    ARCHS=arm64 || status=1

  # The UI tests only run on an iPhone. On macOS they would take over the keyboard and mouse, and on an iPad the
  # showcase has a sidebar, which they do not know.
  if [[ "$name" == iPhone* ]]; then
    run_scheme "$os_name UI tests ($device)" FyreShowcaseUITests "$destination" "${log_name}-ui" "Executed [1-9]" \
      -default-test-execution-time-allowance 1200 \
      -parallel-testing-enabled NO \
      ARCHS=arm64 || status=1
  fi

  # macOS runs the tests of the package. Here they only have to build. watchOS has no windows for them, and an older
  # system would get the same build.
  if [[ "$platform_key" != "watchos" && "$1" != *@oldest ]]; then
    ACTION=build-for-testing run_scheme "$os_name package tests, build only" FyrePackageTests "$destination" \
      "${log_name}-package" "TEST BUILD SUCCEEDED" \
      ARCHS=arm64 || status=1
  fi

  return "$status"
}

# [ACTION=build-for-testing] run_scheme LABEL SCHEME DESTINATION LOG_NAME SUMMARY_PATTERN [more for xcodebuild...]
# It fails if the log has no line for the pattern, because then no test ran.
run_scheme() {
  local label="$1" scheme="$2" destination="$3" log_name="$4" pattern="$5"
  shift 5
  local log_file="$LOG_DIR/$log_name.log"
  # Xcode opens this. It holds the pictures of the comparisons that failed.
  local results="$LOG_DIR/$log_name.xcresult"

  echo "=== [$label] Running $scheme ==="
  local attempt passed=false
  for attempt in 1 2; do
    rm -rf "$results"
    if xcodebuild -project "$PROJECT_PATH" \
        -scheme "$scheme" \
        -configuration Debug \
        -destination "$destination" \
        -derivedDataPath "$DERIVED_DATA" \
        -resultBundlePath "$results" \
        -test-timeouts-enabled YES \
        -collect-test-diagnostics never \
        CODE_SIGNING_ALLOWED=NO \
        "$@" \
        "${ACTION:-test}" >"$log_file" 2>&1; then
      passed=true
      break
    fi
    # On GitHub, a simulator is sometimes too busy to start the app. An app that crashes gets no second try.
    if [[ "$attempt" == 2 ]] ||
        ! grep -qE "Failed to install or launch the test runner|hung before establishing connection" "$log_file"; then
      break
    fi
    mv "$log_file" "$LOG_DIR/$log_name-first-try.log"
    label+=", second try"
    echo "=== [$label] The simulator did not start the app ==="
  done

  local summary
  if [[ "$passed" == true ]] &&
      summary="$(grep -E "$pattern" "$log_file" | tail -n 1 | sed 's/^[[:space:]]*//')"; then
    local warnings
    warnings="$(grep -E ": warning:" "$log_file" | grep -vc "appintentsmetadataprocessor" || true)"
    echo "PASS [$label]: $summary (warnings: $warnings)"
    RESULTS+=("PASS | $label | $summary | warnings: $warnings")
  else
    echo "FAIL [$label] (log: $log_file)" >&2
    print_failure_summary "$log_file"
    RESULTS+=("FAIL | $label | see $log_file and $results")
    return 1
  fi
}

cmd="${1:-all}"
selector="${2:-}"

status=0
case "$cmd" in
  -h|--help|help)
    usage
    exit 0
    ;;
  all)
    run_macos_tests || status=1
    run_simulator_tests ios || status=1
    run_simulator_tests tvos || status=1
    run_simulator_tests watchos || status=1
    run_simulator_tests visionos || status=1
    ;;
  simulators)
    run_simulator_tests ios || status=1
    run_simulator_tests tvos || status=1
    run_simulator_tests watchos || status=1
    run_simulator_tests visionos || status=1
    ;;
  macos)
    run_macos_tests || status=1
    ;;
  ios|tvos|watchos|visionos|ios@oldest|tvos@oldest|watchos@oldest|visionos@oldest)
    if [[ "$cmd" == *@oldest || "$selector" =~ ^(ios|tvos|watchos|visionos)(@oldest)?$ ]]; then
      for platform in "$@"; do
        run_simulator_tests "$platform" || status=1
        delete_created_simulator
      done
    else
      run_simulator_tests "$cmd" "$selector" || status=1
    fi
    ;;
  *)
    echo "error: unknown target '$cmd'" >&2
    usage >&2
    exit 1
    ;;
esac

echo ""
echo "================ Multiplatform Test Summary ================"
for row in "${RESULTS[@]}"; do
  echo "  $row"
done
echo "============================================================"
exit "$status"
