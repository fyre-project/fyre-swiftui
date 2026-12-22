#!/usr/bin/env bash
# The conformance tests. The runner in fyre-tck starts this script and names its own fixtures in FYRE_TCK_DIR.
# Without that, the tests use the copy that comes with them.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
echo "==> Checking fyre-swiftui against the fixtures in ${FYRE_TCK_DIR:-Tests/FyreTCKTests/fyre-tck}"
swift test --filter FyreTCKTests
