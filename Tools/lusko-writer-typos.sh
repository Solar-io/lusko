#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Solar-io
#
# WP-W / WPW-8: regenerates Strike's built-in typo table from a permissively licensed word-frequency list.
#
#   Tools/lusko-writer-typos.sh build     # fetch the pinned list, verify its SHA-256, generate candidates, filter, write the table
#   Tools/lusko-writer-typos.sh check     # exit 0 only if the checked-in table matches what `build` would write (up to 25 lines of spell-checker noise)
#
# SOURCE: SymSpell's frequency_dictionary_en_82_765.txt (MIT, https://github.com/wolfgarbe/SymSpell), pinned to a commit and a
# SHA-256 (below); the fetch refuses anything else. It is the intersection of Google Books Ngram counts (CC BY 3.0) and the SCOWL
# spell-checker word lists (permissive), and holds no misspellings, no Wikipedia list and nothing from codespell. The typos are
# generated from it by Tools/lusko-writer-typos-generate.swift (swapped letters, a dropped or doubled letter, a wrong vowel, each
# kept only when the intended word is the single reading) and then filtered by Tools/lusko-writer-typos-filter.swift (it uses
# the macOS spell checker, so it runs on a Mac only). Output:
#   Resources/Writer/typo-corrections.tsv     the table the app ships (copied into the bundle by lusko-writer-bundle.sh)
# The attribution notice Resources/Writer/typo-corrections-NOTICE.txt is written by hand and ships beside it.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMMIT="6b8efd7d5053b68013e0193357a79011aa648ce2"
SHA256="c604e1121e398ae7c7fbf777f11e0a0f2fa66eda932cb9fba1321466cf3acd7b"
URL="https://raw.githubusercontent.com/wolfgarbe/SymSpell/$COMMIT/SymSpell/frequency_dictionary_en_82_765.txt"
OUT="$HERE/Resources/Writer/typo-corrections.tsv"
WORK="${LUSKO_TYPOS_WORK:-${TMPDIR:-/tmp}/lusko-writer-typos}"
mkdir -p "$WORK"

sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

fetch() {
  local file="$WORK/frequency_dictionary_en_82_765.txt"
  if [ ! -f "$file" ] || [ "$(sha "$file")" != "$SHA256" ]; then
    timeout 120 curl -fsSL --max-time 100 "$URL" -o "$file" || { echo "lusko-writer-typos: could not fetch $URL" >&2; exit 3; }
  fi
  [ "$(sha "$file")" = "$SHA256" ] || { echo "lusko-writer-typos: frequency list SHA-256 mismatch (expected $SHA256)" >&2; exit 3; }
  printf '%s' "$file"
}

filter() { # <frequency list> <out>
  local gen="$WORK/generate" bin="$WORK/filter"
  swiftc -O -o "$gen" "$HERE/Tools/lusko-writer-typos-generate.swift" 2>/dev/null || { echo "lusko-writer-typos: could not compile the generator" >&2; exit 4; }
  swiftc -O -o "$bin" "$HERE/Tools/lusko-writer-typos-filter.swift" 2>/dev/null || { echo "lusko-writer-typos: could not compile the filter" >&2; exit 4; }
  "$gen" "$1" "$WORK/candidates.txt"
  "$bin" "$WORK/candidates.txt" /usr/share/dict/words "$2" "$COMMIT" "$SHA256" "$HERE/Tools/lusko-writer-typos-keep.txt"
}

case "${1:-}" in
  build)
    dictionary="$(fetch)"
    mkdir -p "$(dirname "$OUT")"
    filter "$dictionary" "$OUT"
    echo "lusko-writer-typos: wrote $OUT ($(grep -vc '^#' "$OUT") entries)"
    ;;
  check)
    dictionary="$(fetch)"
    filter "$dictionary" "$WORK/check.tsv"
    # The macOS spell checker is part of the filter and its answers can differ by a word or two between runs and machines (a learned
    # word, a dictionary update), so the check allows a handful of differing lines and fails on anything more: a changed source, a
    # changed filter or a changed keep list moves hundreds.
    changed="$(diff <(grep -v '^#' "$WORK/check.tsv") <(grep -v '^#' "$OUT") | grep -c '^[<>]' || true)"
    if [ "${changed:-0}" -le 25 ]; then
      echo "lusko-writer-typos: the checked-in table is current ($changed line(s) differ, of $(grep -vc '^#' "$OUT"))"
    else
      echo "lusko-writer-typos: $OUT differs from a fresh build by $changed lines" >&2; exit 1
    fi
    ;;
  *) echo "usage: lusko-writer-typos.sh build|check" >&2; exit 64 ;;
esac
