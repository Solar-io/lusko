#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Solar-io
#
# WP-H H0: packaging step for Lusko's rclone helper (docs/lusko/WPH-CLOUD-MOUNT.md §4.2).
#
#   lusko-rclone-helper.sh stage-sign <bundle> [<developer-id>] [<legacy-identity>]
#       Called by build.sh (sign_bundle). Copies the built helper to
#       <bundle>/Contents/Helpers/lusko-rclone and its notices to
#       <bundle>/Contents/Resources/Licenses/rclone/, then signs the helper the way build.sh signs
#       the fan helper: Developer ID => hardened runtime + secure timestamp + identifier
#       <bundle id>.rclone, no entitlements; else the legacy identity; else ad-hoc.
#       If no helper was built it prints a warning and exits 0, so the app still builds and
#       Contents/Helpers/lusko-rclone is simply absent (that absence is how Cloud Mount is
#       detected as unavailable). A helper that exists but cannot be staged or signed exits non-zero.
#       Source: Vendor/build-rclone (from Tools/lusko-build-rclone.sh), or LUSKO_RCLONE_PREBUILT=<dir>
#       holding `lusko-rclone` + `licenses/`, whose SHA-256 must equal PREBUILT_SHA256 in the PIN.
#   lusko-rclone-helper.sh collect-licenses <modules-file> <dest>
#       Writes each linked module's licence files plus MODULES.tsv. A module with no licence file
#       exits 4. modules-file lines are `module|version|dir`.
#   lusko-rclone-helper.sh check-notarizable <bundle>
#       Asserts what notarization requires of the nested helper: Developer ID authority, hardened
#       runtime, secure timestamp, no get-task-allow. Exits 3 if the helper is not so signed.
#
# Test/override env (optional): LUSKO_RCLONE_PIN, LUSKO_RCLONE_OUT.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
PIN_FILE="${LUSKO_RCLONE_PIN:-$HERE/Vendor/rclone/PIN}"
OUT="${LUSKO_RCLONE_OUT:-$HERE/Vendor/build-rclone}"
HELPER_REL="Contents/Helpers/lusko-rclone"
LICENSES_REL="Contents/Resources/Licenses/rclone"

warn() { echo "  ⚠ Cloud Mount helper: $*" >&2; }

collect_licenses() {
  local modules="$1" dest="$2" module version dir file count d
  mkdir -p "$dest"
  : > "$dest/MODULES.tsv"
  while IFS='|' read -r module version dir; do
    [ -n "$module" ] || continue
    d="$dest/$module@$version"
    count=0
    # swift/v2, like rclone itself, calls its MIT text COPYING. Unmatched globs stay
    # literal and are skipped by the -f test.
    for file in "$dir"/LICENSE* "$dir"/LICENCE* "$dir"/NOTICE* "$dir"/COPYING*; do
      if [ -f "$file" ] && [ -s "$file" ]; then
        mkdir -p "$d"
        cp "$file" "$d/"
        count=$((count + 1))
      fi
    done
    if [ "$count" -eq 0 ]; then
      echo "lusko-rclone-helper: missing licence for $module@$version — refusing" >&2
      return 4
    fi
    printf '%s\t%s\t%s\n' "$module" "$version" "$count" >> "$dest/MODULES.tsv"
  done < "$modules"
  # Module-cache files are 0444; later steps overwrite the staged copy.
  chmod -R u+w "$dest"
}

pin_value() { ( set +u; source "$PIN_FILE"; eval "printf '%s' \"\${$1:-}\"" ); }

