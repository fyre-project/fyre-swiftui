#!/usr/bin/env bash
# Installs the Crane engine this package links, and checks that it is the one Vendor/CraneMock.lock names.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VENDOR_DIR="$ROOT_DIR/Vendor"
LOCK_FILE="$VENDOR_DIR/CraneMock.lock"
FRAMEWORK="CraneMock.xcframework"
ARCHIVE="$FRAMEWORK.zip"
REPOSITORY="https://github.com/fyre-project/crane-mock"

usage() {
  cat <<'EOF'
Usage:
  ./scripts/sync-crane-mock.sh                  Install the release named in Vendor/CraneMock.lock
  ./scripts/sync-crane-mock.sh --check          Check that Vendor holds exactly that release
  ./scripts/sync-crane-mock.sh --update v0.4.0  Install another release and name it in the lock file
  ./scripts/sync-crane-mock.sh --local [dir]    Install your own build from a crane-mock checkout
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

# The commit of release $1. An annotated tag is an object of its own: the line that ends in ^{} is its commit.
commit_of() {
  git ls-remote "$REPOSITORY.git" "refs/tags/$1" "refs/tags/$1^{}" | tail -n 1 | cut -f 1
}

# Downloads the archive of release $1 into directory $2.
download() {
  curl -fsSL "$REPOSITORY/releases/download/$1/$ARCHIVE" -o "$2/$ARCHIVE" ||
    fail "$REPOSITORY has no $ARCHIVE in release $1"
}

install_from() {
  rm -rf "${VENDOR_DIR:?}/$FRAMEWORK"
  cp -R "$1/$FRAMEWORK" "$VENDOR_DIR/$FRAMEWORK"
}

case "${1:-}" in
  "")
    work_dir="$(mktemp -d)"
    trap 'rm -rf "$work_dir"' EXIT
    version="$(locked version)"
    commit="$(commit_of "$version")"
    [[ "$commit" == "$(locked commit)" ]] ||
      fail "release $version is commit $commit, and $LOCK_FILE names $(locked commit)"
    download "$version" "$work_dir"
    (cd "$work_dir" && locked_checksums | grep "  $ARCHIVE$" | shasum -a 256 --check --quiet -) >&2 ||
      fail "$ARCHIVE in release $version is not the file that $LOCK_FILE names"
    unzip -q "$work_dir/$ARCHIVE" -d "$work_dir"
    check "$work_dir"
    install_from "$work_dir"
    echo "Installed crane-mock $version."
    ;;

  --check)
    check "$VENDOR_DIR"
    echo "Vendor holds crane-mock $(locked version)."
    ;;

  --update)
    version="${2:?"Name a release, for example v0.4.0"}"
    work_dir="$(mktemp -d)"
    trap 'rm -rf "$work_dir"' EXIT
    commit="$(commit_of "$version")"
    [[ -n "$commit" ]] || fail "$REPOSITORY has no tag $version"
    download "$version" "$work_dir"
    unzip -q "$work_dir/$ARCHIVE" -d "$work_dir"
    {
      echo "# The engine in $FRAMEWORK. scripts/sync-crane-mock.sh installs it, checks it and writes this file."
      echo "version $version"
      echo "commit $commit"
      (cd "$work_dir" && shasum -a 256 "$ARCHIVE" && framework_files . | tr '\n' '\0' | xargs -0 shasum -a 256)
    } > "$LOCK_FILE"
    install_from "$work_dir"
    echo "Installed crane-mock $version and named it in $LOCK_FILE."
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
