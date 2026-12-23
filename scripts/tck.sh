#!/usr/bin/env bash
# The conformance kit, fyre-tck: keeps this repository's copy of its fixtures, and lets it check this client.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
FIXTURES_DIR="$ROOT_DIR/Tests/FyreTCKTests/fyre-tck"
REPOSITORY="https://github.com/fyre-project/fyre-tck"
# To use another commit, change this line and run `./scripts/tck.sh sync`.
COMMIT="07d1b8173a67b26d68079677c9202956c81eb08d"

usage() {
  cat <<'EOF'
Usage:
  ./scripts/tck.sh sync   Copy the fixtures of the commit this script names into Tests/FyreTCKTests
  ./scripts/tck.sh check  Check that the copy is that commit
  ./scripts/tck.sh run    Let that commit check this client: first its files, then its tests
EOF
}

fail() {
  echo "error: $*" >&2
  exit 1
}

command="${1:-}"
case "$command" in
  sync | check | run) ;;
  -h | --help | help)
    usage
    exit
    ;;
  *)
    usage >&2
    exit 1
    ;;
esac

work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT
kit="$work_dir/fyre-tck"

# Git tells a hook which repository it runs in. The commands below must not touch that one.
# shellcheck disable=SC2046
unset $(git rev-parse --local-env-vars)
git init --quiet "$kit"
# Without the setting, Git goes on writing to the folder in the background while this script removes it.
git -C "$kit" -c maintenance.auto=false fetch --quiet --depth 1 "$REPOSITORY.git" "$COMMIT"
git -C "$kit" -c advice.detachedHead=false checkout --quiet FETCH_HEAD

case "$command" in
  sync)
    rm -rf "$FIXTURES_DIR"
    mkdir "$FIXTURES_DIR"
    cp -R "$kit/fixtures" "$kit/LICENSE" "$FIXTURES_DIR/"
    echo "Copied the fixtures of fyre-tck ${COMMIT:0:7}."
    ;;
  check)
    for item in fixtures LICENSE; do
      diff -r "$kit/$item" "$FIXTURES_DIR/$item" >&2 || fail "$FIXTURES_DIR/$item is not that of fyre-tck ${COMMIT:0:7}"
    done
    echo "The fixtures are those of fyre-tck ${COMMIT:0:7}."
    ;;
  run)
    # The kit stops the tests after five minutes, so they are built first. Only its JSON report says why one failed.
    swift build --build-tests --package-path "$ROOT_DIR"
    python3 -B "$kit/scripts/run-tck.py" --client "$ROOT_DIR" --json
    ;;
esac
