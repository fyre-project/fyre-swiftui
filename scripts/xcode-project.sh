#!/usr/bin/env bash
# Writes Example/FyreShowcase/FyreShowcase.xcodeproj from project.yml. `--check` fails if that changes anything.
# Everybody uses the same version of XcodeGen, so everybody gets the same project. It is kept in .build.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

VERSION="2.45.4"
CHECKSUM="090ec29491aad50aec10631bf6e62253fed733c50f3aab0f5ffc86bc170bdbef"
PROJECT="Example/FyreShowcase/FyreShowcase.xcodeproj"

work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

xcodegen=".build/xcodegen-$VERSION"
if [[ ! -d "$xcodegen" ]]; then
  archive="$work_dir/xcodegen.zip"
  curl -fsSL "https://github.com/yonaskolb/XcodeGen/releases/download/$VERSION/xcodegen.zip" -o "$archive"
  echo "$CHECKSUM  $archive" | shasum -a 256 --check --quiet -
  unzip -q "$archive" -d "$work_dir"
  mkdir -p .build
  mv "$work_dir/xcodegen" "$xcodegen"
fi

[[ ! -d "$PROJECT" ]] || cp -R "$PROJECT" "$work_dir/before"
# XcodeGen writes the name of the folder that it is in into the project.
ln -s "$PWD" "$work_dir/fyre-swiftui"
"$xcodegen/bin/xcodegen" generate --quiet --spec "$work_dir/fyre-swiftui/$(dirname "$PROJECT")/project.yml"

if [[ "${1:-}" == "--check" ]]; then
  if ! diff -r "$work_dir/before" "$PROJECT" >&2; then
    echo "error: $PROJECT did not match project.yml and the files it names. It does now, so commit it" >&2
    exit 1
  fi
  echo "$PROJECT matches project.yml."
fi
