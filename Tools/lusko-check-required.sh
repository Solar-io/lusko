#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Solar-io
#
# lusko-check-required.sh <Lusko.app> — assert the bundle contains everything listed in
# Tools/lusko-required-helpers.txt (override the list with LUSKO_REQUIRED_LIST for tests).
# Prints every missing item, then exits 1. Never warns-and-continues.
set -uo pipefail
APP="${1:?usage: lusko-check-required.sh <Lusko.app>}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIST="${LUSKO_REQUIRED_LIST:-$HERE/lusko-required-helpers.txt}"
[ -d "$APP/Contents" ] || { echo "lusko-check-required: $APP is not an app bundle" >&2; exit 1; }
[ -f "$LIST" ] || { echo "lusko-check-required: no required list at $LIST" >&2; exit 1; }
checked=0; missing=0
while read -r kind path needle; do
  case "$kind" in ''|'#'*) continue ;; esac
  checked=$((checked + 1))
  full="$APP/$path"
  case "$kind" in
    exec) if [ -f "$full" ] && [ -x "$full" ] && [ -s "$full" ]; then :; else echo "  MISSING exec: $path" >&2; missing=$((missing + 1)); fi ;;
    file) if [ -f "$full" ] && [ -s "$full" ]; then :; else echo "  MISSING file: $path" >&2; missing=$((missing + 1)); fi ;;
    dir)  if [ -d "$full" ] && [ -n "$(find "$full" -type f -print -quit 2>/dev/null)" ]; then :; else echo "  MISSING dir:  $path" >&2; missing=$((missing + 1)); fi ;;
    sym)  if [ -f "$full" ] && LC_ALL=C grep -aq -- "$needle" "$full"; then :; else echo "  MISSING link: $path does not contain '$needle'" >&2; missing=$((missing + 1)); fi ;;
    *) echo "lusko-check-required: unknown kind '$kind' in $LIST" >&2; exit 1 ;;
  esac
done < "$LIST"
[ "$checked" -gt 0 ] || { echo "lusko-check-required: the required list is empty" >&2; exit 1; }
if [ "$missing" -gt 0 ]; then
  echo "lusko-check-required: $missing of $checked required items missing from $APP" >&2
  exit 1
fi
echo "lusko-check-required: all $checked required items present in $APP"
