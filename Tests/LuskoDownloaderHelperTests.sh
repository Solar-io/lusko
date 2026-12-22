#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Solar-io
#
# WP-I packaging checks for the Downloader engine (docs/lusko/WPI-DOWNLOADER.md §4.1, §7;
# Tools/lusko-downloader-helper.sh). Runs OFFLINE against fixtures: small zips shaped like the real
# releases (including upstream's flattened Python.framework), a fake bundle, ad-hoc signing.
# Checks that need a Developer ID identity SKIP (and say so) when none is installed.
# The real pinned archives are exercised by Tests/LuskoDownloaderLiveTests.sh.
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
HELPER="$ROOT/Tools/lusko-downloader-helper.sh"
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

# --- Fixtures: archives shaped like the real ones -------------------------------------------------
fx="$T/fx"; mkdir -p "$fx/ytdlp/_internal/Python.framework/Versions/3.14/Resources" "$fx/dl" "$fx/ff" "$fx/fp"
cp /bin/echo "$fx/ytdlp/yt-dlp_macos"
cp /bin/echo "$fx/ytdlp/_internal/libfixture.dylib"
cp /bin/echo "$fx/ytdlp/_internal/Python"
cp /bin/echo "$fx/ytdlp/_internal/Python.framework/Versions/3.14/Python"
cat > "$fx/ytdlp/_internal/Python.framework/Versions/3.14/Resources/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.python.python</string>
<key>CFBundleExecutable</key><string>Python</string><key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleName</key><string>Python</string></dict></plist>
EOF
echo "third party" > "$fx/ytdlp/_internal/THIRD_PARTY_LICENSES.txt"
# Upstream's zip flattens the three symlinks into real copies. Reproduce exactly that.
fw="$fx/ytdlp/_internal/Python.framework"
cp "$fw/Versions/3.14/Python" "$fw/Python"
cp -R "$fw/Versions/3.14/Resources" "$fw/Resources"
cp -R "$fw/Versions/3.14" "$fw/Versions/Current"
(cd "$fx/ytdlp" && /usr/bin/zip -qr "$fx/dl/yt-dlp_macos.zip" yt-dlp_macos _internal)
cp /bin/echo "$fx/ff/ffmpeg"; cp /bin/echo "$fx/fp/ffprobe"; cp /bin/echo "$fx/dl/qjs-darwin-arm64"
(cd "$fx/ff" && /usr/bin/zip -q "$fx/dl/ffmpeg.zip" ffmpeg)
(cd "$fx/fp" && /usr/bin/zip -q "$fx/dl/ffprobe.zip" ffprobe)
mkdir -p "$fx/notices"; echo "yt-dlp notice" > "$fx/notices/yt-dlp-NOTICE.txt"; echo "ffmpeg notice" > "$fx/notices/ffmpeg-NOTICE.txt"; echo "quickjs notice" > "$fx/notices/quickjs-NOTICE.txt"
write_pin() { # <file> <yt sha>
  cat > "$1" <<EOF
YTDLP_VERSION=fixture
YTDLP_URL=https://example.invalid/yt-dlp_macos.zip
YTDLP_SHA256=$2
FFMPEG_VERSION=fixture
FFMPEG_URL=https://example.invalid/ffmpeg.zip
FFMPEG_SHA256=$(sha "$fx/dl/ffmpeg.zip")
FFPROBE_URL=https://example.invalid/ffprobe.zip
FFPROBE_SHA256=$(sha "$fx/dl/ffprobe.zip")
QJS_URL=https://example.invalid/qjs-darwin-arm64
QJS_SHA256=$(sha "$fx/dl/qjs-darwin-arm64")
EOF
}
write_pin "$fx/PIN" "$(sha "$fx/dl/yt-dlp_macos.zip")"
env_for() { LUSKO_DL_PIN="$fx/PIN" LUSKO_DL_OUT="$fx/out" LUSKO_DL_DOWNLOADS="$fx/dl" LUSKO_DL_NOTICES="$fx/notices" "$@"; }

mkbundle() { # <dir> <bundle id>
  mkdir -p "$1/Contents/MacOS"
  cp /bin/echo "$1/Contents/MacOS/Fake"
  cat > "$1/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>$2</string>
<key>CFBundleExecutable</key><string>Fake</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
EOF
}

# --- Absent engine: warn and exit 0, nothing staged (the feature reports unavailable) --------------
mkbundle "$T/none.app" cloud.test.app
out="$(LUSKO_DL_PIN="$fx/PIN" LUSKO_DL_OUT="$T/never-fetched" "$HELPER" stage-sign "$T/none.app" "" "" 2>&1)"; rc=$?
expect_rc 0 $rc "absent engine exits 0"
grep -q 'not fetched' <<<"$out" && ok || fail "absent engine gave no warning: $out"
[ ! -e "$T/none.app/Contents/Resources/Downloader/yt-dlp" ] && [ ! -e "$T/none.app/Contents/Helpers/ffmpeg" ] && ok || fail "absent engine staged something"

