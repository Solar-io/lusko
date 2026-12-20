#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Solar-io
#
# WP-W WPW-2: build, stage and sign Lusko's Writer language engine, a pinned llama.cpp server built from SOURCE
# (docs/lusko/WPW-WRITER.md §3.1, §9). Vendor/llama/PIN names the source archive and its SHA-256.
#
#   lusko-writer-helper.sh build
#       Downloads the pinned source tarball (cached under ~/Library/Caches/lusko-llama), checks its SHA-256, builds
#       `llama-server` with cmake (static, Metal shaders embedded, HTTPS compiled out, no web UI, no tools) and writes
#       Vendor/llama/build/{lusko-llm,licenses/,.complete}. The result is asserted to have NO way to download
#       (no libssl/libcurl linked, no TLS symbols) and to link only system libraries. Needs Xcode CLT and cmake.
#       Exit codes: 2 toolchain missing, 3 source checksum mismatch, 5 built helper fails an assertion, 6 download failed.
#   lusko-writer-helper.sh stage-sign <bundle> [<developer-id>] [<legacy-identity>]
#       Called by build.sh (sign_bundle). Copies the built helper to <bundle>/Contents/Helpers/lusko-llm and its notices
#       to <bundle>/Contents/Resources/Licenses/writer/, then signs it the way the other helpers are signed: Developer ID =>
#       hardened runtime + secure timestamp + identifier <bundle id>.llm, NO entitlements; else the legacy identity; else
#       ad-hoc. If nothing was built it prints a warning and exits 0 (Writer then reports "engine unavailable · rules-only");
#       Tools/lusko-check-required.sh and lusko-check-vendor.sh are what make a RELEASE fail on that absence.
#   lusko-writer-helper.sh check-notarizable <bundle>
#       Asserts what notarization requires of the nested helper: Developer ID authority, hardened runtime, secure
#       timestamp, no get-task-allow. Exits 3 if not.
#
# The model is never bundled; the app downloads it once, with the user's say-so.
# Test/override env (optional): LUSKO_LLAMA_PIN, LUSKO_LLAMA_OUT, LUSKO_LLAMA_CACHE.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
PIN_FILE="${LUSKO_LLAMA_PIN:-$HERE/Vendor/llama/PIN}"
OUT="${LUSKO_LLAMA_OUT:-$HERE/Vendor/llama/build}"
HELPER_REL="Contents/Helpers/lusko-llm"
LICENSES_REL="Contents/Resources/Licenses/writer"

warn() { echo "  ⚠ Writer helper: $*" >&2; }
pin_value() { ( set +u; source "$PIN_FILE"; eval "printf '%s' \"\${$1:-}\"" ); }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

fetch_checked() { # <url> <dest> <sha256> <label>
  local url="$1" dest="$2" want="$3" label="$4" got
  if [ ! -f "$dest" ]; then
    if ! curl -fsSL --max-time 300 -o "$dest.part" "$url"; then
      rm -f "$dest.part"
      echo "lusko-writer-helper: could not download $label from $url" >&2
      exit 6
    fi
    mv "$dest.part" "$dest"
  fi
  got="$(sha "$dest")"
  if [ "$got" != "$want" ]; then
    echo "lusko-writer-helper: $label sha256 MISMATCH (want $want, got $got) — refusing" >&2
    rm -f "$dest"
    exit 3
  fi
}

