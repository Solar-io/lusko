#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Solar-io
#
# WP-H H0 acceptance checks for the rclone helper build and packaging
# (docs/lusko/WPH-CLOUD-MOUNT.md §11, H0 AC1-AC5; mutations in §8 and the H0 as-built note).
# Runs offline: the build script is driven against fixtures, the packaging against a fake
# bundle. Checks that need the real built helper or a Developer ID identity SKIP (and say so)
# when those are absent, so a machine without Go still gets a meaningful pass.
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
T="$(mktemp -d)"
trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
checks=0; skipped=0; failed=0
ok()   { checks=$((checks + 1)); }
fail() { checks=$((checks + 1)); failed=$((failed + 1)); echo "  FAIL: $*" >&2; }
skip() { skipped=$((skipped + 1)); echo "  SKIP: $*"; }
expect_rc() { # <want> <got> <label>
  if [ "$2" -eq "$1" ]; then ok; else fail "$3: exit $2, wanted $1"; fi
}
BUILD="$ROOT/Tools/lusko-build-rclone.sh"
HELPER="$ROOT/Tools/lusko-rclone-helper.sh"

# --- AC1: a source checksum mismatch exits 3 and discards the archive -------------------------
fx="$T/ac1"; mkdir -p "$fx/cache/v-test" "$fx/rclone"
cp "$ROOT/Vendor/rclone/PIN" "$fx/rclone/PIN"
sed -i '' 's/^LUSKO_VERSION=.*/LUSKO_VERSION=v-test/' "$fx/rclone/PIN"
printf 'not a tarball' > "$fx/cache/v-test/rclone-v1.75.1-source.tgz"
out="$(LUSKO_RCLONE_PIN="$fx/rclone/PIN" LUSKO_RCLONE_CACHE="$fx/cache" LUSKO_RCLONE_OUT="$fx/out" "$BUILD" 2>&1)"; rc=$?
expect_rc 3 $rc "AC1 mismatch"
grep -q 'MISMATCH' <<<"$out" && ok || fail "AC1 message lacks MISMATCH: $out"
[ ! -e "$fx/cache/v-test/rclone-v1.75.1-source.tgz" ] && ok || fail "AC1 bad archive was kept"
[ ! -e "$fx/out/.complete" ] && ok || fail "AC1 marked a build complete"
# Control: the same archive with a PIN that DOES match passes the checksum, so the exit-3 above
# is the checksum and not an unrelated failure. (Past the checksum this fixture has no real
# source, so the build stops with something else.)
printf 'not a tarball' > "$fx/cache/v-test/rclone-v1.75.1-source.tgz"
sed -i '' "s/^SOURCE_SHA256=.*/SOURCE_SHA256=$(shasum -a 256 "$fx/cache/v-test/rclone-v1.75.1-source.tgz" | cut -d' ' -f1)/" "$fx/rclone/PIN"
LUSKO_RCLONE_PIN="$fx/rclone/PIN" LUSKO_RCLONE_CACHE="$fx/cache" LUSKO_RCLONE_OUT="$fx/out" "$BUILD" >/dev/null 2>&1; rc=$?
[ $rc -ne 3 ] && [ $rc -ne 0 ] && ok || fail "AC1 control: matching checksum exited $rc"

# --- Portability: no Go => exit 2 with an actionable message, and nothing built ----------------
out="$(PATH=/usr/bin:/bin LUSKO_RCLONE_PIN="$fx/rclone/PIN" LUSKO_RCLONE_CACHE="$fx/cache" LUSKO_RCLONE_OUT="$fx/out" "$BUILD" 2>&1)"; rc=$?
expect_rc 2 $rc "no-Go"
grep -q 'Go is not installed' <<<"$out" && grep -q 'LUSKO_RCLONE_PREBUILT' <<<"$out" && ok || fail "no-Go message not actionable: $out"
[ ! -e "$fx/out/.complete" ] && ok || fail "no-Go build left .complete"

# --- AC3: a module with no licence file fails; an empty licence file does not count -----------
lx="$T/ac3"; mkdir -p "$lx/a" "$lx/b" "$lx/c"
echo MIT > "$lx/a/LICENSE"; echo BSD > "$lx/b/COPYING.txt"; : > "$lx/c/LICENSE"
printf 'example.com/a|v1.0.0|%s\nexample.com/b|v2.0.0|%s\n' "$lx/a" "$lx/b" > "$lx/good"
"$HELPER" collect-licenses "$lx/good" "$lx/out-good" >/dev/null 2>&1; rc=$?
expect_rc 0 $rc "AC3 control (all licensed)"
[ "$(wc -l < "$lx/out-good/MODULES.tsv" | tr -d ' ')" = 2 ] && [ -f "$lx/out-good/example.com/b@v2.0.0/COPYING.txt" ] && ok || fail "AC3 control: notices not collected"
printf 'example.com/a|v1.0.0|%s\nexample.com/c|v3.0.0|%s\n' "$lx/a" "$lx/c" > "$lx/bad"
out="$("$HELPER" collect-licenses "$lx/bad" "$lx/out-bad" 2>&1)"; rc=$?
expect_rc 4 $rc "AC3 missing licence"
grep -q 'example.com/c@v3.0.0' <<<"$out" && ok || fail "AC3 message does not name the module: $out"

