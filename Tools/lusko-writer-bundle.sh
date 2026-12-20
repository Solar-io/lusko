#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Solar-io
#
# lusko-writer-bundle.sh: puts Strike's data files into the STAGED bundle (WP-W WPW-8).
#
#   ./Tools/lusko-writer-bundle.sh <staged .app>
#
# Called by Tools/lusko-brand-bundle.sh, which build.sh already runs after Info.plist is copied into the stage and before
# the bundle is signed, so build.sh needs no extra line. Copies Resources/Writer/* (the typo table, its supplement and the
# attribution notice) to Contents/Resources/Writer/, and the notice also to Contents/Resources/Licenses/writer/.
# Exits non-zero if the table is missing or empty: a Strike that silently lost its table would still "work".
set -euo pipefail

BUNDLE="${1:?usage: lusko-writer-bundle.sh <staged .app>}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$HERE/Resources/Writer"
DST="$BUNDLE/Contents/Resources/Writer"

[ -s "$SRC/typo-corrections.tsv" ] || { echo "✗ lusko-writer-bundle: $SRC/typo-corrections.tsv is missing or empty" >&2; exit 1; }
[ -s "$SRC/typo-corrections-NOTICE.txt" ] || { echo "✗ lusko-writer-bundle: the typo table's licence notice is missing" >&2; exit 1; }

mkdir -p "$DST" "$BUNDLE/Contents/Resources/Licenses/writer"
cp "$SRC"/typo-corrections.tsv "$SRC"/typo-corrections-extra.tsv "$SRC"/typo-corrections-NOTICE.txt "$DST/"
cp "$SRC/typo-corrections-NOTICE.txt" "$BUNDLE/Contents/Resources/Licenses/writer/typo-corrections-NOTICE.txt"
echo "  Strike typo table staged ($(grep -vc '^#' "$SRC/typo-corrections.tsv") entries) with its attribution notice"
