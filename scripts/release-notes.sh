#!/usr/bin/env bash
# Prints what CHANGELOG.md says about a version, for example `./scripts/release-notes.sh 0.1.0`.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

version="${1:?"Name a version, for example 0.1.0"}"
# There are no patch releases: every fix waits for the next version.
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.0$ ]]; then
  echo "error: a version is two numbers and a 0, for example 0.2.0, and this is $version" >&2
  exit 1
fi
notes="$(awk -v version="$version" '/^## / { inside = ($2 == version); next } inside' CHANGELOG.md)"
if [[ -z "${notes//[[:space:]]/}" ]]; then
  echo "error: CHANGELOG.md has no section for $version" >&2
  exit 1
fi
echo "$notes"
