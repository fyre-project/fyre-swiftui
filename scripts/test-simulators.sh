#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT_PATH="$ROOT_DIR/Example/FyreShowcase/FyreShowcase.xcodeproj"
DERIVED_DATA="${FYRE_SHOWCASE_TEST_DERIVED_DATA:-$ROOT_DIR/.build/simulator-tests-derived-data}"
LOG_DIR="${FYRE_SHOWCASE_TEST_LOG_DIR:-$ROOT_DIR/.build/simulator-test-logs}"
# The oldest version of every system that we support.
OLDEST="$(sed -nE 's/.*\.iOS\(\.v([0-9]+)\).*/\1/p' "$ROOT_DIR/Package.swift")"
# What Swift Testing writes about a test that has failed. The sign before it depends on the fonts of the Mac.
FAILED_TEST='recorded an issue|(Test|Suite) .* failed after'
# What xcodebuild, XCTest, or Swift Testing writes about a failure, error, timeout, or crash.
FAILURE_LINE="(^|: )error: |[Ff]atal error(:|$)|malloc:|Segmentation fault|encountered an error|exceeded execution time|Restarting after |crashed with signal|Test Case .* failed|TEST FAILED|Testing failed|$FAILED_TEST"
# The suites of `FyreShowcaseTests` about what is different on an iPad, or was once wrong only there or on iPadOS 26. The others find
# the same as on an iPhone, and all of them together take half an hour. These take between four and five minutes.
IPAD_SUITES=(
  AttributeReferenceTests # A table with an inspector, in which iPadOS 26 hung (#516)
  NavigationContainerTests # Columns and sidebars, tabs at the top, and the pressed row of a link
  PagesAtOnceTests # Changes of a stack that still moves, in which iPadOS 26 can hang (#299)
  HoldTests # The same, while a page can ask before the user leaves it
  PageInPlaceTests # A page that starts at its end, and stood 52 points past it on iPadOS 26 (#343)
  SheetFormTests # A sheet in the middle of the screen, which has no detents
  WrongValueTests # The message next to a control, which is a popover (#217)
  FormDataTests # Rows that are selected a moment later (#216)
  AutofillTests # iPadOS 26 says late that the user is in a field (#286)
  ReturnToTextTests # An alert takes the keyboard away, and iPadOS 26 then puts the cursor behind the text
  PageFontDrawingTests # A field on iPadOS 26 misses a new font while the user types (#350)
)

