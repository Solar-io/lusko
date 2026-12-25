#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Solar-io
#
# lusko-brand-bundle.sh — rename the app in the STAGED bundle's permission
# prompts (docs/lusko/BRANDING.md §1, "TCC usage descriptions").
#
#   ./Tools/lusko-brand-bundle.sh <staged .app>
#
# Called by one LUSKO: line in build.sh, after Info.plist and the *.lproj
# folders are copied into the stage and before the bundle is signed. The prompt
# TITLE already says Lusko (it comes from CFBundleName); the BODY is the
# NS*UsageDescription text, which upstream writes as "Vorssaint uses…" in
# Resources/Info.plist (English) and in 14 Resources/<lang>.lproj/InfoPlist.strings.
#
# Rewriting the staged copies instead of the sources keeps 150-odd upstream
# lines untouched, and it follows upstream's wording whenever they change it.
# An en.lproj/InfoPlist.strings of ours was the other option; it would only
# have covered English and would freeze upstream's English text in our file.
#
# Only *UsageDescription values are touched. NSHumanReadableCopyright
# (it credits Vorssaint, set in Info.plist itself) is left as it is. Every one of these texts
# names the app in the nominative, so a plain swap is grammatical in all 15
# languages (checked 2026-10-10; LuskoBranding.grammar covers the inflected
# forms in the Swift tables, and none occur here).
#
# Exits non-zero if any usage description still says Vorssaint afterwards, so
# a new wording upstream that this misses fails the build instead of shipping.
set -euo pipefail

BUNDLE="${1:?usage: lusko-brand-bundle.sh <staged .app>}"
PLIST="$BUNDLE/Contents/Info.plist"
[ -f "$PLIST" ] || { echo "✗ lusko-brand-bundle: no Info.plist in $BUNDLE" >&2; exit 1; }

FROM="Vorssaint"
TO="Lusko"
rewritten=0

# Info.plist: the English (development region) text.
while IFS= read -r key; do
    value="$(/usr/libexec/PlistBuddy -c "Print :$key" "$PLIST")"
    case "$value" in
        *"$FROM"*)
            /usr/bin/plutil -replace "$key" -string "${value//$FROM/$TO}" "$PLIST"
            rewritten=$((rewritten + 1))
            ;;
    esac
done < <(/usr/bin/plutil -convert xml1 -o - "$PLIST" \
    | sed -nE 's|^[[:space:]]*<key>(NS[A-Za-z]*UsageDescription)</key>[[:space:]]*$|\1|p')

# <lang>.lproj/InfoPlist.strings: one `"Key" = "text";` per line, UTF-8.
for strings in "$BUNDLE"/Contents/Resources/*.lproj/InfoPlist.strings; do
    [ -f "$strings" ] || continue
    before="$(grep -cE "^\"NS[A-Za-z]*UsageDescription\" = .*$FROM" "$strings" || true)"
    [ "$before" -gt 0 ] || continue
    sed -i '' -E "/^\"NS[A-Za-z]*UsageDescription\" = /s/$FROM/$TO/g" "$strings"
    rewritten=$((rewritten + before))
done

left="$( { /usr/bin/plutil -convert xml1 -o - "$PLIST" \
            | grep -A1 -E '<key>NS[A-Za-z]*UsageDescription</key>' | grep -c "$FROM" || true; } )"
for strings in "$BUNDLE"/Contents/Resources/*.lproj/InfoPlist.strings; do
    [ -f "$strings" ] || continue
    n="$(grep -cE "^\"NS[A-Za-z]*UsageDescription\" = .*$FROM" "$strings" || true)"
    left=$((left + n))
done
if [ "$left" -ne 0 ]; then
    echo "✗ lusko-brand-bundle: $left usage description(s) still say $FROM" >&2
    exit 1
fi
echo "  rebranded $rewritten permission prompt text(s) to $TO"

# Float's AppleScript dictionary rides the same stage hook, so build.sh needs no
# second line (Tools/lusko-scripting-bundle.sh).
"$(dirname "${BASH_SOURCE[0]}")/lusko-scripting-bundle.sh" "$BUNDLE"

# Strike's typo table and its licence notice (WP-W WPW-8): same hook, so build.sh needs no extra line.
"$(dirname "${BASH_SOURCE[0]}")/lusko-writer-bundle.sh" "$BUNDLE"

# Float's Raycast extension source (installed from Float settings).
"$(dirname "${BASH_SOURCE[0]}")/lusko-raycast-bundle.sh" "$BUNDLE"
