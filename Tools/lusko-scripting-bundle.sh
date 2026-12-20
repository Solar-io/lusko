#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Solar-io
#
# lusko-scripting-bundle.sh — make the STAGED bundle scriptable (Float's
# AppleScript commands).
#
#   ./Tools/lusko-scripting-bundle.sh <staged .app>
#
# Called by Tools/lusko-brand-bundle.sh, which build.sh already runs after
# Info.plist is copied into the stage and before the bundle is signed. That
# keeps this out of upstream's files entirely: Resources/Info.plist and
# build.sh are NOT edited.
#
# Cocoa scripting needs two things in the bundle:
#   1. the dictionary, Contents/Resources/Lusko.sdef (from Resources/Lusko.sdef);
#   2. Info.plist: OSAScriptingDefinition = "Lusko.sdef" (the expected, documented
#      key) and NSAppleScriptEnabled = true.
# The command classes are in Sources/Vorssaint/Lusko/Features/Float/Live/
# LuskoFloatScripting.swift. Nothing here opens a port or reads the network: a
# caller reaches Lusko through Apple Events, and macOS asks the CALLER (Terminal,
# Raycast) for Automation permission the first time.
#
# Exits non-zero if the dictionary is not valid sdef, so a broken edit fails the
# build instead of shipping a Lusko that silently ignores scripts.
set -euo pipefail

BUNDLE="${1:?usage: lusko-scripting-bundle.sh <staged .app>}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLIST="$BUNDLE/Contents/Info.plist"
SDEF_SRC="$HERE/Resources/Lusko.sdef"
SDEF_DST="$BUNDLE/Contents/Resources/Lusko.sdef"

[ -f "$PLIST" ] || { echo "✗ lusko-scripting-bundle: no Info.plist in $BUNDLE" >&2; exit 1; }
[ -f "$SDEF_SRC" ] || { echo "✗ lusko-scripting-bundle: missing $SDEF_SRC" >&2; exit 1; }

/usr/bin/xmllint --noout --dtdvalid /System/Library/DTDs/sdef.dtd "$SDEF_SRC" \
    || { echo "✗ lusko-scripting-bundle: Lusko.sdef is not valid sdef" >&2; exit 1; }

mkdir -p "$BUNDLE/Contents/Resources"
cp "$SDEF_SRC" "$SDEF_DST"
/usr/bin/plutil -replace OSAScriptingDefinition -string "Lusko.sdef" "$PLIST"
/usr/bin/plutil -replace NSAppleScriptEnabled -bool YES "$PLIST"
echo "  scripting dictionary installed (OSAScriptingDefinition = Lusko.sdef)"