usage() {
  cat <<'EOF'
Fyre SwiftUI Multiplatform Test Runner
Runs native macOS Swift Testing plus Xcode simulator unit/hosting tests across
iOS, tvOS, watchOS, and visionOS simulators. On an iPhone it also runs the UI
tests, which tap and type in the showcase app. At the end it says how long each
part took. What the time was too short for is "not run".

Usage:
  ./scripts/test-simulators.sh all                Run macOS + iOS + tvOS + watchOS + visionOS tests
  ./scripts/test-simulators.sh simulators         Run iOS + tvOS + watchOS + visionOS simulator tests
  ./scripts/test-simulators.sh macos              Run the tests of the package + macOS `FyreShowcaseTests`
  ./scripts/test-simulators.sh ios [device]       Run unit and, on an iPhone, UI tests on an iOS Simulator
  ./scripts/test-simulators.sh ipados [device]    Run the suites about what is different on an iPad
  ./scripts/test-simulators.sh tvos [device]      Run `FyreShowcaseTests` on a tvOS Simulator
  ./scripts/test-simulators.sh watchos [device]   Run `FyreShowcaseWatchTests` on a watchOS Simulator
  ./scripts/test-simulators.sh visionos [device]  Run `FyreShowcaseTests` on a visionOS Simulator
  ./scripts/test-simulators.sh tvos watchos ...   Run several of these, one after the other
  ./scripts/test-simulators.sh ios@oldest ...     Run the tests on the oldest iOS that we support, and in the same way
                                                  `ipados@oldest`, `tvos@oldest`, `watchos@oldest` and
                                                  `visionos@oldest`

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

  python3 - "$platform_key" "$selector" "$OLDEST" <<'PY'
import json, re, subprocess, sys

platform_key = sys.argv[1].lower()
selector = sys.argv[2].strip()
oldest = int(sys.argv[3])

platform_map = {
    "ios": ("iOS", "iPhone"),
    "ipados": ("iOS", "iPad"),
    "tvos": ("tvOS", "Apple TV"),
    "watchos": ("watchOS", "Apple Watch"),
    "visionos": ("visionOS", "Apple Vision"),
}

if platform_key not in platform_map:
    sys.stderr.write(f"error: unknown simulator platform '{platform_key}'\n")
    sys.exit(1)

expected_os, default_prefix = platform_map[platform_key]
raw = subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"], text=True)
data = json.loads(raw)

def parse_ver(v):
    return tuple(int(p) for p in re.findall(r"\d+", v))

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
    if os_name != expected_os or os_ver[0] < oldest:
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
        # The newest system comes first. A run that somebody has stopped can leave an older one on.
        priority = (
            os_ver,
            # The chip in brackets does not count: an iPad mini (A20 Pro) is no iPad Pro.
            1 if re.search("Pro|Ultra|4K", name.split("(")[0]) else 0,
            1 if booted else 0,
            name,
        )
        candidates.append((priority, udid, name, os_name, os_ver_str))

if not candidates:
    sys.stderr.write(
        f"error: no available {expected_os} {oldest}+ simulator matched selector '{selector or default_prefix}'\n"
    )
    sys.exit(1)

candidates.sort(key=lambda item: item[0], reverse=True)
_, udid, name, os_name, os_ver_str = candidates[0]
print(f"{udid}|{name}|{os_name}|{os_ver_str}")
PY
}

# Creates a simulator with the oldest system that we support, and prints its UDID.
create_oldest_simulator() {
  python3 - "$1" "$OLDEST" <<'PY'
import json, re, subprocess, sys

platform = {"ios": "iOS", "ipados": "iOS", "tvos": "tvOS", "watchos": "watchOS", "visionos": "xrOS"}[sys.argv[1]]
version = sys.argv[2]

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
# iOS is the only system for two families of devices.
family = {"ios": "iPhone", "ipados": "iPad"}.get(sys.argv[1])
devices = [device for device in oldest["supportedDeviceTypes"] if family in (None, device["productFamily"])]
if not devices:
    runtime_name = oldest.get("name", f"{platform} {oldest['version']}")
    sys.exit(f"error: {runtime_name} has no {family or platform} simulator device type.")
# Prefer the same Pro/Ultra/4K devices as resolve_simulator, ignoring chips in brackets such as "(A20 Pro)".
device = next((candidate for candidate in devices if re.search("Pro|Ultra|4K", candidate["name"].split("(")[0])), devices[0])
print(simctl("create", device["name"], device["identifier"], oldest["identifier"]))
PY
}

print_failure_summary() {
  local log_file="$1" fallback="${2:-tail}"
  python3 - "$log_file" "$FAILURE_LINE" "$fallback" <<'PY' >&2
from collections import deque
import re, sys

path, regex, fallback = sys.argv[1], sys.argv[2], sys.argv[3]
pattern = re.compile(regex)
matched = deque(maxlen=40)
tail = deque(maxlen=40)

with open(path, "r", encoding="utf-8", errors="replace") as f:
    for line in f:
        tail.append(line)
        if pattern.search(line):
            matched.append(line)

sys.stdout.writelines(matched if matched else (tail if fallback == "tail" else ()))
PY
}

# One line for each part: PASS, FAIL or NOT RUN, how long it took, what it was, and what came out.
RESULTS=()
# add_result PASS|FAIL|"NOT RUN" SECONDS LABEL TEXT
add_result() {
  local line
  line="$(printf '%-7s | %3d min | %s | %s' "$1" $((($2 + 30) / 60)) "$3" "$4")"
  echo "$line"
  RESULTS+=("$line")
}

