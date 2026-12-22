#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Solar-io
#
# lusko-check-vendor.sh [repo-root] — every vendored helper under Vendor/ must be built, complete and
# current for its PIN. The per-helper stage scripts only WARN on a missing or stale build (and the app
# then ships without the helper); a release must not. Exits 1 listing every problem.
#
#   Vendor/build-rclone      .complete: pin=<sha256 Vendor/rclone/PIN>, binary=<sha256 lusko-rclone>
#   Vendor/build-e2fsprogs   .complete: pin=<sha256 Vendor/e2fsprogs/PIN>, e2fsck=, resize2fs=
#   Vendor/ytdlp/build       .complete: pin=<sha256 Vendor/ytdlp/PIN>, ytdlp=, ffmpeg=, ffprobe=, qjs=
#   Vendor/llama/build       .complete: pin=<sha256 Vendor/llama/PIN>, binary=<sha256 lusko-llm>
#   Vendor/build-macos       MEGA SDK: .complete == recipe version, BUILD-INFO sdk_commit == the
#                            Vendor/mega-sdk gitlink, sdk_patches == hash of Tools/mega-sdk-patches
set -uo pipefail
ROOT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
V="$ROOT/Vendor"
bad=0
problem() { echo "  STALE/MISSING: $*" >&2; bad=$((bad + 1)); }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
# check_marker <name> <marker-dir> <pin-file> <key=path>...
check_marker() {
  local name="$1" dir="$2" pin="$3"; shift 3
  local c="$dir/.complete" rec
  [ -f "$c" ] || { problem "$name: no $c (build it; see the header of its Tools/ script)"; return; }
  [ -f "$pin" ] || { problem "$name: no PIN at $pin"; return; }
  grep -qx "pin=$(sha "$pin")" "$c" || problem "$name: built from a different PIN than $pin"
  for rec in "$@"; do
    [ -f "${rec#*=}" ] || { problem "$name: ${rec#*=} is missing"; continue; }
    grep -qx "${rec%%=*}=$(sha "${rec#*=}")" "$c" || problem "$name: ${rec#*=} does not match its recorded checksum"
  done
}
# A build made before the helper rename holds lusko-rclone / lusko-llm; the marker pins the bytes either way.
RCLONE_BIN="$V/build-rclone/lusko-rclone"; [ -f "$RCLONE_BIN" ] || [ ! -f "$V/build-rclone/lusko-rclone" ] || RCLONE_BIN="$V/build-rclone/lusko-rclone"
LLM_BIN="$V/llama/build/lusko-llm"; [ -f "$LLM_BIN" ] || [ ! -f "$V/llama/build/lusko-llm" ] || LLM_BIN="$V/llama/build/lusko-llm"
check_marker rclone "$V/build-rclone" "$V/rclone/PIN" "binary=$RCLONE_BIN"
check_marker e2fsprogs "$V/build-e2fsprogs" "$V/e2fsprogs/PIN" "e2fsck=$V/build-e2fsprogs/bin/e2fsck" "resize2fs=$V/build-e2fsprogs/bin/resize2fs"
check_marker llama "$V/llama/build" "$V/llama/PIN" "binary=$LLM_BIN"
check_marker downloader "$V/ytdlp/build" "$V/ytdlp/PIN" "ytdlp=$V/ytdlp/build/yt-dlp/yt-dlp_macos" "ffmpeg=$V/ytdlp/build/ffmpeg" "ffprobe=$V/ytdlp/build/ffprobe" "qjs=$V/ytdlp/build/qjs"

# MEGA SDK
M="$V/build-macos"
if [ ! -f "$M/.complete" ]; then
  problem "mega-sdk: no $M/.complete (Tools/build-mega-sdk-macos.sh, or link the cached build)"
else
  want_recipe="$(sed -n 's/^RECIPE_VERSION=\([0-9][0-9]*\).*/\1/p' "$ROOT/Tools/build-mega-sdk-macos.sh" | head -1)"
  [ "$(cat "$M/.complete")" = "$want_recipe" ] || problem "mega-sdk: recipe version $(cat "$M/.complete") != $want_recipe"
  want_sdk="$(git -C "$ROOT" ls-tree HEAD Vendor/mega-sdk 2>/dev/null | awk '{print $3}')"
  got_sdk="$(sed -n 's/^sdk_commit=//p' "$M/BUILD-INFO.txt" 2>/dev/null)"
  [ -n "$want_sdk" ] && [ "$got_sdk" = "$want_sdk" ] || problem "mega-sdk: built from SDK '$got_sdk', this checkout pins '$want_sdk'"
  patches=("$ROOT"/Tools/mega-sdk-patches/*.patch)
  want_tag=""; [ -e "${patches[0]}" ] && want_tag="-m$(cat "${patches[@]}" | shasum -a 256 | cut -c1-8)"
  got_tag="$(sed -n 's/^sdk_patches=//p' "$M/BUILD-INFO.txt" 2>/dev/null)"
  [ "$got_tag" = "$want_tag" ] || problem "mega-sdk: built with patch set '$got_tag', this checkout carries '$want_tag'"
  for lib in libSDKlib.a libmegathirdparty.a libmegabindings.a; do
    [ -s "$M/lib/$lib" ] || problem "mega-sdk: $M/lib/$lib is missing"
  done
  [ -n "$(find "$M/licenses" -type f -print -quit 2>/dev/null)" ] || problem "mega-sdk: $M/licenses is empty"
  [ -d "$M/modules/MEGASdk" ] || problem "mega-sdk: $M/modules/MEGASdk is missing"
fi

if [ "$bad" -gt 0 ]; then
  echo "lusko-check-vendor: $bad problem(s) under $V — refusing" >&2
  exit 1
fi
echo "lusko-check-vendor: rclone, e2fsprogs, llama, downloader and MEGA SDK are complete and current under $V"
