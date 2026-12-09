#!/bin/sh
# Build and test a copy of the working tree with no local package paths.
#
# This is a pre-release check, not the normal edit loop. It copies the tree to a
# temporary directory, excludes build products, resolves dependencies from a
# fresh scratch path, and runs the version and ecosystem checks there.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/modedit-clean.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

DEST="$TMP/ModEdit"
SCRATCH="$TMP/scratch"
mkdir -p "$DEST"

rsync -a \
    --exclude '.git' \
    --exclude '.build' \
    --exclude 'dist' \
    --exclude 'iPad/DerivedData' \
    --exclude '.swiftpm' \
    --exclude 'Packages' \
    --exclude '__pycache__' \
    "$ROOT/" "$DEST/"

cd "$DEST"
echo "Clean checkout: $DEST"

scripts/version.sh check
scripts/verify-ecosystem-versions.sh
python3 scripts/verify-core-boundary.py
python3 scripts/editor-capabilities.py --check

swift package resolve --scratch-path "$SCRATCH"
# Resolution must reproduce the committed lock, not silently upgrade it.
if ! cmp -s "$ROOT/Package.resolved" Package.resolved; then
    echo "Fresh resolution changed Package.resolved; review and commit the lock first." >&2
    diff -u "$ROOT/Package.resolved" Package.resolved || true
    exit 1
fi
swift build --force-resolved-versions --jobs 2 --scratch-path "$SCRATCH"
swift test --force-resolved-versions --jobs 2 --scratch-path "$SCRATCH"

echo "Clean checkout passed."