# The simulator that this script has created, as long as it is there.
CREATED=""
delete_created_simulator() {
  [[ -z "$CREATED" ]] || xcrun simctl delete "$CREATED"
  CREATED=""
}
trap delete_created_simulator EXIT

start_simulator() {
  "$ROOT_DIR/scripts/limit.sh" 10m xcrun simctl bootstatus "$1" -b > /dev/null || true
}

run_macos_tests() {
  local status=0 code=0 start="$SECONDS" log="$LOG_DIR/macos-package-build.log" results="$LOG_DIR/macos-package.txt" result=PASS
  mkdir -p "$LOG_DIR"
  echo "=== [macOS package tests] Building ==="
  "$ROOT_DIR/scripts/limit.sh" 40m "$ROOT_DIR/scripts/test-package.sh" build > "$log" 2>&1 || code=$?
  if ((code == 0)); then
    add_result PASS $((SECONDS - start)) "macOS package tests, build" "warnings: $(grep -c ": warning:" "$log" || true)"
    start="$SECONDS"
    "$ROOT_DIR/scripts/limit.sh" 75m "$ROOT_DIR/scripts/test-package.sh" run | tee "$results" || status=1
    if ((status != 0)); then result="NOT RUN"; fi
    if grep -q '^FAIL' "$results"; then result=FAIL; fi
    add_result "$result" $((SECONDS - start)) "macOS package tests" \
      "$(grep '^=== ' "$results" | tail -n 1 | sed 's/^=== //; s/ passed/ suites passed/' || true)"
  else
    status=1 result=FAIL
    if ((code == 124)); then result="NOT RUN"; fi
    print_failure_summary "$log"
    add_result "$result" $((SECONDS - start)) "macOS package tests, build" "see $log"
  fi

  ensure_project
  if build_scheme "macOS showcase tests" FyreShowcase "platform=macOS" macos-showcase ONLY_ACTIVE_ARCH=YES; then
    run_scheme "macOS showcase tests" FyreShowcase "platform=macOS" macos-showcase "" 20 100 \
      -default-test-execution-time-allowance 120 ONLY_ACTIVE_ARCH=YES || status=1
  else
    status=1
  fi
  return "$status"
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

  local label="$os_name ($name $os_ver)"
  local destination="platform=${os_name} Simulator,id=${udid}"
  local status=0 was_on=false minutes=75 size=100 chosen=()
  if [[ "$platform_key" == "ipados" ]]; then
    label="iPadOS ($name $os_ver)"
    chosen=("${IPAD_SUITES[@]/#/FyreShowcaseTests/}")
  fi
  # GitHub's Macs draw slowly in a Vision Pro. All tests need almost three hours there.
  if [[ "$platform_key" == "visionos" ]]; then minutes=210 size=50; fi
  if [[ "$(xcrun simctl list devices booted)" == *"$udid"* ]]; then was_on=true; fi

  # The engine has simulator libraries for Apple silicon only (issue #66).
  if build_scheme "$label" "$scheme" "$destination" "${log_name}-simulator" ARCHS=arm64; then
    # xcodebuild starts it too, but then sometimes opens the app before the simulator is ready for that.
    start_simulator "$udid"
    run_scheme "$label" "$scheme" "$destination" "${log_name}-simulator" "$udid" "$minutes" "$size" \
      "${chosen[@]+"${chosen[@]}"}" -default-test-execution-time-allowance 120 ARCHS=arm64 || status=1
  else
    status=1
  fi

  # The UI tests only run on an iPhone. On macOS they would take over the keyboard and mouse, and on an iPad the
  # showcase has a sidebar, which they do not know.
  if [[ "$name" == iPhone* ]]; then
    if build_scheme "$label, UI tests" FyreShowcaseUITests "$destination" "${log_name}-ui" ARCHS=arm64; then
      start_simulator "$udid"
      run_scheme "$label, UI tests" FyreShowcaseUITests "$destination" "${log_name}-ui" "$udid" 90 15 \
        -default-test-execution-time-allowance 1200 -parallel-testing-enabled NO ARCHS=arm64 || status=1
    else
      status=1
    fi
  fi

  # On a small Mac, whatever is built next needs its memory.
  if [[ "$was_on" == false ]]; then xcrun simctl shutdown "$udid" 2> /dev/null || true; fi

  # macOS runs the tests of the package. Here they only have to build. watchOS has no windows for them, and an older
  # system or an iPad would get the same build.
  if [[ "$platform_key" != "watchos" && "$platform_key" != "ipados" && "$1" != *@oldest ]]; then
    build_scheme "$os_name package tests" FyrePackageTests "$destination" "${log_name}-package" ARCHS=arm64 || status=1
  fi

  return "$status"
}

