#!/usr/bin/env bash
# Installs the Crane engine this package links, and checks that it is the one Vendor/CraneMock.lock names.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VENDOR_DIR="$ROOT_DIR/Vendor"
LOCK_FILE="$VENDOR_DIR/CraneMock.lock"
FRAMEWORK="CraneMock.xcframework"
REPOSITORY="https://github.com/fyre-project/crane-mock.git"

usage() {
  cat <<'EOF'
Usage:
  ./scripts/sync-crane-mock.sh                    Install the engine that Vendor/CraneMock.lock names
  ./scripts/sync-crane-mock.sh --check            Check that Vendor holds exactly that engine
  ./scripts/sync-crane-mock.sh --update [commit]  Install the newest engine, or that of a commit, and name it in the lock file
  ./scripts/sync-crane-mock.sh --local [dir]      Install your own build from a crane-mock checkout
EOF
}

fail() {
  echo "error: $*" >&2
  exit 1
}

locked() {
  awk -v key="$1" '$1 == key { print $2 }' "$LOCK_FILE"
}

# The lines of the lock file that shasum understands: a checksum and a file.
locked_checksums() {
  grep -E '^[0-9a-f]{64}  ' "$LOCK_FILE"
}

framework_files() {
  (cd "$1" && find "$FRAMEWORK" -type f | LC_ALL=C sort)
}

# Compares the framework in directory $1 with the lock file: the same files with the same contents.
check() {
  local listed
  listed="$(locked_checksums | awk '{ print $2 }' | grep "^$FRAMEWORK/" | LC_ALL=C sort)"
  diff <(echo "$listed") <(framework_files "$1") >&2 ||
    fail "$1/$FRAMEWORK holds other files than $LOCK_FILE lists"
  (cd "$1" && locked_checksums | grep "  $FRAMEWORK/" | shasum -a 256 --check --quiet -) >&2 ||
    fail "$1/$FRAMEWORK is not the engine that $LOCK_FILE names"
}

# Puts the framework of commit or branch $1 into directory $2, and prints its commit.
download() {
  local repository="$2/repository"
  # Git tells a hook which repository it runs in. The commands below must not touch that one.
  # shellcheck disable=SC2046
  unset $(git rev-parse --local-env-vars)
  git init --quiet "$repository"
  # Otherwise git can still tidy up in the background while the folder is being removed, which then fails.
  git -C "$repository" config maintenance.auto false
  git -C "$repository" remote add origin "$REPOSITORY"
  # Without the filter, this would download the libraries for all other platforms, too.
  git -C "$repository" fetch --quiet --depth 1 --filter=blob:none origin "$1" >&2 ||
    fail "$REPOSITORY has no commit or branch $1"
  git -C "$repository" checkout --quiet FETCH_HEAD -- "dist/apple/$FRAMEWORK" >&2 ||
    fail "$1 has no dist/apple/$FRAMEWORK"
  mv "$repository/dist/apple/$FRAMEWORK" "$2/$FRAMEWORK"
  git -C "$repository" rev-parse FETCH_HEAD
}

install_from() {
  rm -rf "${VENDOR_DIR:?}/$FRAMEWORK"
  cp -R "$1/$FRAMEWORK" "$VENDOR_DIR/$FRAMEWORK"
}

case "${1:-}" in
  "")
    work_dir="$(mktemp -d)"
    trap 'rm -rf "$work_dir"' EXIT
    commit="$(locked commit)"
    download "$commit" "$work_dir" > /dev/null
    check "$work_dir"
    install_from "$work_dir"
    echo "Installed crane-mock ${commit:0:7}."
    ;;

  --check)
    check "$VENDOR_DIR"
    commit="$(locked commit)"
    echo "Vendor holds crane-mock ${commit:0:7}."
    ;;

  --update)
    work_dir="$(mktemp -d)"
    trap 'rm -rf "$work_dir"' EXIT
    commit="$(download "${2:-main}" "$work_dir")"
    {
      echo "# The engine in $FRAMEWORK. scripts/sync-crane-mock.sh installs it, checks it and writes this file."
      echo "commit $commit"
      (cd "$work_dir" && framework_files . | tr '\n' '\0' | xargs -0 shasum -a 256)
    } > "$LOCK_FILE"
    install_from "$work_dir"
    echo "Installed crane-mock ${commit:0:7} and named it in $LOCK_FILE."
    ;;

  --local)
    checkout="${2:-${CRANE_MOCK_DIR:-$ROOT_DIR/../../crane-mock}}"
    [[ -d "$checkout/dist/apple/$FRAMEWORK" ]] ||
      fail "$checkout has no build. Run ./scripts/build-dist.sh there first"
    (cd "$checkout/dist" && shasum -a 256 --check --quiet SHA256SUMS) >&2 ||
      fail "the build in $checkout/dist is not the one its SHA256SUMS describes"
    install_from "$checkout/dist/apple"
    echo "Installed the engine built in $checkout. Commit it only if --check passes."
    ;;

  -h | --help)
    usage
    ;;

  *)
    usage >&2
    exit 1
    ;;
esac
