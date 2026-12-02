#!/bin/sh
# Runs opt-in release benchmarks for large buffers or LaTeX editing stages.
#
# The benchmark is a Swift Testing suite that stays disabled during normal
# `swift test` runs, so it never slows down CI by accident.
#
# Usage: scripts/benchmark-large-files.sh [large-files|latex]
set -eu
cd "$(dirname "$0")/.."

case "${1:-large-files}" in
    large-files) suite=LargeFileBenchmark ;;
    latex) suite=LaTeXEditingBenchmarkTests ;;
    *) echo "Usage: $0 [large-files|latex]" >&2; exit 2 ;;
esac
MODEDIT_BENCHMARK=1 swift test -c release --filter "$suite"
