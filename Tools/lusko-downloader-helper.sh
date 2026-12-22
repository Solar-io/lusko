#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Solar-io
#
# WP-I packaging step for Lusko's Downloader engine (docs/lusko/WPI-DOWNLOADER.md §4.1, §7).
#
#   lusko-downloader-helper.sh fetch
#       Downloads the pinned yt-dlp (onedir release zip), ffmpeg, ffprobe and qjs named in
#       Vendor/ytdlp/PIN, checks each archive's SHA-256 against the PIN, unpacks them into
#       Vendor/ytdlp/build/ and writes Vendor/ytdlp/build/.complete. A checksum mismatch discards
#       the archive and exits 3. Needs the network; build.sh never calls it.
#   lusko-downloader-helper.sh stage-sign <bundle> [<developer-id>] [<legacy-identity>]
#       Called by build.sh (sign_bundle). Copies the fetched tree into
#       <bundle>/Contents/Resources/Downloader/yt-dlp/ and <bundle>/Contents/Helpers/{ffmpeg,ffprobe,qjs}, builds the
#       lusko-js sandbox (Tools/lusko-js) into Contents/Helpers, copies the notices into
#       <bundle>/Contents/Resources/Licenses/downloader/, then signs it. If nothing was fetched it
#       prints a warning and exits 0, so the app still builds and the Downloader reports
#       "unavailable" (that absence is the signal, as for the rclone helper).
#   lusko-downloader-helper.sh check-notarizable <bundle>
#       Asserts what notarization requires: Developer ID authority, hardened runtime, secure
#       timestamp and no get-task-allow on every nested Mach-O; the three Python.framework symlinks
#       present; and that the yt-dlp executable carries disable-library-validation and nothing else.
#       Exits 3 on the first failure. Does NOT submit anything to Apple.
#
# THE SIGNING RECIPE is the one that was accepted by Apple's notary service in the D0 spike
# (spec §7). Upstream's zip flattens three symlinks of Python.framework (Python, Resources,
# Versions/Current) into real copies, and signed as shipped the framework is rejected ("signature
# of the binary is invalid"). So, on the STAGED copy only:
#   1. recreate the three symlinks,
#   2. sign every inner Mach-O (.so, .dylib, _internal/Python),
#   3. sign Python.framework as a BUNDLE,
#   4. sign the yt-dlp_macos executable LAST, with only com.apple.security.cs.disable-library-validation
#      (Resources/LuskoDownloader.entitlements). Signing it earlier would be invalidated by step 3.
# Developer ID => hardened runtime + secure timestamp; else the legacy identity; else ad-hoc,
# exactly as the rclone helper does it.
#
# Test/override env (optional): LUSKO_DL_PIN, LUSKO_DL_OUT, LUSKO_DL_DOWNLOADS (a directory of
# already-downloaded archives, named by their URL basename, used instead of the network).
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
PIN_FILE="${LUSKO_DL_PIN:-$HERE/Vendor/ytdlp/PIN}"
OUT="${LUSKO_DL_OUT:-$HERE/Vendor/ytdlp/build}"
NOTICES="${LUSKO_DL_NOTICES:-$HERE/Vendor/ytdlp/licenses}"
ENTITLEMENTS="${LUSKO_DL_ENTITLEMENTS:-$HERE/Resources/LuskoDownloader.entitlements}"
HELPERS_REL="Contents/Helpers"
# The yt-dlp onedir tree goes under Resources, NOT Contents/Helpers (which the D0 spec named). The outer
# `codesign` of the app treats every file under Contents/Helpers as code and refuses the tree's data
# files ("code object is not signed at all ... base_library.zip, py.typed"). Under Resources they are
# sealed as resources, and every Mach-O in the tree is signed individually below, which is what the
# notary service checks. ffmpeg and ffprobe are single signed executables and stay in Helpers.
YTDLP_REL="Contents/Resources/Downloader/yt-dlp"
LICENSES_REL="Contents/Resources/Licenses/downloader"