build() {
  local version lusko_version src_url src_sha flags apache_url apache_sha cache archive work jobs
  version="$(pin_value LLAMA_VERSION)"; lusko_version="$(pin_value LUSKO_VERSION)"
  src_url="$(pin_value SOURCE_URL)"; src_sha="$(pin_value SOURCE_SHA256)"
  flags="$(pin_value CMAKE_FLAGS)"; apache_url="$(pin_value APACHE_URL)"; apache_sha="$(pin_value APACHE_SHA256)"
  [ -n "$version" ] && [ -n "$src_url" ] && [ -n "$src_sha" ] && [ -n "$flags" ] \
    || { echo "lusko-writer-helper: $PIN_FILE is incomplete" >&2; exit 5; }
  command -v cmake >/dev/null 2>&1 || { echo "lusko-writer-helper: cmake is required (brew install cmake)" >&2; exit 2; }
  command -v clang++ >/dev/null 2>&1 || { echo "lusko-writer-helper: Xcode command line tools are required" >&2; exit 2; }

  cache="${LUSKO_LLAMA_CACHE:-$HOME/Library/Caches/lusko-llama}/$version"
  mkdir -p "$cache"
  archive="$cache/llama.cpp-$version.tgz"
  fetch_checked "$src_url" "$archive" "$src_sha" "llama.cpp $version source"
  fetch_checked "$apache_url" "$cache/apache-2.0.txt" "$apache_sha" "Apache-2.0 licence text"

  work="$(mktemp -d "${TMPDIR:-/tmp}/lusko-llm.XXXXXX")"
  WORK_DIR="$work"; trap 'rm -rf "${WORK_DIR:-}"' EXIT
  mkdir -p "$work/source" "$work/build" "$work/licenses"
  tar -xzf "$archive" -C "$work/source" --strip-components 1
  jobs="$(sysctl -n hw.logicalcpu)"
  # shellcheck disable=SC2086  # CMAKE_FLAGS is a space-separated list by design
  cmake -S "$work/source" -B "$work/build" $flags >"$work/configure.log" 2>&1 \
    || { tail -30 "$work/configure.log" >&2; echo "lusko-writer-helper: cmake configure failed" >&2; exit 5; }
  cmake --build "$work/build" --target llama-server -j "$jobs" >"$work/build.log" 2>&1 \
    || { tail -40 "$work/build.log" >&2; echo "lusko-writer-helper: build failed" >&2; exit 5; }
  local bin="$work/build/bin/llama-server"
  [ -x "$bin" ] || { echo "lusko-writer-helper: no llama-server was produced" >&2; exit 5; }

  # --- assertions: the helper must be unable to download, and self-contained -------------------------------
  if otool -L "$bin" | tail -n +2 | awk '{print $1}' | grep -vE '^(/System/Library/|/usr/lib/)' >/dev/null; then
    echo "lusko-writer-helper: the helper links a non-system library:" >&2
    otool -L "$bin" | tail -n +2 >&2
    exit 5
  fi
  if otool -L "$bin" | grep -Eqi 'ssl|crypto|curl'; then
    echo "lusko-writer-helper: the helper links a TLS or curl library" >&2; exit 5
  fi
  if nm "$bin" 2>/dev/null | grep -Eq ' _?(SSL_connect|SSL_CTX_new|OPENSSL_init_ssl|curl_easy_init)$'; then
    echo "lusko-writer-helper: the helper contains TLS or curl symbols, so it could download" >&2; exit 5
  fi
  "$bin" --version 2>&1 | grep -q "${version#v}" || { echo "lusko-writer-helper: version differs from PIN ($version)" >&2; exit 5; }
  "$bin" --help 2>&1 | grep -q -- '--offline' || { echo "lusko-writer-helper: helper lacks --offline" >&2; exit 5; }
  local size
  size="$(wc -c < "$bin" | tr -d ' ')"
  [ "$size" -lt 60000000 ] || { echo "lusko-writer-helper: binary $size bytes exceeds 60000000 — refusing" >&2; exit 5; }

  # --- notices -------------------------------------------------------------------------------------------
  local s="$work/source"
  cp "$s/LICENSE" "$work/licenses/llama.cpp-LICENSE.txt"
  cp "$s/licenses/LICENSE-jsonhpp" "$work/licenses/nlohmann-json-LICENSE.txt"
  cp "$s/vendor/cpp-httplib/LICENSE" "$work/licenses/cpp-httplib-LICENSE.txt"
  cp "$s/vendor/hash/sha256/LICENSE" "$work/licenses/hash-sha256-LICENSE.txt"
  cp "$s/vendor/hash/xxhash/LICENSE" "$work/licenses/xxhash-LICENSE.txt"
  cp "$s/vendor/hash/rotate-bits/LICENSE.md" "$work/licenses/rotate-bits-LICENSE.md"
  cp "$cache/apache-2.0.txt" "$work/licenses/Qwen3-Apache-2.0.txt"
  cp "$PIN_FILE" "$work/licenses/PIN"
  cat > "$work/licenses/README.txt" <<EOF
Lusko Writer language engine: llama.cpp $lusko_version (MIT, llama.cpp-LICENSE.txt).
Linked third-party code: nlohmann/json, cpp-httplib, hash helpers (their licences are in this folder); stb_image,
miniaudio and subprocess.h carry their public-domain / MIT / Unlicense notices at the top of their headers.
The language model (Qwen3-4B-Instruct-2507, Apache-2.0, Qwen3-Apache-2.0.txt) is NOT bundled; the app downloads it once,
on request, from the revision named in Vendor/llama/PIN.
EOF

  rm -rf "$OUT"
  mkdir -p "$OUT"
  cp "$bin" "$OUT/lusko-llm"
  chmod 0755 "$OUT/lusko-llm"
  cp -R "$work/licenses" "$OUT/licenses"
  printf 'pin=%s\nbinary=%s\nlusko_version=%s\n' "$(sha "$PIN_FILE")" "$(sha "$OUT/lusko-llm")" "$lusko_version" > "$OUT/.complete"
  echo "lusko-writer-helper: built $OUT/lusko-llm ($size bytes, $lusko_version)"
}