# limit_xcode TIME SCHEME DESTINATION LOG_FILE [more for xcodebuild...]
limit_xcode() {
  local time="$1" scheme="$2" destination="$3" log_file="$4"
  shift 4
  "$ROOT_DIR/scripts/limit.sh" "$time" xcodebuild -project "$PROJECT_PATH" -scheme "$scheme" -configuration Debug \
    -destination "$destination" -derivedDataPath "$DERIVED_DATA" CODE_SIGNING_ALLOWED=NO "$@" > "$log_file" 2>&1
}

# build_scheme LABEL SCHEME DESTINATION LOG_NAME [more for xcodebuild...]
# The tests start with another xcodebuild. The one that builds would keep some gigabytes of memory while they run.
build_scheme() {
  local label="$1, build" scheme="$2" destination="$3" log_file="$LOG_DIR/$4-build.log" start="$SECONDS" code=0 result=FAIL
  shift 4
  echo "=== [$label] Building $scheme ==="
  limit_xcode 45m "$scheme" "$destination" "$log_file" "$@" build-for-testing || code=$?
  if ((code == 0)); then
    add_result PASS $((SECONDS - start)) "$label" \
      "warnings: $(grep -E ": warning:" "$log_file" | grep -vc "appintentsmetadataprocessor" || true)"
    return 0
  fi
  if ((code == 124)); then result="NOT RUN"; fi
  print_failure_summary "$log_file"
  add_result "$result" $((SECONDS - start)) "$label" "see $log_file"
  return 1
}

# Prints the suites of a scheme that is built, each with the number of its tests. Those that no Mac runs come first, so a stop
# before the end costs less. Without a list, all tests run at once.
list_suites() {
  local scheme="$1" destination="$2" log_name="$3" list="$LOG_DIR/$3-tests.json"
  shift 3
  rm -f "$list"
  limit_xcode 10m "$scheme" "$destination" "$LOG_DIR/$log_name-list.log" "$@" -enumerate-tests -test-enumeration-style flat \
    -test-enumeration-format json -test-enumeration-output-path "$list" test-without-building || return 0
  python3 - "$list" "$ROOT_DIR/Example/FyreShowcase/Tests" <<'PY'
import json, pathlib, re, sys

code = "\n".join(file.read_text(encoding="utf-8") for file in pathlib.Path(sys.argv[2]).glob("*.swift"))
only_here = set(re.findall(r"^(?:final )?(?:struct|class) (\w+)", code, re.MULTILINE))
suites = {}
for plan in json.load(open(sys.argv[1], encoding="utf-8"))["values"]:
    for test in plan["enabledTests"]:
        # Empty XCTestCase base classes (e.g. Target/BaseCase) have no method component and run zero tests (#464).
        if test["identifier"].count("/") < 2:
            continue
        suite = test["identifier"].rsplit("/", 1)[0]
        suites[suite] = suites.get(suite, 0) + 1
for suite in sorted(suites, key=lambda suite: suite.rsplit("/", 1)[-1] not in only_here):
    print(suite, suites[suite])
PY
}