# --- Packaging into a fake bundle (independent of Go: the "helper" is a copy of /bin/echo) -----
mkbundle() { # <dir> <bundle id>
  mkdir -p "$1/Contents/MacOS"
  cp /bin/echo "$1/Contents/MacOS/Fake"
  cat > "$1/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>$2</string>
<key>CFBundleExecutable</key><string>Fake</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
EOF
}
px="$T/pkg"; mkdir -p "$px/out/licenses/m@v1"
cp /bin/echo "$px/out/lusko-rclone"; echo MIT > "$px/out/licenses/m@v1/LICENSE"; printf 'm\tv1\t1\n' > "$px/out/licenses/MODULES.tsv"
cp "$ROOT/Vendor/rclone/PIN" "$px/PIN"
printf 'pin=%s\nbinary=%s\n' "$(shasum -a 256 "$px/PIN" | cut -d' ' -f1)" "$(shasum -a 256 "$px/out/lusko-rclone" | cut -d' ' -f1)" > "$px/out/.complete"
export_env() { LUSKO_RCLONE_PIN="$px/PIN" LUSKO_RCLONE_OUT="$px/out" "$@"; }

# AC4: staged + signed helper, bundle verifies --deep --strict
mkbundle "$px/App.app" cloud.test.app
export_env "$HELPER" stage-sign "$px/App.app" "" "" >/dev/null 2>&1; rc=$?
expect_rc 0 $rc "stage-sign"
[ -x "$px/App.app/Contents/Helpers/lusko-rclone" ] && ok || fail "helper not at Contents/Helpers/lusko-rclone"
[ -f "$px/App.app/Contents/Resources/Licenses/rclone/MODULES.tsv" ] && [ -f "$px/App.app/Contents/Resources/Licenses/rclone/m@v1/LICENSE" ] && ok || fail "licences not staged"
sig="$(/usr/bin/codesign -dvv "$px/App.app/Contents/Helpers/lusko-rclone" 2>&1)"
grep -q '^Identifier=cloud.test.app.rclone$' <<<"$sig" && ok || fail "helper identifier is not <bundle id>.rclone"
/usr/bin/codesign --force --sign - "$px/App.app" >/dev/null 2>&1
/usr/bin/codesign --verify --deep --strict "$px/App.app" >/dev/null 2>&1 && ok || fail "AC4 bundle does not verify --deep --strict"
# Tampering with the staged helper after the bundle was sealed must break the same check.
echo x >> "$px/App.app/Contents/Helpers/lusko-rclone"
/usr/bin/codesign --verify --deep --strict "$px/App.app" >/dev/null 2>&1 && fail "AC4 control: tampered helper still verifies" || ok

# Missing helper: warn, exit 0, nothing staged (Cloud Mount is detectably unavailable).
mkbundle "$px/Bare.app" cloud.test.bare
out="$(LUSKO_RCLONE_PIN="$px/PIN" LUSKO_RCLONE_OUT="$px/none" "$HELPER" stage-sign "$px/Bare.app" "" "" 2>&1)"; rc=$?
expect_rc 0 $rc "missing helper must not fail the build"
grep -q 'Cloud Mount will be unavailable' <<<"$out" && ok || fail "missing-helper warning absent: $out"
[ ! -e "$px/Bare.app/Contents/Helpers/lusko-rclone" ] && ok || fail "missing helper still staged something"
# A helper built from another PIN is skipped, not shipped.
echo "# changed" >> "$px/PIN"
export_env "$HELPER" stage-sign "$px/Bare.app" "" "" >/dev/null 2>&1; rc=$?
expect_rc 0 $rc "stale helper skipped"
[ ! -e "$px/Bare.app/Contents/Helpers/lusko-rclone" ] && ok || fail "stale helper was staged"
cp "$ROOT/Vendor/rclone/PIN" "$px/PIN"
# A tampered built helper is refused loudly.
echo x >> "$px/out/lusko-rclone"
export_env "$HELPER" stage-sign "$px/Bare.app" "" "" >/dev/null 2>&1; rc=$?
expect_rc 3 $rc "tampered built helper refused"
cp /bin/echo "$px/out/lusko-rclone"

