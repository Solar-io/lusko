#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Lusko
#
# I8.2: builds the ext partition fixtures for the shrink tests (docs/plans/LUSKO_FLASH_SHRINK_DESIGN.md §6)
# with the TEST-ONLY mke2fs/debugfs from Tools/lusko-build-e2fsprogs.sh. Files only: nothing is attached,
# nothing needs root. The Swift suite lays MBR/GPT tables around these partitions with its own writer.
#
#   Tests/Fixtures/shrink/make-fixtures.sh [<outdir>]      default: build/shrink-fixtures
#
# Each fixture is a 160 MiB ext partition (4 KiB blocks, 16 MiB block groups, so 10 groups) holding:
#   /etc/hostname                one line
#   /data/blob.bin               24 MiB of random bytes
#   /data/many/f000..f199        small files
#   /data/tail.bin               3 MiB of random bytes, FORCED INTO THE LAST BLOCK GROUP
# tail.bin is why `resize2fs 'file?offset=N'` (H1) cannot hide: shrinking has to MOVE it, and a
# filesystem that lost its tail still passes `e2fsck -fn`. <name>.expect records the SHA-256s.
#
# Fixtures: ext4.part ext3.part ext2.part needs-recovery.part corrupt.part
set -euo pipefail
HERE="$(cd "$(dirname "$0")/../../.." && pwd)"
BIN="${LUSKO_E2FS_BIN:-$HERE/Vendor/build-e2fsprogs/bin}"
OUT="${1:-$HERE/build/shrink-fixtures}"
for tool in mke2fs debugfs e2fsck; do
  [ -x "$BIN/$tool" ] || { echo "make-fixtures: $BIN/$tool missing (run Tools/lusko-build-e2fsprogs.sh)" >&2; exit 2; }
done
STAMP="$(shasum -a 256 "$0" "$BIN/mke2fs" "$BIN/debugfs" "$BIN/e2fsck" | shasum -a 256 | cut -d' ' -f1)"
if [ -f "$OUT/.complete" ] && grep -qx "$STAMP" "$OUT/.complete"; then echo "make-fixtures: up to date ($OUT)"; exit 0; fi
mkdir -p "$OUT"; rm -f "$OUT"/*.part "$OUT"/*.expect "$OUT/.complete"   # pi.img (fetch-pi-image.sh) lives here too
W="$(mktemp -d "${TMPDIR:-/tmp}/lusko-shrink-fx.XXXXXX")"
trap 'rm -rf "$W"' EXIT

sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
rand() { head -c "$2" /dev/urandom > "$1"; }

# The tree mke2fs -d copies in. blob.bin lands in the first groups.
mkdir -p "$W/tree/etc" "$W/tree/data/many"
echo "lusko-shrink-fixture" > "$W/tree/etc/hostname"
rand "$W/tree/data/blob.bin" $((24 * 1024 * 1024))
i=0; while [ $i -lt 200 ]; do printf 'file %03d %s\n' $i "$(head -c 40 /dev/urandom | base64)" > "$W/tree/data/many/f$(printf %03d $i)"; i=$((i + 1)); done
rand "$W/tail.bin" $((3 * 1024 * 1024))
BLOB_SHA="$(sha "$W/tree/data/blob.bin")"
TAIL_SHA="$(sha "$W/tail.bin")"
HOST_SHA="$(sha "$W/tree/etc/hostname")"

LAST_GROUP_START=$((9 * 4096))   # first block of group 9 (of 0..9)

build() { # <name> <mke2fs -t type>
  local name="$1" type="$2" img="$OUT/$1.part"
  rm -f "$img"
  "$BIN/mke2fs" -q -t "$type" -b 4096 -g 4096 -L "fx-$name" -U 11111111-2222-3333-4444-555555555555 -d "$W/tree" -F "$img" 160M
  # Fill exactly the free space of groups 0..8 with a throwaway file, so tail.bin can only be placed in
  # group 9, then free the filler. (`write` copies holes as holes, so the filler is random, not zeros.)
  local stats total g9
  stats="$("$BIN/debugfs" -R stats "$img" 2>/dev/null)"
  total="$(awk '/^Free blocks:/ {print $3}' <<<"$stats")"
  g9="$(awk '/^ Group  9:/ {getline; print $1}' <<<"$stats")"
  local slack=0; [ "$type" = ext4 ] || slack=128   # indirect-mapped files need extra index blocks
  rand "$W/filler.bin" $(( (total - g9 - slack) * 4096 ))
  "$BIN/debugfs" -w -R "write $W/filler.bin filler.bin" "$img" >/dev/null 2>&1
  "$BIN/debugfs" -w -R "write $W/tail.bin /data/tail.bin" "$img" >/dev/null 2>&1
  "$BIN/debugfs" -w -R "rm filler.bin" "$img" >/dev/null 2>&1
  local first last
  first="$("$BIN/debugfs" -R "bmap /data/tail.bin 200" "$img" 2>/dev/null | tail -1)"
  last="$("$BIN/debugfs" -R "bmap /data/tail.bin 767" "$img" 2>/dev/null | tail -1)"
  if [ -z "$first" ] || [ "$first" -lt "$LAST_GROUP_START" ] || [ -z "$last" ] || [ "$last" -lt "$LAST_GROUP_START" ]; then
    echo "make-fixtures: $name: tail.bin spans blocks '$first'..'$last', not inside the last group (checked logical blocks 200 and 767) (>= $LAST_GROUP_START)" >&2; exit 3
  fi
  "$BIN/e2fsck" -fn "$img" >/dev/null 2>&1 || { echo "make-fixtures: $name is not clean after construction" >&2; exit 3; }
  {
    echo "blob=$BLOB_SHA"
    echo "tail=$TAIL_SHA"
    echo "hostname=$HOST_SHA"
    echo "tailblock200=$first"
    echo "blocks=40960"
    echo "size=$(stat -f %z "$img")"
  } > "$OUT/$name.expect"
}
build ext4 ext4
build ext3 ext3
build ext2 ext2

# needs_recovery set on an otherwise clean fs: resize2fs refuses it until e2fsck has run.
cp "$OUT/ext4.part" "$OUT/needs-recovery.part"
"$BIN/debugfs" -w -R "feature needs_recovery" "$OUT/needs-recovery.part" >/dev/null 2>&1
cp "$OUT/ext4.expect" "$OUT/needs-recovery.expect"

# corrupt: blocks_per_group zeroed in the primary superblock and every backup superblock zeroed. The ext
# magic and block count still read fine (so the image is a shrink candidate), but `e2fsck -fy` has nothing to
# recover from and exits 8. (A flipped GDT byte or a wiped inode table is simply repaired, exit 1.)
cp "$OUT/ext4.part" "$OUT/corrupt.part"
dd if=/dev/zero of="$OUT/corrupt.part" bs=1 seek=$((1024 + 0x20)) count=4 conv=notrunc 2>/dev/null
for g in 1 3 5 7 9; do dd if=/dev/zero of="$OUT/corrupt.part" bs=4096 seek=$((g * 4096)) count=1 conv=notrunc 2>/dev/null; done
cp "$OUT/ext4.expect" "$OUT/corrupt.expect"
echo "$STAMP" > "$OUT/.complete"
echo "make-fixtures: built $(ls "$OUT" | grep -c '\.part$') fixtures in $OUT"
