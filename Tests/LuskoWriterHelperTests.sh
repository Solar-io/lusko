#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Solar-io
#
# WP-W / WPW-2 packaging checks for the Writer engine helper (Tools/lusko-writer-helper.sh,
# docs/lusko/WPW-WRITER.md section 9). Offline and fast: the script is driven against a FAKE build output and a
# fake bundle, so every guard has a control that passes and a mutation that must fail with a named message.
# Run from Tests/LuskoReleaseGuardTests.sh (so build.sh needs no extra test line) or on its own.
# The slow checks (a real source build, and the "cannot download" assertion on a TLS-enabled build) live in
# Tests/LuskoWriterEngineMutations.sh.
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
T="$(mktemp -d)"
trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
checks=0; failed=0
ok()   { checks=$((checks + 1)); }
fail() { checks=$((checks + 1)); failed=$((failed + 1)); echo "  FAIL: $*" >&2; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
# expect <label> <want-rc> <needle-or-empty> -- cmd...   (needle looked for in stdout+stderr)
expect() {
  local label="$1" want="$2" needle="$3"; shift 4
  local out rc
  out="$("$@" 2>&1)"; rc=$?
  if [ "$rc" -eq "$want" ]; then ok; else fail "$label: exit $rc, wanted $want ($out)"; fi
  if [ -n "$needle" ]; then grep -qF -- "$needle" <<<"$out" && ok || fail "$label: output lacks '$needle': $out"; fi
}
HELPER="$ROOT/Tools/lusko-writer-helper.sh"

# --- the PIN is complete and says what the plan says --------------------------------------------------------
PIN="$ROOT/Vendor/llama/PIN"
for key in LLAMA_VERSION SOURCE_URL SOURCE_SHA256 CMAKE_FLAGS MODEL_URL MODEL_SIZE MODEL_SHA256 APACHE_SHA256; do
  grep -q "^$key=" "$PIN" && ok || fail "PIN lacks $key"
done
grep -q -- '-DLLAMA_OPENSSL=OFF' "$PIN" && ok || fail "PIN does not compile HTTPS out (the helper could download)"
grep -q -- '-DGGML_METAL_EMBED_LIBRARY=ON' "$PIN" && ok || fail "PIN does not embed the Metal library"
[ -f "$ROOT/Vendor/llama/.gitignore" ] && grep -qx 'build/' "$ROOT/Vendor/llama/.gitignore" && ok || fail "Vendor/llama/build is not ignored"

# --- fixtures -----------------------------------------------------------------------------------------------
mkpin() { cp "$PIN" "$1"; }
mkbuild() { # <out-dir> <pin>: a fake build output that matches <pin>
  local out="$1" pin="$2"
  mkdir -p "$out/licenses"
  printf '#!/bin/sh\necho fake\n' > "$out/lusko-llm"; chmod 755 "$out/lusko-llm"
  echo "MIT" > "$out/licenses/llama.cpp-LICENSE.txt"
  printf 'pin=%s\nbinary=%s\n' "$(sha "$pin")" "$(sha "$out/lusko-llm")" > "$out/.complete"
}
mkbundle() { # <dir>
  mkdir -p "$1/Contents"
  cat > "$1/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>cloud.noet.lusko.test</string></dict></plist>
PLIST
}

# --- stage-sign: nothing built ------------------------------------------------------------------------------
mkpin "$T/PIN"; mkbundle "$T/none.app"
expect "stage-sign without a build warns and succeeds" 0 "not built" -- env LUSKO_LLAMA_PIN="$T/PIN" LUSKO_LLAMA_OUT="$T/no-such-build" "$HELPER" stage-sign "$T/none.app"
[ ! -e "$T/none.app/Contents/Helpers/lusko-llm" ] && ok || fail "an absent build still staged a helper"

# --- stage-sign: a good build -------------------------------------------------------------------------------
mkbuild "$T/build" "$T/PIN"; mkbundle "$T/good.app"
mkdir -p "$T/good.app/Contents/Resources/Licenses/writer"; echo "MIT License" > "$T/good.app/Contents/Resources/Licenses/writer/typo-corrections-NOTICE.txt"
expect "stage-sign stages and signs" 0 "staged and signed" -- env LUSKO_LLAMA_PIN="$T/PIN" LUSKO_LLAMA_OUT="$T/build" "$HELPER" stage-sign "$T/good.app"
[ -x "$T/good.app/Contents/Helpers/lusko-llm" ] && ok || fail "the helper was not staged executable"
[ -f "$T/good.app/Contents/Resources/Licenses/writer/llama.cpp-LICENSE.txt" ] && ok || fail "the notices were not staged"
[ -f "$T/good.app/Contents/Resources/Licenses/writer/typo-corrections-NOTICE.txt" ] && ok || fail "stage-sign deleted the typo table's licence notice staged before it"
/usr/bin/codesign --verify --strict "$T/good.app/Contents/Helpers/lusko-llm" 2>/dev/null && ok || fail "the staged helper does not verify"
info="$(/usr/bin/codesign -dvv "$T/good.app/Contents/Helpers/lusko-llm" 2>&1)"; grep -q '^Identifier=cloud.noet.lusko.test.llm$' <<<"$info" && ok || fail "the helper's signing identifier is not <bundle id>.llm"

# --- stage-sign: refusals ------------------------------------------------------------------------------------
echo "# a different pin" >> "$T/PIN"
mkbundle "$T/stale.app"
expect "stage-sign skips a build made from another PIN" 0 "different PIN" -- env LUSKO_LLAMA_PIN="$T/PIN" LUSKO_LLAMA_OUT="$T/build" "$HELPER" stage-sign "$T/stale.app"
[ ! -e "$T/stale.app/Contents/Helpers/lusko-llm" ] && ok || fail "a stale build was staged"
mkpin "$T/PIN"; mkbuild "$T/build" "$T/PIN"
echo tampered >> "$T/build/lusko-llm"
mkbundle "$T/tampered.app"
expect "stage-sign refuses a binary that differs from its record" 3 "does not match its recorded checksum" -- env LUSKO_LLAMA_PIN="$T/PIN" LUSKO_LLAMA_OUT="$T/build" "$HELPER" stage-sign "$T/tampered.app"
[ ! -e "$T/tampered.app/Contents/Helpers/lusko-llm" ] && ok || fail "a tampered binary was staged"
expect "stage-sign rejects a non-bundle" 1 "not an app bundle" -- env LUSKO_LLAMA_PIN="$T/PIN" LUSKO_LLAMA_OUT="$T/build" "$HELPER" stage-sign "$T/nothing"

# --- check-notarizable ---------------------------------------------------------------------------------------
expect "check-notarizable refuses an ad-hoc helper" 3 "Developer ID" -- "$HELPER" check-notarizable "$T/good.app"
mkbundle "$T/empty.app"
expect "check-notarizable refuses a bundle with no helper" 3 "no helper" -- "$HELPER" check-notarizable "$T/empty.app"

# --- build: the source checksum is enforced, and the download is discarded on mismatch --------------------------
if command -v cmake >/dev/null 2>&1 && command -v clang++ >/dev/null 2>&1; then
  mkpin "$T/PIN"
  sed -i '' 's/^LLAMA_VERSION=.*/LLAMA_VERSION=v-test/' "$T/PIN"
  mkdir -p "$T/cache/v-test"
  printf 'not a tarball' > "$T/cache/v-test/llama.cpp-v-test.tgz"
  expect "build refuses a source archive with the wrong checksum" 3 "MISMATCH" -- env LUSKO_LLAMA_PIN="$T/PIN" LUSKO_LLAMA_CACHE="$T/cache" LUSKO_LLAMA_OUT="$T/out" "$HELPER" build
  [ ! -e "$T/cache/v-test/llama.cpp-v-test.tgz" ] && ok || fail "the bad archive was kept"
  [ ! -e "$T/out/.complete" ] && ok || fail "a failed build was marked complete"
else
  echo "  SKIP: cmake or clang++ missing; the build checksum check did not run"
fi

echo "LuskoWriterHelperTests: $checks checks, $failed failed"
[ "$failed" -eq 0 ]