# choose_suites SUITE...   Reads the list of all suites, and prints only these. One that is not in the list has another name now, or
# is gone. It gets one test, so that the result is "not run".
choose_suites() {
  awk -v names="$*" '
    BEGIN { count = split(names, order, " "); for (i = 1; i <= count; i++) missing[order[i]] = 1 }
    $1 in missing { print; delete missing[$1] }
    END { for (i = 1; i <= count; i++) if (order[i] in missing) print order[i], 1 }
  '
}

# count_results LIST RESULT_BUNDLE...   Prints "PASS", "FAIL" or "NOT RUN", and what came out of the tests in the list.
count_results() {
  python3 - "$@" <<'PY'
import json, os, subprocess, sys

listed = {}
for line in open(sys.argv[1], encoding="utf-8"):
    suite, count = line.split()
    listed[suite] = int(count)

results = {}
def messages(node):
    """Also those of each case, in a test with arguments."""
    own = {node["name"]} if node.get("nodeType") == "Failure Message" else set()
    return own.union(*map(messages, node.get("children", [])))

def read(node):
    if node.get("nodeType") == "Test Case":
        # When xcodebuild is stopped, it says this of the test that was running.
        if messages(node) == {"Testing was canceled"}:
            return
        test = node["nodeIdentifierURL"].split("/", 4)[4]
        results[test] = node["result"]
    for child in node.get("children", []):
        read(child)

for bundle in sys.argv[2:]:
    # An xcodebuild that was stopped too early leaves a bundle that nobody can read.
    output = subprocess.run(
        ["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", bundle], capture_output=True, text=True
    ).stdout if os.path.exists(bundle) else ""
    for node in json.loads(output)["testNodes"] if output else []:
        read(node)

ran = {}
for test in results:
    suite = test.rsplit("/", 1)[0]
    ran[suite] = ran.get(suite, 0) + 1
failed = sum(result == "Failed" for result in results.values())
skipped = sum(result == "Skipped" for result in results.values())
missing = {suite: count - ran.get(suite, 0) for suite, count in listed.items() if count > ran.get(suite, 0)}

print("FAIL" if failed else "NOT RUN" if missing or not results else "PASS")
text = f"{len(results) - failed - skipped} passed"
if failed: text += f", {failed} failed"
if skipped: text += f", {skipped} skipped"
if missing:
    text += f", {sum(missing.values())} not run ({', '.join(suite.split('/')[-1] for suite in missing)})"
print(text)
PY
}

