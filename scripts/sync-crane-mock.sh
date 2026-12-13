#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOCAL_XCFRAMEWORK="${CRANE_MOCK_DIR:-$ROOT_DIR/../crane-mock}/dist/apple/CraneMock.xcframework"
DEST_DIR="$ROOT_DIR/Vendor"
DEST_XCFRAMEWORK="$DEST_DIR/CraneMock.xcframework"
RELEASE_TAG="${CRANE_MOCK_VERSION:-latest}"
GITHUB_REPO="${CRANE_MOCK_REPO:-fyre-project/crane-mock}"

mkdir -p "$DEST_DIR"

if [[ -d "$LOCAL_XCFRAMEWORK" ]]; then
  echo "Syncing CraneMock.xcframework from local sibling checkout: $LOCAL_XCFRAMEWORK"
  rm -rf "$DEST_XCFRAMEWORK"
  cp -R "$LOCAL_XCFRAMEWORK" "$DEST_XCFRAMEWORK"
  echo "Synced -> $DEST_XCFRAMEWORK"
  exit 0
fi

echo "Local sibling $LOCAL_XCFRAMEWORK not found; downloading from GitHub Releases ($GITHUB_REPO @ $RELEASE_TAG)..."
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

ARCHIVE="$TMP_DIR/CraneMock.xcframework.tar.gz"
if [[ "$RELEASE_TAG" == "latest" ]]; then
  DOWNLOAD_URL="https://github.com/$GITHUB_REPO/releases/latest/download/CraneMock.xcframework.tar.gz"
else
  DOWNLOAD_URL="https://github.com/$GITHUB_REPO/releases/download/$RELEASE_TAG/CraneMock.xcframework.tar.gz"
fi

if ! curl -fsSL "$DOWNLOAD_URL" -o "$ARCHIVE"; then
  # Fallback to zip asset if tar.gz is not published
  ARCHIVE_ZIP="$TMP_DIR/CraneMock.xcframework.zip"
  ZIP_URL="${DOWNLOAD_URL%.tar.gz}.zip"
  curl -fsSL "$ZIP_URL" -o "$ARCHIVE_ZIP"
  unzip -q "$ARCHIVE_ZIP" -d "$TMP_DIR/extracted"
else
  mkdir -p "$TMP_DIR/extracted"
  tar -xzf "$ARCHIVE" -C "$TMP_DIR/extracted"
fi

EXTRACTED_XCF="$(find "$TMP_DIR/extracted" -maxdepth 3 -type d -name 'CraneMock.xcframework' | head -n 1)"
if [[ -z "$EXTRACTED_XCF" || ! -d "$EXTRACTED_XCF" ]]; then
  echo "error: CraneMock.xcframework not found in downloaded release archive" >&2
  exit 1
fi

rm -rf "$DEST_XCFRAMEWORK"
cp -R "$EXTRACTED_XCF" "$DEST_XCFRAMEWORK"
echo "Downloaded and installed -> $DEST_XCFRAMEWORK"