warn() { echo "  ⚠ Downloader helper: $*" >&2; }

pin_value() { ( set +u; source "$PIN_FILE"; eval "printf '%s' \"\${$1:-}\"" ); }
sha256_of() { shasum -a 256 "$1" | cut -d' ' -f1; }

# --- fetch -------------------------------------------------------------------------------------

# fetch_archive <url> <sha256> <dest> : leaves a VERIFIED archive at dest, or exits 3.
fetch_archive() {
  local url="$1" want="$2" dest="$3" name got
  name="$(basename "$url")"
  if [ -n "${LUSKO_DL_DOWNLOADS:-}" ]; then
    cp "$LUSKO_DL_DOWNLOADS/$name" "$dest" || { echo "lusko-downloader-helper: $LUSKO_DL_DOWNLOADS/$name not found" >&2; exit 3; }
  else
    /usr/bin/curl -fsSL --retry 3 --max-time 600 -o "$dest" "$url" \
      || { echo "lusko-downloader-helper: download failed: $url" >&2; rm -f "$dest"; exit 2; }
  fi
  got="$(sha256_of "$dest")"
  if [ "$got" != "$want" ]; then
    echo "lusko-downloader-helper: sha256 MISMATCH for $name (want $want, got $got) — refusing" >&2
    rm -f "$dest"
    exit 3
  fi
}