# Sets SRC_BIN and SRC_LIC (paths may contain spaces), or returns 1 (with a warning).
resolve_source() {
  local pre="${LUSKO_RCLONE_PREBUILT:-}" want got pinsha
  if [ -n "$pre" ]; then
    want="$(pin_value PREBUILT_SHA256)"
    if [ -z "$want" ]; then
      echo "lusko-rclone-helper: LUSKO_RCLONE_PREBUILT is set but the PIN has no PREBUILT_SHA256 — refusing" >&2
      exit 3
    fi
    [ -f "$pre/lusko-rclone" ] || [ ! -f "$pre/lusko-rclone" ] || PRE_BIN="$pre/lusko-rclone"  # pre-rename prebuilt dir
    PRE_BIN="${PRE_BIN:-$pre/lusko-rclone}"
    [ -f "$PRE_BIN" ] && [ -d "$pre/licenses" ] \
      || { echo "lusko-rclone-helper: $pre must hold lusko-rclone and licenses/ — refusing" >&2; exit 3; }
    got="$(shasum -a 256 "$PRE_BIN" | cut -d' ' -f1)"
    if [ "$got" != "$want" ]; then
      echo "lusko-rclone-helper: prebuilt sha256 MISMATCH (want $want, got $got) — refusing" >&2
      exit 3
    fi
    SRC_BIN="$PRE_BIN"; SRC_LIC="$pre/licenses"
    return 0
  fi
  if [ ! -f "$OUT/.complete" ]; then
    warn "not built (no $OUT/.complete). The app builds without it; Cloud Mount will be unavailable."
    warn "to include it: Tools/lusko-build-rclone.sh (needs Go), or LUSKO_RCLONE_PREBUILT=<dir>."
    return 1
  fi
  pinsha="$(shasum -a 256 "$PIN_FILE" | cut -d' ' -f1)"
  if ! grep -qx "pin=$pinsha" "$OUT/.complete"; then
    warn "Vendor/build-rclone was built from a different PIN; skipping it. Re-run Tools/lusko-build-rclone.sh."
    return 1
  fi
  # A Vendor/build-rclone built before the rename holds `lusko-rclone`; the bytes are what the marker pins, so use it as is
  # (the bundle copy is named lusko-rclone either way).
  [ -f "$OUT/lusko-rclone" ] || [ ! -f "$OUT/lusko-rclone" ] || OUT_BIN="$OUT/lusko-rclone"
  OUT_BIN="${OUT_BIN:-$OUT/lusko-rclone}"
  got="$(shasum -a 256 "$OUT_BIN" | cut -d' ' -f1)"
  if ! grep -qx "binary=$got" "$OUT/.complete"; then
    echo "lusko-rclone-helper: $OUT_BIN does not match its recorded checksum — refusing" >&2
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
  [ -d "$bundle/Contents" ] || { echo "lusko-rclone-helper: $bundle is not an app bundle" >&2; exit 1; }
  resolve_source || return 0
  id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$bundle/Contents/Info.plist" 2>/dev/null || echo cloud.noet.lusko).rclone"
  target="$bundle/$HELPER_REL"
  mkdir -p "$bundle/Contents/Helpers" "$bundle/$LICENSES_REL"
  rm -f "$target"
  cp "$SRC_BIN" "$target"
  chmod 0755 "$target"
  rm -rf "$bundle/$LICENSES_REL"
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
  echo "  ✓ Cloud Mount helper staged and signed: $HELPER_REL ($id)"
}

check_notarizable() {
  local bundle="$1" target="$1/$HELPER_REL" info ents
  [ -f "$target" ] || { echo "lusko-rclone-helper: no helper in $bundle" >&2; exit 3; }
  info="$(/usr/bin/codesign -dvv "$target" 2>&1)"
  ents="$(/usr/bin/codesign -d --entitlements - "$target" 2>&1 || true)"
  grep -q '^Authority=Developer ID Application' <<<"$info" \
    || { echo "lusko-rclone-helper: helper is not signed with a Developer ID Application identity" >&2; exit 3; }
  grep -Eq 'flags=0x[0-9a-f]+\(.*runtime' <<<"$info" \
    || { echo "lusko-rclone-helper: helper lacks the hardened runtime" >&2; exit 3; }
  grep -q '^Timestamp=' <<<"$info" \
    || { echo "lusko-rclone-helper: helper has no secure timestamp" >&2; exit 3; }
  if grep -q 'get-task-allow' <<<"$ents"; then
    echo "lusko-rclone-helper: helper carries get-task-allow" >&2; exit 3
  fi
  echo "  ✓ helper meets notarization signature requirements (Developer ID, runtime, timestamp, no get-task-allow)"
}

case "${1:-}" in
  stage-sign)        shift; stage_sign "${1:?usage: $0 stage-sign <bundle> [devid] [legacy]}" "${2:-}" "${3:-}" ;;
  collect-licenses)  shift; collect_licenses "${1:?modules file}" "${2:?dest}" ;;
  check-notarizable) shift; check_notarizable "${1:?bundle}" ;;
  *) echo "usage: $0 stage-sign|collect-licenses|check-notarizable ..." >&2; exit 64 ;;
esac
