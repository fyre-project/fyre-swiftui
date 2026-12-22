#!/usr/bin/env bash
# Checks the Swift code with SwiftLint and the rules in .swiftlint.yml. `--fix` repairs what SwiftLint can repair.
# Everybody uses the same version of SwiftLint, so everybody gets the same result. It is kept in .build.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

VERSION="0.65.1"
CHECKSUM="c1e429b0599cf1b516f369a2d9ec04eaf0e436f3c12b637df8851fa52ff694d0"

swiftlint=".build/swiftlint-$VERSION/swiftlint"
if [[ ! -x "$swiftlint" ]]; then
  work_dir="$(mktemp -d)"
  trap 'rm -rf "$work_dir"' EXIT
  archive="$work_dir/swiftlint.zip"
  curl -fsSL "https://github.com/realm/SwiftLint/releases/download/$VERSION/portable_swiftlint.zip" -o "$archive"
  echo "$CHECKSUM  $archive" | shasum -a 256 --check --quiet -
  mkdir -p "$(dirname "$swiftlint")"
  unzip -q -o "$archive" swiftlint -d "$(dirname "$swiftlint")"
fi

if [[ "${1:-}" == "--fix" ]]; then
  "$swiftlint" lint --fix --quiet
fi
"$swiftlint" lint --strict --quiet
echo "SwiftLint $VERSION has nothing to report."