# Prebuilt helper (LUSKO_RCLONE_PREBUILT): checksum-verified against the PIN, exit 3 otherwise.
pre="$T/pre"; mkdir -p "$pre/licenses"; cp /bin/echo "$pre/lusko-rclone"; echo MIT > "$pre/licenses/LICENSE"
mkbundle "$px/Pre.app" cloud.test.pre
LUSKO_RCLONE_PREBUILT="$pre" LUSKO_RCLONE_PIN="$px/PIN" "$HELPER" stage-sign "$px/Pre.app" "" "" >/dev/null 2>&1; rc=$?
expect_rc 3 $rc "prebuilt with no PREBUILT_SHA256 in PIN"
sed -i '' "s/^PREBUILT_SHA256=.*/PREBUILT_SHA256=$(printf 0%.0s {1..64})/" "$px/PIN"
LUSKO_RCLONE_PREBUILT="$pre" LUSKO_RCLONE_PIN="$px/PIN" "$HELPER" stage-sign "$px/Pre.app" "" "" >/dev/null 2>&1; rc=$?
expect_rc 3 $rc "prebuilt with wrong checksum"
sed -i '' "s/^PREBUILT_SHA256=.*/PREBUILT_SHA256=$(shasum -a 256 "$pre/lusko-rclone" | cut -d' ' -f1)/" "$px/PIN"
LUSKO_RCLONE_PREBUILT="$pre" LUSKO_RCLONE_PIN="$px/PIN" "$HELPER" stage-sign "$px/Pre.app" "" "" >/dev/null 2>&1; rc=$?
expect_rc 0 $rc "prebuilt with matching checksum"
[ -x "$px/Pre.app/Contents/Helpers/lusko-rclone" ] && [ -f "$px/Pre.app/Contents/Resources/Licenses/rclone/LICENSE" ] && ok || fail "prebuilt helper not staged"

# --- AC5 (signature half; Apple submission is the orchestrator's): Developer ID ----------------
devid="$(security find-identity -v -p codesigning 2>/dev/null | grep 'Developer ID Application' | head -1 | sed -E 's/.*"(.*)".*/\1/')"
cp "$ROOT/Vendor/rclone/PIN" "$px/PIN"
if [ -n "$devid" ]; then
  mkbundle "$px/Dev.app" cloud.test.dev
  export_env "$HELPER" stage-sign "$px/Dev.app" "$devid" "" >/dev/null 2>&1; rc=$?
  expect_rc 0 $rc "Developer ID stage-sign"
  export_env "$HELPER" check-notarizable "$px/Dev.app" >/dev/null 2>&1; rc=$?
  expect_rc 0 $rc "AC5 Developer ID helper meets notarization signature requirements"
  # Control: an ad-hoc helper must be rejected by the same check.
  export_env "$HELPER" stage-sign "$px/App.app" "" "" >/dev/null 2>&1
  export_env "$HELPER" check-notarizable "$px/App.app" >/dev/null 2>&1; rc=$?
  expect_rc 3 $rc "AC5 control: ad-hoc helper rejected"
else
  skip "AC5 signature requirements: no Developer ID identity on this machine"
fi

# --- AC2: the built helper's `help backends` equals the PIN list exactly -----------------------
built="$ROOT/Vendor/build-rclone/lusko-rclone"
if [ -x "$built" ]; then
  want="$(source "$ROOT/Vendor/rclone/PIN"; printf '%s\n' $BACKENDS | sort)"
  got="$("$built" help backends | sed -n 's/^  \([a-z0-9]*\)  .*/\1/p' | sort)"
  [ -n "$got" ] && [ "$got" = "$want" ] && ok || fail "AC2 help backends != PIN BACKENDS"$'\n'"want: $(echo $want)"$'\n'"got:  $(echo $got)"
  "$built" serve --help 2>&1 | grep -q '^  nfs ' && ok || fail "AC2 serve nfs not linked"
else
  skip "AC2: Vendor/build-rclone not built (run Tools/lusko-build-rclone.sh)"
fi

if [ "$checks" -eq 0 ]; then echo "lusko-rclone-helper tests: ran NO checks" >&2; exit 1; fi
# --- H7: every provider's rclone backend is in the pinned BACKENDS list, and crypt is too -----
# The Swift provider table names each backend as `rcloneType: "<name>"`. A name missing from the
# PIN list is a provider the helper cannot run, so it must fail here, not at a user's sign-in.
pinned="$(source "$ROOT/Vendor/rclone/PIN"; printf '%s\n' $BACKENDS)"
providers="$(sed -n 's/.*rcloneType: "\([a-z0-9]*\)".*/\1/p' "$ROOT/Sources/Vorssaint/Lusko/Features/CloudMount/LuskoCloudProviders.swift")"
[ "$(printf '%s\n' "$providers" | grep -c .)" -eq 11 ] && ok || fail "H7 provider table: expected 11 rcloneType names (ten backends plus MEGA, which reuses webdav)"
for backend in $providers crypt; do
  printf '%s\n' "$pinned" | grep -qx "$backend" && ok || fail "H7 backend '$backend' is not in the PIN BACKENDS list"
done

echo "lusko-rclone-helper tests: $checks checks, $skipped skipped, $failed failed"
[ "$failed" -eq 0 ]
