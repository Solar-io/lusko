#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Lusko
#
# I8.0 acceptance (docs/plans/LUSKO_FLASH_SHRINK_DESIGN.md §7): the e2fsprogs build and its packaging.
# Needs the built helpers (Tools/lusko-build-e2fsprogs.sh); without them it exits 77 (nothing was
# checked), so a machine that cannot build never reports a green it did not earn.
set -uo pipefail
[ -n "${LUSKO_TRACE:-}" ] && set -x
cd "$(dirname "$0")/.."
ROOT="$PWD"
BIN="$ROOT/Vendor/build-e2fsprogs/bin"
HELPER="$ROOT/Tools/lusko-e2fs-helper.sh"
T="$(mktemp -d)"
trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
checks=0; failed=0
ok()   { checks=$((checks + 1)); }
fail() { checks=$((checks + 1)); failed=$((failed + 1)); echo "  FAIL: $*" >&2; }
[ -f "$ROOT/Vendor/build-e2fsprogs/.complete" ] || { echo "SKIP: e2fsprogs not built (Tools/lusko-build-e2fsprogs.sh)"; exit 77; }

# Every built binary links libSystem only, and is arm64 only (the app has no x86_64 slice).
for n in e2fsck resize2fs mke2fs debugfs; do
  extra="$(otool -L "$BIN/$n" | tail -n +2 | awk '{print $1}' | grep -v '^/usr/lib/libSystem.B.dylib$' || true)"
  [ -z "$extra" ] && ok || fail "$n links $extra"
  [ "$(lipo -archs "$BIN/$n")" = "arm64" ] && ok || fail "$n archs: $(lipo -archs "$BIN/$n")"
done
for n in e2fsck resize2fs; do
  "$BIN/$n" -V </dev/null >"$T/v.txt" 2>&1; v="$(head -1 "$T/v.txt")"; [[ "$v" == *1.47.4* ]] && ok || fail "$n -V is not 1.47.4"
done

mkbundle() {
  mkdir -p "$1/Contents"  # no main executable: exec'ing a helper inside a bundle whose "executable" is a copied platform binary stalls in dyld
  cat > "$1/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>cloud.noet.lusko.test</string>
<key>CFBundlePackageType</key><string>APPL</string></dict></plist>
EOF
}

# stage-sign: both helpers, signed with their own identifiers; test-only tools are not staged.
mkbundle "$T/App.app"
"$HELPER" stage-sign "$T/App.app" >/dev/null 2>&1 && ok || fail "stage-sign failed"
for n in e2fsck resize2fs; do
  [ -x "$T/App.app/Contents/Helpers/e2fs/$n" ] && ok || fail "$n not staged"
  ident="$(/usr/bin/codesign -dv "$T/App.app/Contents/Helpers/e2fs/$n" 2>&1)"; grep -q "^Identifier=cloud.noet.lusko.test.$n\$" <<<"$ident" && ok || fail "$n identifier wrong"
  /usr/bin/codesign --verify --strict "$T/App.app/Contents/Helpers/e2fs/$n" 2>/dev/null && ok || fail "$n signature invalid"
  perl -e 'alarm 60; exec @ARGV' "$T/App.app/Contents/Helpers/e2fs/$n" -V </dev/null >"$T/v.txt" 2>&1; v="$(head -1 "$T/v.txt")"; [[ "$v" == *1.47.4* ]] && ok || fail "signed $n no longer runs"
done
for n in mke2fs debugfs; do
  [ ! -e "$T/App.app/Contents/Helpers/e2fs/$n" ] && ok || fail "test-only $n was staged"
done
[ -s "$T/App.app/Contents/Resources/Licenses/e2fsprogs/NOTICE" ] && ok || fail "NOTICE not staged"
grep -q "GNU GENERAL PUBLIC LICENSE" "$T/App.app/Contents/Resources/Licenses/e2fsprogs/NOTICE" && ok || fail "NOTICE lacks the GPL text"

# An ad-hoc staged bundle is NOT notarizable: the check must refuse (exit 3).
"$HELPER" check-notarizable "$T/App.app" >/dev/null 2>&1; rc=$?
[ $rc -eq 3 ] && ok || fail "check-notarizable accepted an ad-hoc bundle (exit $rc)"

# A helper that no longer matches its recorded checksum is refused (exit 3), never staged.
cp -R "$ROOT/Vendor/build-e2fsprogs" "$T/tampered"
printf 'x' >> "$T/tampered/bin/resize2fs"
mkbundle "$T/B.app"
LUSKO_E2FS_OUT="$T/tampered" "$HELPER" stage-sign "$T/B.app" >/dev/null 2>&1; rc=$?
[ $rc -eq 3 ] && [ ! -e "$T/B.app/Contents/Helpers/e2fs/resize2fs" ] && ok || fail "tampered build staged (exit $rc)"

# No build at all: warn, exit 0, stage nothing (that absence is the 'unavailable' signal).
mkbundle "$T/C.app"
out="$(LUSKO_E2FS_OUT="$T/none" "$HELPER" stage-sign "$T/C.app" 2>&1)"; rc=$?
[ $rc -eq 0 ] && [ ! -e "$T/C.app/Contents/Helpers/e2fs" ] && grep -q 'not built' <<<"$out" && ok || fail "absent build handling (exit $rc): $out"

echo "LuskoE2fsHelperTests: $checks checks, $failed failed"
[ "$failed" -eq 0 ] && [ "$checks" -eq 26 ]
