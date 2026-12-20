#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Lusko
#
# I8.2: fetches the pinned Raspberry Pi OS Lite (arm64) image for the `pi.roundtrip` case
# (docs/plans/LUSKO_FLASH_SHRINK_DESIGN.md §6) and decompresses it to build/shrink-fixtures/pi.img.
#
#   Tests/Fixtures/shrink/fetch-pi-image.sh
#
# The SHA-256 below is the one raspberrypi.com publishes beside the download (…img.xz.sha256, read
# 2026-10-16); the script refuses a download that does not match it. ~480 MB down, ~2.7 GB on disk.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/../../.." && pwd)"
OUT="${1:-$HERE/build/shrink-fixtures}"
NAME="2026-10-06-raspios-trixie-arm64-lite.img.xz"
URL="https://downloads.raspberrypi.com/raspios_lite_arm64/images/raspios_lite_arm64-2026-10-06/$NAME"
SHA256="483db18a48da399b5b7022ffae9a07bc6d99daab30e593aedac09b69ff422843"
CACHE="${LUSKO_SHRINK_FIXTURE_CACHE:-$HOME/Library/Caches/lusko-shrink-fixtures}"
mkdir -p "$CACHE" "$OUT"
ARCHIVE="$CACHE/raspios-2026-10-06-lite-arm64.img.xz"
if [ -f "$OUT/pi.img" ] && [ -f "$OUT/pi.img.source" ] && grep -qx "$SHA256" "$OUT/pi.img.source"; then echo "fetch-pi-image: up to date ($OUT/pi.img)"; exit 0; fi
if [ ! -f "$ARCHIVE" ]; then
  curl -fsSL --max-time 1800 -o "$ARCHIVE.part" "$URL"
  mv "$ARCHIVE.part" "$ARCHIVE"
fi
GOT="$(shasum -a 256 "$ARCHIVE" | cut -d' ' -f1)"
if [ "$GOT" != "$SHA256" ]; then
  echo "fetch-pi-image: sha256 MISMATCH (want $SHA256, got $GOT) — refusing" >&2
  rm -f "$ARCHIVE"
  exit 3
fi
xz -dc "$ARCHIVE" > "$OUT/pi.img.part"
mv "$OUT/pi.img.part" "$OUT/pi.img"
echo "$SHA256" > "$OUT/pi.img.source"
echo "fetch-pi-image: $(stat -f %z "$OUT/pi.img") bytes in $OUT/pi.img"