# run_scheme LABEL SCHEME DESTINATION LOG_NAME SIMULATOR MINUTES TESTS [SUITE...] [more for xcodebuild...]
# Runs the tests of a scheme that is built, or only suites such as FyreShowcaseTests/HoldTests. In a simulator, about so many TESTS
# run at a time. If something ends the app or the simulator shows nothing any more, the next part gets a simulator that has just started.
run_scheme() {
  local label="$1" scheme="$2" destination="$3" log_name="$4" udid="$5" seconds="$(($6 * 60))" size="$7" start="$SECONDS"
  shift 7
  local chosen=()
  while [[ "${1:-}" == "${scheme}Tests/"* ]]; do
    chosen+=("$1")
    shift
  done
  echo "=== [$label] Running $scheme ==="
  # With a limit around this script, there has to be some time left to count the results.
  if [[ -n "${FYRE_STOPS_AT:-}" ]] && ((seconds > FYRE_STOPS_AT - $(date +%s) - 60)); then
    seconds=$((FYRE_STOPS_AT - $(date +%s) - 60))
  fi
  local stops_at=$((SECONDS + seconds)) seconds_of_part="$seconds"
  local suites="$LOG_DIR/$log_name-suites.txt" bundles=() parts=("")
  : > "$suites"
  if [[ -n "$udid" ]]; then list_suites "$scheme" "$destination" "$log_name" "$@" > "$suites"; fi
  if ((${#chosen[@]} > 0)); then
    choose_suites "${chosen[@]}" < "$suites" > "$suites.chosen"
    mv "$suites.chosen" "$suites"
  fi
  if [[ -s "$suites" ]]; then
    IFS=$'\n' read -r -d '' -a parts < <(
      awk -v size="$size" '
        { line = line " -only-testing:" $1; count += $2 }
        count >= size { print line; line = ""; count = 0 }
        END { if (line) print line }
      ' "$suites" && printf '\0'
    )
    # In a simulator that shows nothing any more, every test waits in vain. So the other parts keep their time.
    if ((seconds_of_part > 1800)); then seconds_of_part=1800; fi
  fi

  local part number=0 attempt options log_file part_start time code=0 all_ended_well=true problem is_broken=false
  for part in "${parts[@]}"; do
    number=$((number + 1))
    log_file="$LOG_DIR/$log_name-$number.log"
    read -r -a options <<< "$part -test-timeouts-enabled YES -collect-test-diagnostics never"
    for attempt in 1 2; do
      if [[ "$is_broken" == true ]]; then
        xcrun simctl shutdown "$udid" || true
        start_simulator "$udid"
        is_broken=false
      fi
      time=$((stops_at - SECONDS)) part_start="$SECONDS" code=0
      if ((time <= 0)); then break 2; fi
      if ((time > seconds_of_part)); then time="$seconds_of_part"; fi
      rm -rf "${log_file%.log}.xcresult"
      limit_xcode "${time}s" "$scheme" "$destination" "$log_file" "${options[@]}" "$@" \
        -resultBundlePath "${log_file%.log}.xcresult" test-without-building || code=$?
      echo "    Part $number of ${#parts[@]}: $(((SECONDS - part_start + 30) / 60)) min"
      if ((code == 0)); then break; fi
      # On GitHub, a simulator is sometimes too busy to start the app, or its drawing service ends and it shows nothing any more.
      # An app that crashes gets no second try.
      problem="$(grep -oE "Failed to install or launch the test runner|hung before establishing connection|IOHIDEventSystemServer died" \
        "$log_file" | head -n 1 || true)"
      if [[ -n "$udid" ]] && { [[ -n "$problem" ]] || ((code == 124)) || grep -q "^Restarting after" "$log_file"; }; then
        is_broken=true
      fi
      if [[ -z "$problem" || "$attempt" == 2 ]]; then break; fi
      echo "=== [$label] Part $number begins again, because of the simulator: $problem ==="
      mv "$log_file" "${log_file%.log}-first-try.log"
    done
    bundles+=("${log_file%.log}.xcresult")
    if ((code != 0)); then
      all_ended_well=false
      if ((code == 124)); then
        print_failure_summary "$log_file" none
        # After a timeout, the last lines say which test was running.
        tail -n 5 "$log_file" >&2
      else
        print_failure_summary "$log_file"
      fi
    fi
  done

  local result text
  { read -r result; read -r text; } < <(count_results "$suites" "${bundles[@]+"${bundles[@]}"}")
  if [[ "$result" == PASS && "$all_ended_well" == false ]]; then
    result=FAIL
    text+=", but xcodebuild failed, see $LOG_DIR/$log_name-*.log"
  fi
  add_result "$result" $((SECONDS - start)) "$label" "$text"
  [[ "$result" == PASS ]]
}

# `SimulatorScriptTests` only wants the functions.
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then return 0; fi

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
  ios|ipados|tvos|watchos|visionos|ios@oldest|ipados@oldest|tvos@oldest|watchos@oldest|visionos@oldest)
    if [[ "$cmd" == *@oldest || "$selector" =~ ^(ios|ipados|tvos|watchos|visionos)(@oldest)?$ ]]; then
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

summary="$(printf '%s\n' "${RESULTS[@]+"${RESULTS[@]}"}")"
echo ""
echo "================ Multiplatform Test Summary ================"
echo "$summary"
echo "============================================================"
# GitHub shows this on the page of the run.
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then printf '<pre>\n%s\n</pre>\n' "$summary" >> "$GITHUB_STEP_SUMMARY"; fi
exit "$status"
