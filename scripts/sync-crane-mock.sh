#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST_DIR="$ROOT_DIR/Vendor"
DEST_XCFRAMEWORK="$DEST_DIR/CraneMock.xcframework"
RELEASE_TAG="${CRANE_MOCK_VERSION:-v0.3.0}"
GITHUB_REPO="${CRANE_MOCK_REPO:-fyre-project/crane-mock}"

sha256_file() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    echo "error: neither shasum nor sha256sum is available for SHA256 verification" >&2
    exit 1
  fi
}

verify_dist_checksums() {
  local dist_dir="$1"
  local sums_file="$dist_dir/SHA256SUMS"
  if [[ ! -f "$sums_file" ]]; then
    echo "error: missing $sums_file — refusing to install unverified CraneMock artifacts" >&2
    exit 1
  fi
  local checked=0
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    local expected rel_path
    expected="$(awk '{print $1}' <<<"$line")"
    rel_path="$(awk '{print $2}' <<<"$line")"
    case "$rel_path" in
      ./apple/CraneMock.xcframework/*|apple/CraneMock.xcframework/*|./include/crane_mock.h|include/crane_mock.h)
        local target="$dist_dir/${rel_path#./}"
        if [[ ! -f "$target" ]]; then
          echo "error: expected artifact missing: $target" >&2
          exit 1
        fi
        local actual
        actual="$(sha256_file "$target")"
        if [[ "$actual" != "$expected" ]]; then
          echo "error: SHA-256 mismatch for $rel_path" >&2
          echo "  expected: $expected" >&2
          echo "  actual:   $actual" >&2
          exit 1
        fi
        checked=$((checked + 1))
        ;;
    esac
  done < "$sums_file"
  if [[ "$checked" -eq 0 ]]; then
    echo "error: no CraneMock.xcframework or crane_mock.h entries verified in $sums_file" >&2
    exit 1
  fi
  echo "Verified SHA-256 checksums for $checked Apple/header artifacts."
}

find_local_dist() {
  local candidates=()
  if [[ -n "${CRANE_MOCK_DIR:-}" ]]; then
    candidates+=("${CRANE_MOCK_DIR}/dist")
  fi
  candidates+=(
    "$ROOT_DIR/../../crane-mock/dist"
    "$ROOT_DIR/../../../crane-mock/dist"
    "$ROOT_DIR/../crane-mock/dist"
  )
  for dir in "${candidates[@]}"; do
    if [[ -d "$dir/apple/CraneMock.xcframework" ]]; then
      (cd "$dir" && pwd)
      return 0
    fi
  done
  return 1
}

mkdir -p "$DEST_DIR"

if LOCAL_DIST="$(find_local_dist)"; then
  LOCAL_XCFRAMEWORK="$LOCAL_DIST/apple/CraneMock.xcframework"
  echo "Syncing CraneMock.xcframework from local checkout: $LOCAL_XCFRAMEWORK"
  verify_dist_checksums "$LOCAL_DIST"
  rm -rf "$DEST_XCFRAMEWORK"
  cp -R "$LOCAL_XCFRAMEWORK" "$DEST_XCFRAMEWORK"
  if [[ -f "$LOCAL_DIST/include/crane_mock.h" ]]; then
    for header_dir in "$DEST_XCFRAMEWORK"/*/Headers; do
      if [[ -d "$header_dir" ]]; then
        cp "$LOCAL_DIST/include/crane_mock.h" "$header_dir/crane_mock.h"
      fi
    done
  fi
  echo "Synced verified CraneMock.xcframework -> $DEST_XCFRAMEWORK"
  exit 0
fi

echo "Local crane-mock/dist not found; downloading pinned release ($GITHUB_REPO @ $RELEASE_TAG)..."
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

BASE_URL="https://github.com/$GITHUB_REPO/releases/download/$RELEASE_TAG"
SUMS_FILE="$TMP_DIR/SHA256SUMS"
curl -fsSL "$BASE_URL/SHA256SUMS" -o "$SUMS_FILE"

ARCHIVE_NAME="CraneMock.xcframework.tar.gz"
ARCHIVE="$TMP_DIR/$ARCHIVE_NAME"
if ! curl -fsSL "$BASE_URL/$ARCHIVE_NAME" -o "$ARCHIVE"; then
  ARCHIVE_NAME="CraneMock.xcframework.zip"
  ARCHIVE="$TMP_DIR/$ARCHIVE_NAME"
  curl -fsSL "$BASE_URL/$ARCHIVE_NAME" -o "$ARCHIVE"
fi

EXPECTED_ARCHIVE_SHA="$(awk -v name="$ARCHIVE_NAME" '$2 == name || $2 == "./" name {print $1; exit}' "$SUMS_FILE")"
if [[ -z "$EXPECTED_ARCHIVE_SHA" ]]; then
  echo "error: SHA256SUMS does not contain checksum for $ARCHIVE_NAME — refusing unverified download" >&2
  exit 1
fi
ACTUAL_ARCHIVE_SHA="$(sha256_file "$ARCHIVE")"
if [[ "$ACTUAL_ARCHIVE_SHA" != "$EXPECTED_ARCHIVE_SHA" ]]; then
  echo "error: SHA-256 mismatch for downloaded $ARCHIVE_NAME" >&2
  exit 1
fi

mkdir -p "$TMP_DIR/extracted"
if [[ "$ARCHIVE_NAME" == *.tar.gz ]]; then
  tar -xzf "$ARCHIVE" -C "$TMP_DIR/extracted"
else
  unzip -q "$ARCHIVE" -d "$TMP_DIR/extracted"
fi

EXTRACTED_XCF="$(find "$TMP_DIR/extracted" -maxdepth 3 -type d -name 'CraneMock.xcframework' | head -n 1)"
if [[ -z "$EXTRACTED_XCF" || ! -d "$EXTRACTED_XCF" ]]; then
  echo "error: CraneMock.xcframework not found in downloaded release archive" >&2
  exit 1
fi

rm -rf "$DEST_XCFRAMEWORK"
cp -R "$EXTRACTED_XCF" "$DEST_XCFRAMEWORK"
echo "Downloaded, SHA-256 verified, and installed -> $DEST_XCFRAMEWORK"
