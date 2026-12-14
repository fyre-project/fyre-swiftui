#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

export FYRE_TCK_DIR="${FYRE_TCK_DIR:-$(cd "${REPO_ROOT}/.." && pwd)/fyre-tck}"

if [[ ! -f "${FYRE_TCK_DIR}/fixtures/wire/manifest.json" ]]; then
  echo "error: fyre-tck fixtures not found at ${FYRE_TCK_DIR}/fixtures/wire/manifest.json" >&2
  exit 1
fi

echo "==> Running fyre-swiftui TCK adapter against ${FYRE_TCK_DIR}"
cd "${REPO_ROOT}"
swift test --filter FyreTCKTests