fetch() {
  local url sha
  [ -f "$PIN_FILE" ] || { echo "lusko-downloader-helper: no PIN at $PIN_FILE" >&2; exit 1; }
  work="$(mktemp -d)"   # global on purpose: the EXIT trap runs after this function has returned
  trap 'rm -rf "${work:-}"' EXIT
  fetch_archive "$(pin_value YTDLP_URL)"   "$(pin_value YTDLP_SHA256)"   "$work/yt-dlp.zip"
  fetch_archive "$(pin_value FFMPEG_URL)"  "$(pin_value FFMPEG_SHA256)"  "$work/ffmpeg.zip"
  fetch_archive "$(pin_value FFPROBE_URL)" "$(pin_value FFPROBE_SHA256)" "$work/ffprobe.zip"
  fetch_archive "$(pin_value QJS_URL)"     "$(pin_value QJS_SHA256)"     "$work/qjs"   # a bare executable

  rm -rf "$OUT"
  mkdir -p "$OUT/yt-dlp" "$OUT/licenses"
  /usr/bin/ditto -x -k "$work/yt-dlp.zip" "$OUT/yt-dlp"
  mkdir -p "$work/ff" "$work/fp"
  /usr/bin/ditto -x -k "$work/ffmpeg.zip" "$work/ff"
  /usr/bin/ditto -x -k "$work/ffprobe.zip" "$work/fp"
  [ -f "$OUT/yt-dlp/yt-dlp_macos" ] && [ -f "$work/ff/ffmpeg" ] && [ -f "$work/fp/ffprobe" ] \
    || { echo "lusko-downloader-helper: an archive did not unpack to the expected files" >&2; rm -rf "$OUT"; exit 3; }
  cp "$work/ff/ffmpeg" "$OUT/ffmpeg"; cp "$work/fp/ffprobe" "$OUT/ffprobe"; cp "$work/qjs" "$OUT/qjs"
  chmod 0755 "$OUT/yt-dlp/yt-dlp_macos" "$OUT/ffmpeg" "$OUT/ffprobe" "$OUT/qjs"

  cp "$NOTICES"/*.txt "$OUT/licenses/"
  [ -f "$OUT/yt-dlp/_internal/THIRD_PARTY_LICENSES.txt" ] \
    && cp "$OUT/yt-dlp/_internal/THIRD_PARTY_LICENSES.txt" "$OUT/licenses/"
  {
    echo "pin=$(sha256_of "$PIN_FILE")"
    echo "ytdlp=$(sha256_of "$OUT/yt-dlp/yt-dlp_macos")"
    echo "ffmpeg=$(sha256_of "$OUT/ffmpeg")"
    echo "ffprobe=$(sha256_of "$OUT/ffprobe")"
    echo "qjs=$(sha256_of "$OUT/qjs")"
  } > "$OUT/.complete"
  echo "  ✓ Downloader engine fetched: yt-dlp $(pin_value YTDLP_VERSION), ffmpeg $(pin_value FFMPEG_VERSION), qjs $(pin_value QJS_VERSION) ($OUT)"
}

# --- stage + sign ------------------------------------------------------------------------------

# Returns 1 (with a warning) when there is nothing usable to stage; exits 3 on a tampered tree.
resolve_source() {
  local rec
  if [ ! -f "$OUT/.complete" ]; then
    warn "not fetched (no $OUT/.complete). The app builds without it; the Downloader will be unavailable."
    warn "to include it: Tools/lusko-downloader-helper.sh fetch"
    return 1
  fi
  if ! grep -qx "pin=$(sha256_of "$PIN_FILE")" "$OUT/.complete"; then
    warn "the fetched engine is from a different PIN; skipping it. Re-run Tools/lusko-downloader-helper.sh fetch."
    return 1
  fi
  for rec in "ytdlp=$OUT/yt-dlp/yt-dlp_macos" "ffmpeg=$OUT/ffmpeg" "ffprobe=$OUT/ffprobe" "qjs=$OUT/qjs"; do
    if [ ! -f "${rec#*=}" ] || ! grep -qx "${rec%%=*}=$(sha256_of "${rec#*=}")" "$OUT/.complete"; then
      echo "lusko-downloader-helper: ${rec#*=} does not match its recorded checksum — refusing" >&2
      exit 3
    fi
  done
}

codesign_retry() {
  local attempt
  for attempt in 1 2 3; do
    /usr/bin/codesign ${LUSKO_CODESIGN_KC_ARG:-} "$@" && return 0
    [ "$attempt" -lt 3 ] && { echo "  helper signing failed; retrying ($((attempt + 1))/3)" >&2; sleep "$attempt"; }
  done
  return 1
}

# Step 1. Upstream's zip has real copies where Python.framework needs symlinks.
fix_framework_symlinks() {
  local fw="$1/_internal/Python.framework" ver
  [ -d "$fw/Versions" ] || return 0
  ver="$(cd "$fw/Versions" && ls -d [0-9]* | head -1)"
  [ -n "$ver" ] && [ -f "$fw/Versions/$ver/Python" ] && [ -d "$fw/Versions/$ver/Resources" ] \
    || { echo "lusko-downloader-helper: Python.framework has an unexpected layout" >&2; exit 3; }
  rm -rf "$fw/Python" "$fw/Resources" "$fw/Versions/Current"
  ln -s "$ver" "$fw/Versions/Current"
  ln -s "Versions/Current/Python" "$fw/Python"
  ln -s "Versions/Current/Resources" "$fw/Resources"
}

# sign_one <identity-id|""> <entitlements|""> <path> ; uses DEVID / LEGACY from the caller.
sign_one() {
  local ident="$1" ents="$2" target="$3" args=(--force --strip-disallowed-xattrs)
  [ -n "$ident" ] && args+=(--identifier "$ident")
  [ -n "$ents" ] && args+=(--entitlements "$ents")
  if [ -n "$DEVID" ]; then
    codesign_retry "${args[@]}" --options runtime --timestamp --sign "$DEVID" "$target"
  elif [ -n "$LEGACY" ] && /usr/bin/codesign "${args[@]}" --sign "$LEGACY" "$target" >/dev/null 2>&1; then
    :
  else
    /usr/bin/codesign "${args[@]}" --sign - "$target"
  fi
}

# Every Mach-O under <dir> that is not inside Python.framework and not the yt-dlp executable.
inner_macho() {
  local dir="$1" f
  while IFS= read -r -d '' f; do
    case "$f" in */Python.framework/*|"$dir/yt-dlp_macos") continue ;; esac
    if /usr/bin/file -b "$f" | grep -q 'Mach-O'; then printf '%s\0' "$f"; fi
  done < <(find "$dir" -type f -print0)
}

stage_sign() {
  local bundle="$1" id y f count=0
  DEVID="${2:-}"; LEGACY="${3:-}"
  [ -d "$bundle/Contents" ] || { echo "lusko-downloader-helper: $bundle is not an app bundle" >&2; exit 1; }
  resolve_source || return 0
  [ -f "$ENTITLEMENTS" ] || { echo "lusko-downloader-helper: missing $ENTITLEMENTS" >&2; exit 1; }
  id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$bundle/Contents/Info.plist" 2>/dev/null || echo cloud.noet.lusko)"
  y="$bundle/$YTDLP_REL"

  rm -rf "$y" "$bundle/$HELPERS_REL/ffmpeg" "$bundle/$HELPERS_REL/ffprobe" "$bundle/$HELPERS_REL/qjs" "$bundle/$HELPERS_REL/lusko-js" "$bundle/$LICENSES_REL"
  mkdir -p "$bundle/$HELPERS_REL" "$bundle/$LICENSES_REL" "$(dirname "$y")"
  /usr/bin/ditto "$OUT/yt-dlp" "$y"
  cp "$OUT/ffmpeg" "$bundle/$HELPERS_REL/ffmpeg"
  cp "$OUT/ffprobe" "$bundle/$HELPERS_REL/ffprobe"
  cp "$OUT/qjs" "$bundle/$HELPERS_REL/qjs"
  # The only way qjs is run: a deny-by-default sandbox (docs/lusko/WPI-DOWNLOADER.md §14).
  /usr/bin/xcrun clang -Wall -Werror -Os -target arm64-apple-macosx14.0 -o "$bundle/$HELPERS_REL/lusko-js" "$HERE/Tools/lusko-js/lusko-js.c" \
    || { echo "lusko-downloader-helper: lusko-js did not compile" >&2; exit 1; }
  chmod 0755 "$bundle/$HELPERS_REL/ffmpeg" "$bundle/$HELPERS_REL/ffprobe" "$bundle/$HELPERS_REL/qjs"
  cp "$OUT/licenses/"* "$bundle/$LICENSES_REL/"
  # Lusko's yt-dlp plugins (plain Python, sealed by the app signature): LuskoDLHelpers.pluginArguments.
  rm -rf "$bundle/Contents/Resources/Downloader/plugins"
  /usr/bin/ditto "$HERE/Resources/Downloader/plugins" "$bundle/Contents/Resources/Downloader/plugins"

  fix_framework_symlinks "$y"                                   # 1
  while IFS= read -r -d '' f; do sign_one "" "" "$f"; count=$((count + 1)); done < <(inner_macho "$y")   # 2
  if [ -d "$y/_internal/Python.framework" ]; then
    sign_one "" "" "$y/_internal/Python.framework"              # 3
  fi
  sign_one "$id.yt-dlp" "$ENTITLEMENTS" "$y/yt-dlp_macos"       # 4 (last)
  sign_one "$id.ffmpeg" "" "$bundle/$HELPERS_REL/ffmpeg"
  sign_one "$id.ffprobe" "" "$bundle/$HELPERS_REL/ffprobe"
  sign_one "$id.qjs" "" "$bundle/$HELPERS_REL/qjs"              # an interpreter, no JIT: no entitlement
  sign_one "$id.js" "" "$bundle/$HELPERS_REL/lusko-js"

  /usr/bin/codesign --verify --deep --strict "$y/yt-dlp_macos"
  [ -d "$y/_internal/Python.framework" ] && /usr/bin/codesign --verify --deep --strict "$y/_internal/Python.framework"
  /usr/bin/codesign --verify --strict "$bundle/$HELPERS_REL/ffmpeg"
  /usr/bin/codesign --verify --strict "$bundle/$HELPERS_REL/ffprobe"
  /usr/bin/codesign --verify --strict "$bundle/$HELPERS_REL/qjs"
  /usr/bin/codesign --verify --strict "$bundle/$HELPERS_REL/lusko-js"
  echo "  ✓ Downloader engine staged and signed: $YTDLP_REL, ffmpeg, ffprobe, qjs, lusko-js ($count inner Mach-O files, $id)"
}

# --- check-notarizable -------------------------------------------------------------------------

check_one() { # <path> : the signature facts notarization needs of one Mach-O
  local target="$1" info ents
  info="$(/usr/bin/codesign -dvv "$target" 2>&1)" || { echo "lusko-downloader-helper: $target is not signed" >&2; exit 3; }
  ents="$(/usr/bin/codesign -d --entitlements - "$target" 2>&1 || true)"
  grep -q '^Authority=Developer ID Application' <<<"$info" \
    || { echo "lusko-downloader-helper: $target is not signed with a Developer ID Application identity" >&2; exit 3; }
  grep -Eq 'flags=0x[0-9a-f]+\(.*runtime' <<<"$info" \
    || { echo "lusko-downloader-helper: $target lacks the hardened runtime" >&2; exit 3; }
  grep -q '^Timestamp=' <<<"$info" \
    || { echo "lusko-downloader-helper: $target has no secure timestamp" >&2; exit 3; }
  if grep -q 'get-task-allow' <<<"$ents"; then
    echo "lusko-downloader-helper: $target carries get-task-allow" >&2; exit 3
  fi
}

check_notarizable() {
  local bundle="$1" y="$1/$YTDLP_REL" fw f n=0 ents
  [ -f "$y/yt-dlp_macos" ] || { echo "lusko-downloader-helper: no yt-dlp in $bundle" >&2; exit 3; }
  fw="$y/_internal/Python.framework"
  if [ -d "$fw" ]; then
    for f in Python Resources Versions/Current; do
      [ -L "$fw/$f" ] || { echo "lusko-downloader-helper: $fw/$f is not a symlink (upstream's flattened copy was not repaired)" >&2; exit 3; }
    done
  fi
  while IFS= read -r -d '' f; do check_one "$f"; n=$((n + 1)); done < <(inner_macho "$y")
  check_one "$y/yt-dlp_macos"; check_one "$bundle/$HELPERS_REL/ffmpeg"; check_one "$bundle/$HELPERS_REL/ffprobe"; check_one "$bundle/$HELPERS_REL/qjs"; check_one "$bundle/$HELPERS_REL/lusko-js"
  [ -d "$fw" ] && check_one "$fw"
  ents="$(/usr/bin/codesign -d --entitlements - "$y/yt-dlp_macos" 2>&1 || true)"
  grep -q 'com.apple.security.cs.disable-library-validation' <<<"$ents" \
    || { echo "lusko-downloader-helper: yt-dlp lacks disable-library-validation, so its Python will not load" >&2; exit 3; }
  [ "$(grep -c 'com.apple.security' <<<"$ents")" -eq 1 ] \
    || { echo "lusko-downloader-helper: yt-dlp carries entitlements beyond disable-library-validation" >&2; exit 3; }
  echo "  ✓ Downloader engine meets notarization signature requirements ($((n + 5)) Mach-O files plus Python.framework; Developer ID, runtime, timestamp, no get-task-allow, symlinks intact)"
}

case "${1:-}" in
  fetch)             shift; fetch ;;
  stage-sign)        shift; stage_sign "${1:?usage: $0 stage-sign <bundle> [devid] [legacy]}" "${2:-}" "${3:-}" ;;
  check-notarizable) shift; check_notarizable "${1:?bundle}" ;;
  *) echo "usage: $0 fetch|stage-sign|check-notarizable ..." >&2; exit 64 ;;
esac