# --- fetch: a checksum mismatch discards the archive, exits 3, marks nothing complete --------------
write_pin "$fx/PIN-bad" "0000000000000000000000000000000000000000000000000000000000000000"
out="$(LUSKO_DL_PIN="$fx/PIN-bad" LUSKO_DL_OUT="$fx/out-bad" LUSKO_DL_DOWNLOADS="$fx/dl" LUSKO_DL_NOTICES="$fx/notices" "$HELPER" fetch 2>&1)"; rc=$?
expect_rc 3 $rc "fetch mismatch"
grep -q 'MISMATCH' <<<"$out" && ok || fail "fetch mismatch message lacks MISMATCH: $out"
[ ! -e "$fx/out-bad/.complete" ] && ok || fail "fetch mismatch left .complete"

# --- fetch with matching checksums unpacks and records what it unpacked ---------------------------
out="$(env_for "$HELPER" fetch 2>&1)"; rc=$?
expect_rc 0 $rc "fetch (control: matching checksums): $out"
[ -f "$fx/out/.complete" ] && [ -x "$fx/out/yt-dlp/yt-dlp_macos" ] && [ -x "$fx/out/ffmpeg" ] && [ -x "$fx/out/ffprobe" ] && ok || fail "fetch did not unpack the three tools"
[ -f "$fx/out/licenses/yt-dlp-NOTICE.txt" ] && [ -f "$fx/out/licenses/THIRD_PARTY_LICENSES.txt" ] && ok || fail "fetch did not collect notices"
# The cache keeps upstream's flattened framework: repairing it is the STAGED copy's job.
[ ! -L "$fx/out/yt-dlp/_internal/Python.framework/Python" ] && ok || fail "fetch must leave the downloaded tree as downloaded"

# --- stage-sign: ad-hoc, no identity. The spike recipe, checked on the result ---------------------
mkbundle "$T/App.app" cloud.test.app
env_for "$HELPER" stage-sign "$T/App.app" "" "" >/dev/null 2>&1; rc=$?
expect_rc 0 $rc "stage-sign"
y="$T/App.app/Contents/Resources/Downloader/yt-dlp"; f="$y/_internal/Python.framework"
[ -x "$y/yt-dlp_macos" ] && [ -x "$T/App.app/Contents/Helpers/ffmpeg" ] && [ -x "$T/App.app/Contents/Helpers/ffprobe" ] && ok || fail "stage-sign did not place the three tools"
for link in Python Resources Versions/Current; do
  [ -L "$f/$link" ] && ok || fail "Python.framework/$link is not a symlink (upstream's flattened copy was not repaired)"
done
[ "$(readlink "$f/Python")" = "Versions/Current/Python" ] && [ "$(readlink "$f/Resources")" = "Versions/Current/Resources" ] && [ "$(readlink "$f/Versions/Current")" = "3.14" ] && ok || fail "framework symlink targets are wrong"
/usr/bin/codesign --verify --deep --strict "$y/yt-dlp_macos" 2>/dev/null && ok || fail "codesign --verify --deep --strict failed for yt-dlp_macos"
/usr/bin/codesign --verify --deep --strict "$f" 2>/dev/null && ok || fail "codesign --verify --deep --strict failed for Python.framework"
/usr/bin/codesign --verify --strict "$T/App.app/Contents/Helpers/ffmpeg" 2>/dev/null && ok || fail "ffmpeg signature does not verify"
ents="$(/usr/bin/codesign -d --entitlements - "$y/yt-dlp_macos" 2>&1)"
grep -q 'com.apple.security.cs.disable-library-validation' <<<"$ents" && ok || fail "yt-dlp_macos lacks disable-library-validation"
[ "$(grep -c 'com.apple.security' <<<"$ents")" -eq 1 ] && ok || fail "yt-dlp_macos carries more than the one entitlement: $ents"
ents2="$(/usr/bin/codesign -d --entitlements - "$T/App.app/Contents/Helpers/ffmpeg" 2>&1)"
grep -q 'com.apple.security' <<<"$ents2" && fail "ffmpeg must carry no entitlements" || ok
[ "$(/usr/bin/codesign -dvv "$y/yt-dlp_macos" 2>&1 | grep -c '^Identifier=cloud.test.app.yt-dlp$')" -eq 1 ] && ok || fail "yt-dlp identifier is not <bundle id>.yt-dlp"
[ -f "$T/App.app/Contents/Resources/Licenses/downloader/yt-dlp-NOTICE.txt" ] && [ -f "$T/App.app/Contents/Resources/Licenses/downloader/ffmpeg-NOTICE.txt" ] && ok || fail "notices not staged under Licenses/downloader"
# The executable is signed LAST: signing the framework afterwards would invalidate its seal, which
# --deep --strict above would have caught. Re-staging over an existing bundle must be idempotent.
env_for "$HELPER" stage-sign "$T/App.app" "" "" >/dev/null 2>&1; rc=$?
expect_rc 0 $rc "stage-sign twice"
/usr/bin/codesign --verify --deep --strict "$y/yt-dlp_macos" 2>/dev/null && ok || fail "second stage-sign left an invalid signature"

