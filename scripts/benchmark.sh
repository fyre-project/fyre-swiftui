#!/usr/bin/env bash
# Checks how long parsing and updating a page take, in a release build. `swift test` skips these limits, because
# they only mean something on a Mac that has nothing else to do.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

FYRE_BENCHMARK=1 swift test -c release --filter PerformanceAndFrameworkConformanceTests
