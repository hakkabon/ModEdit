#!/bin/sh
# Runs opt-in release benchmarks for large buffers, LaTeX stages or window editing latency.
#
# The benchmark is a Swift Testing suite that stays disabled during normal
# `swift test` runs, so it never slows down CI by accident.
#
# Usage: scripts/benchmark-large-files.sh [large-files|latex|editing-loop]
set -eu
cd "$(dirname "$0")/.."

case "${1:-large-files}" in
    large-files) suite=LargeFileBenchmark ;;
    editing-loop) suite=measureWindowEditingLoop ;;
    latex) suite=LaTeXEditingBenchmarkTests ;;
    *) echo "Usage: $0 [large-files|latex|editing-loop]" >&2; exit 2 ;;
esac
MODEDIT_BENCHMARK=1 swift test -c release --filter "$suite"
