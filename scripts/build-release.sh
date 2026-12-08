#!/bin/sh
# Builds dist/homescreen.koplugin.zip: the plugin folder, ready to unzip into KOReader's
# plugins folder. Usage: scripts/build-release.sh [expected-version]
# With a version (e.g. from a v0.1.0 tag), fails unless _meta.lua says the same.
set -eu

cd "$(dirname "$0")/.."
PLUGIN=homescreen.koplugin
VERSION=$(sed -n 's/^[[:space:]]*version = "\(.*\)".*/\1/p' "$PLUGIN/_meta.lua")

if [ -z "$VERSION" ]; then
    echo "No version found in $PLUGIN/_meta.lua" >&2
    exit 1
fi
if [ $# -gt 0 ] && [ "${1#v}" != "$VERSION" ]; then
    echo "Version mismatch: asked for ${1#v}, but $PLUGIN/_meta.lua says $VERSION" >&2
    exit 1
fi

mkdir -p dist
ZIP="dist/$PLUGIN.zip"
rm -f "$ZIP"
# Only files git tracks, so local leftovers (.DS_Store, *.bak) never ship.
git ls-files -z "$PLUGIN" | xargs -0 zip -q -X "$ZIP"
echo "Built $ZIP (version $VERSION)"
