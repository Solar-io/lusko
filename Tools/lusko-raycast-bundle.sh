#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Solar-io
#
# lusko-raycast-bundle.sh — put Float's Raycast extension source into the STAGED
# bundle (Contents/Resources/raycast-extension) so Settings can install it.
#
#   ./Tools/lusko-raycast-bundle.sh <staged .app>
#
# Called by Tools/lusko-brand-bundle.sh, after the scripting bundle step. Source
# only: node_modules, dist, tests and .DS_Store are left out (npm install builds
# node_modules on the user's Mac when they press Install). Nothing in
# build.sh or upstream's files is edited.
set -euo pipefail

BUNDLE="${1:?usage: lusko-raycast-bundle.sh <staged .app>}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$HERE/integrations/raycast-lusko-float"
DST="$BUNDLE/Contents/Resources/raycast-extension"

[ -f "$SRC/package.json" ] || { echo "✗ lusko-raycast-bundle: missing $SRC/package.json" >&2; exit 1; }
# The install runs `npm ci`, which needs the committed lockfile (integrity hashes).
# No lockfile = unpinned dependencies, so the build stops here.
[ -f "$SRC/package-lock.json" ] || { echo "✗ lusko-raycast-bundle: missing $SRC/package-lock.json (run npm install --package-lock-only --ignore-scripts there and commit it)" >&2; exit 1; }
mkdir -p "$BUNDLE/Contents/Resources"

rm -rf "$DST"
mkdir -p "$DST"
/usr/bin/rsync -a --exclude node_modules --exclude dist --exclude tests --exclude .DS_Store \
    "$SRC/" "$DST/"
[ -f "$DST/package.json" ] && [ -f "$DST/package-lock.json" ] && [ -d "$DST/src" ] \
    || { echo "✗ lusko-raycast-bundle: bundled extension is incomplete" >&2; exit 1; }
echo "  Raycast extension source bundled ($(find "$DST" -type f | wc -l | tr -d ' ') files)"
