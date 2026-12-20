#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Lusko
#
# I8.0: packaging step for Lusko's e2fsprogs helpers (docs/plans/LUSKO_FLASH_SHRINK_DESIGN.md §1).
#
#   lusko-e2fs-helper.sh stage-sign <bundle> [<developer-id>] [<legacy-identity>]
#       Called by build.sh (sign_bundle). Copies e2fsck and resize2fs to <bundle>/Contents/Helpers/e2fs/
#       and the licences to <bundle>/Contents/Resources/Licenses/e2fsprogs/, then signs each the way
#       build.sh signs the rclone helper: Developer ID => hardened runtime + secure timestamp +
#       identifier <bundle id>.e2fsck / .resize2fs, no entitlements; else the legacy identity; else
#       ad-hoc. mke2fs and debugfs are test-only and are NEVER staged. If nothing was built it prints
#       a warning and exits 0 (the absence of Contents/Helpers/e2fs is how shrink/expand are detected
#       as unavailable). A build that exists but cannot be staged or signed exits non-zero.
#       Source: Vendor/build-e2fsprogs (from Tools/lusko-build-e2fsprogs.sh).
#   lusko-e2fs-helper.sh check-notarizable <bundle>
#       Asserts, for BOTH helpers: Developer ID authority, hardened runtime, secure timestamp, no
#       get-task-allow. Exits 3 otherwise.
#   lusko-e2fs-helper.sh collect-licenses <dest>
#       Copies the build's licence files to <dest>. Exits 4 if NOTICE is missing or empty.
#
# Test/override env (optional): LUSKO_E2FS_PIN, LUSKO_E2FS_OUT.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
PIN_FILE="${LUSKO_E2FS_PIN:-$HERE/Vendor/e2fsprogs/PIN}"
OUT="${LUSKO_E2FS_OUT:-$HERE/Vendor/build-e2fsprogs}"
HELPERS_REL="Contents/Helpers/e2fs"
LICENSES_REL="Contents/Resources/Licenses/e2fsprogs"
STAGED_NAMES="e2fsck resize2fs"

warn() { echo "  ⚠ e2fsprogs helpers: $*" >&2; }

codesign_retry() {
  local attempt
  for attempt in 1 2 3; do
    /usr/bin/codesign ${LUSKO_CODESIGN_KC_ARG:-} "$@" && return 0
    [ "$attempt" -lt 3 ] && { echo "  helper signing failed; retrying ($((attempt + 1))/3)" >&2; sleep "$attempt"; }
  done
  return 1
}

collect_licenses() {
  local dest="$1"
  [ -s "$OUT/licenses/NOTICE" ] || { echo "lusko-e2fs-helper: no NOTICE in $OUT/licenses — refusing" >&2; return 4; }
  mkdir -p "$dest"
  cp -R "$OUT/licenses/." "$dest/"
  chmod -R u+w "$dest"
}

# Returns 1 (with a warning) when there is no usable build; exits 3 when the build is tampered with.
verify_build() {
  local pinsha name got
  if [ ! -f "$OUT/.complete" ]; then
    warn "not built (no $OUT/.complete). The app builds without it; Shrink and Expand will be unavailable."
    warn "to include it: Tools/lusko-build-e2fsprogs.sh"
    return 1
  fi
  pinsha="$(shasum -a 256 "$PIN_FILE" | cut -d' ' -f1)"
  if ! grep -qx "pin=$pinsha" "$OUT/.complete"; then
    warn "Vendor/build-e2fsprogs was built from a different PIN; skipping it. Re-run Tools/lusko-build-e2fsprogs.sh."
    return 1
  fi
  for name in $STAGED_NAMES; do
    got="$(shasum -a 256 "$OUT/bin/$name" | cut -d' ' -f1)"
    if ! grep -qx "$name=$got" "$OUT/.complete"; then
      echo "lusko-e2fs-helper: $OUT/bin/$name does not match its recorded checksum — refusing" >&2
      exit 3
    fi
  done
}

stage_sign() {
  local bundle="$1" devid="${2:-}" legacy="${3:-}" bid name target id
  [ -d "$bundle/Contents" ] || { echo "lusko-e2fs-helper: $bundle is not an app bundle" >&2; exit 1; }
  verify_build || return 0
  bid="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$bundle/Contents/Info.plist" 2>/dev/null || echo cloud.noet.lusko)"
  rm -rf "$bundle/$HELPERS_REL" "$bundle/$LICENSES_REL"
  mkdir -p "$bundle/$HELPERS_REL" "$bundle/$LICENSES_REL"
  collect_licenses "$bundle/$LICENSES_REL"
  for name in $STAGED_NAMES; do
    target="$bundle/$HELPERS_REL/$name"
    id="$bid.$name"
    cp "$OUT/bin/$name" "$target"
    chmod 0755 "$target"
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
  done
  echo "  ✓ e2fsprogs helpers staged and signed: $HELPERS_REL/{${STAGED_NAMES// /,}} ($bid.*)"
}

check_notarizable() {
  local bundle="$1" name target info ents
  for name in $STAGED_NAMES; do
    target="$bundle/$HELPERS_REL/$name"
    [ -f "$target" ] || { echo "lusko-e2fs-helper: no $name in $bundle" >&2; exit 3; }
    info="$(/usr/bin/codesign -dvv "$target" 2>&1)"
    ents="$(/usr/bin/codesign -d --entitlements - "$target" 2>&1 || true)"
    grep -q '^Authority=Developer ID Application' <<<"$info" \
      || { echo "lusko-e2fs-helper: $name is not signed with a Developer ID Application identity" >&2; exit 3; }
    grep -Eq 'flags=0x[0-9a-f]+\(.*runtime' <<<"$info" \
      || { echo "lusko-e2fs-helper: $name lacks the hardened runtime" >&2; exit 3; }
    grep -q '^Timestamp=' <<<"$info" \
      || { echo "lusko-e2fs-helper: $name has no secure timestamp" >&2; exit 3; }
    if grep -q 'get-task-allow' <<<"$ents"; then
      echo "lusko-e2fs-helper: $name carries get-task-allow" >&2; exit 3
    fi
  done
  echo "  ✓ e2fsprogs helpers meet notarization signature requirements (Developer ID, runtime, timestamp, no get-task-allow)"
}

case "${1:-}" in
  stage-sign)        shift; stage_sign "${1:?usage: $0 stage-sign <bundle> [devid] [legacy]}" "${2:-}" "${3:-}" ;;
  check-notarizable) shift; check_notarizable "${1:?bundle}" ;;
  collect-licenses)  shift; collect_licenses "${1:?dest}" ;;
  *) echo "usage: $0 stage-sign|check-notarizable|collect-licenses ..." >&2; exit 64 ;;
esac