# Sets SRC_BIN and SRC_LIC, or returns 1 with a warning.
resolve_source() {
  local pinsha got
  if [ ! -f "$OUT/.complete" ]; then
    warn "not built (no $OUT/.complete). The app builds without it; Writer will run on its rules only."
    warn "to include it: Tools/lusko-writer-helper.sh build (needs cmake and Xcode CLT)."
    return 1
  fi
  pinsha="$(sha "$PIN_FILE")"
  if ! grep -qx "pin=$pinsha" "$OUT/.complete"; then
    warn "Vendor/llama/build was built from a different PIN; skipping it. Re-run Tools/lusko-writer-helper.sh build."
    return 1
  fi
  # A Vendor/llama/build made before the rename holds `lusko-llm`; same bytes, the bundle copy is named lusko-llm either way.
  [ -f "$OUT/lusko-llm" ] || [ ! -f "$OUT/lusko-llm" ] || OUT_BIN="$OUT/lusko-llm"
  OUT_BIN="${OUT_BIN:-$OUT/lusko-llm}"
  got="$(sha "$OUT_BIN")"
  if ! grep -qx "binary=$got" "$OUT/.complete"; then
    echo "lusko-writer-helper: $OUT_BIN does not match its recorded checksum — refusing" >&2
    exit 3
  fi
  SRC_BIN="$OUT_BIN"; SRC_LIC="$OUT/licenses"
}

codesign_retry() {
  local attempt
  for attempt in 1 2 3; do
    /usr/bin/codesign ${LUSKO_CODESIGN_KC_ARG:-} "$@" && return 0
    [ "$attempt" -lt 3 ] && { echo "  helper signing failed; retrying ($((attempt + 1))/3)" >&2; sleep "$attempt"; }
  done
  return 1
}

stage_sign() {
  local bundle="$1" devid="${2:-}" legacy="${3:-}" id target
  [ -d "$bundle/Contents" ] || { echo "lusko-writer-helper: $bundle is not an app bundle" >&2; exit 1; }
  resolve_source || return 0
  id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$bundle/Contents/Info.plist" 2>/dev/null || echo cloud.noet.lusko).llm"
  target="$bundle/$HELPER_REL"
  mkdir -p "$bundle/Contents/Helpers"
  rm -f "$target"
  cp "$SRC_BIN" "$target"
  chmod 0755 "$target"
  # No rm -rf: lusko-writer-bundle.sh has already put the typo table's attribution notice in this directory, and wiping it
  # shipped a dev bundle without it (live-check I-W). The vendor notices are copied over whatever is there.
  mkdir -p "$bundle/$LICENSES_REL"
  cp -R "$SRC_LIC/." "$bundle/$LICENSES_REL/"
  if [ -n "$devid" ]; then
    codesign_retry --force --strip-disallowed-xattrs --options runtime --timestamp \
      --identifier "$id" --sign "$devid" "$target"
  elif [ -n "$legacy" ] && /usr/bin/codesign --force --strip-disallowed-xattrs \
      --identifier "$id" --sign "$legacy" "$target" >/dev/null 2>&1; then
    :
  else
    /usr/bin/codesign --force --strip-disallowed-xattrs --identifier "$id" --sign - "$target"
  fi
  /usr/bin/codesign --verify --strict "$target"
  echo "  ✓ Writer engine helper staged and signed: $HELPER_REL ($id)"
}

check_notarizable() {
  local bundle="$1" target="$1/$HELPER_REL" info ents
  [ -f "$target" ] || { echo "lusko-writer-helper: no helper in $bundle" >&2; exit 3; }
  info="$(/usr/bin/codesign -dvv "$target" 2>&1)"
  ents="$(/usr/bin/codesign -d --entitlements - "$target" 2>&1 || true)"
  grep -q '^Authority=Developer ID Application' <<<"$info" \
    || { echo "lusko-writer-helper: helper is not signed with a Developer ID Application identity" >&2; exit 3; }
  grep -Eq 'flags=0x[0-9a-f]+\(.*runtime' <<<"$info" \
    || { echo "lusko-writer-helper: helper lacks the hardened runtime" >&2; exit 3; }
  grep -q '^Timestamp=' <<<"$info" \
    || { echo "lusko-writer-helper: helper has no secure timestamp" >&2; exit 3; }
  if grep -q 'get-task-allow' <<<"$ents"; then
    echo "lusko-writer-helper: helper carries get-task-allow" >&2; exit 3
  fi
  echo "  ✓ Writer engine helper meets notarization signature requirements (Developer ID, runtime, timestamp, no get-task-allow)"
}

case "${1:-}" in
  build)             build ;;
  stage-sign)        shift; stage_sign "${1:?usage: $0 stage-sign <bundle> [devid] [legacy]}" "${2:-}" "${3:-}" ;;
  check-notarizable) shift; check_notarizable "${1:?bundle}" ;;
  *) echo "usage: $0 build|stage-sign|check-notarizable ..." >&2; exit 64 ;;
esac