[ -x "$fx/out/qjs" ] && [ -x "$T/App.app/Contents/Helpers/qjs" ] && ok || fail "qjs was not fetched and staged"
/usr/bin/codesign --verify --strict "$T/App.app/Contents/Helpers/qjs" 2>/dev/null && ok || fail "qjs signature does not verify"
[ "$(/usr/bin/codesign -dvv "$T/App.app/Contents/Helpers/qjs" 2>&1 | grep -c '^Identifier=cloud.test.app.qjs$')" -eq 1 ] && ok || fail "qjs was not signed as <bundle id>.qjs"

[ -x "$T/App.app/Contents/Helpers/lusko-js" ] && [ "$(/usr/bin/codesign -dvv "$T/App.app/Contents/Helpers/lusko-js" 2>&1 | grep -c '^Identifier=cloud.test.app.js$')" -eq 1 ] && ok || fail "the lusko-js sandbox was not built, staged and signed"

# --- tampering and staleness ------------------------------------------------------------------------
cp -R "$fx/out" "$fx/out-tampered"
echo "x" >> "$fx/out-tampered/ffmpeg"
mkbundle "$T/Tamper.app" cloud.test.app
out="$(LUSKO_DL_PIN="$fx/PIN" LUSKO_DL_OUT="$fx/out-tampered" "$HELPER" stage-sign "$T/Tamper.app" "" "" 2>&1)"; rc=$?
expect_rc 3 $rc "tampered ffmpeg"
grep -q 'does not match its recorded checksum' <<<"$out" && ok || fail "tamper message: $out"
[ ! -e "$T/Tamper.app/Contents/Helpers/ffmpeg" ] && ok || fail "tampered binary was staged"
cp "$fx/PIN" "$fx/PIN-moved"; echo "# edited" >> "$fx/PIN-moved"
mkbundle "$T/Stale.app" cloud.test.app
out="$(LUSKO_DL_PIN="$fx/PIN-moved" LUSKO_DL_OUT="$fx/out" "$HELPER" stage-sign "$T/Stale.app" "" "" 2>&1)"; rc=$?
expect_rc 0 $rc "stale PIN skips"
grep -q 'different PIN' <<<"$out" && [ ! -e "$T/Stale.app/Contents/Resources/Downloader/yt-dlp" ] && ok || fail "an engine fetched from another PIN was staged: $out"

# --- check-notarizable: an ad-hoc bundle is NOT notarizable -----------------------------------------
out="$("$HELPER" check-notarizable "$T/App.app" 2>&1)"; rc=$?
expect_rc 3 $rc "check-notarizable on ad-hoc"
grep -q 'Developer ID' <<<"$out" && ok || fail "check-notarizable message: $out"
"$HELPER" check-notarizable "$T/none.app" >/dev/null 2>&1; rc=$?
expect_rc 3 $rc "check-notarizable with no engine"
# The symlink guard fires before any signature question when the framework is flattened.
mkdir -p "$T/Flat.app/Contents/Resources/Downloader";/usr/bin/ditto "$fx/out/yt-dlp" "$T/Flat.app/Contents/Resources/Downloader/yt-dlp"
out="$("$HELPER" check-notarizable "$T/Flat.app" 2>&1)"; rc=$?
expect_rc 3 $rc "flattened framework"
grep -q 'not a symlink' <<<"$out" && ok || fail "flattened framework not reported: $out"

# --- Developer ID: the full recipe, if an identity is installed --------------------------------------
devid="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -1)"
if [ -n "$devid" ]; then
  mkbundle "$T/Dev.app" cloud.test.app
  env_for "$HELPER" stage-sign "$T/Dev.app" "$devid" "" >/dev/null 2>&1; rc=$?
  expect_rc 0 $rc "stage-sign with Developer ID"
  "$HELPER" check-notarizable "$T/Dev.app" >/dev/null 2>&1; rc=$?
  expect_rc 0 $rc "check-notarizable with Developer ID"
else
  skip "no Developer ID Application identity installed: Developer ID signing and check-notarizable (positive) not run"
fi

echo "LuskoDownloaderHelperTests: $checks checks, $failed failed, $skipped skipped"
[ "$failed" -eq 0 ]
