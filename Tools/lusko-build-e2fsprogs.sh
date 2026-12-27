#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Lusko
#
# I8.0: builds Lusko's pinned e2fsprogs helpers into Vendor/build-e2fsprogs/
# (docs/plans/LUSKO_FLASH_SHRINK_DESIGN.md §1).
#
#   Vendor/build-e2fsprogs/bin/{e2fsck,resize2fs}   staged into the app by lusko-e2fs-helper.sh
#   Vendor/build-e2fsprogs/bin/{mke2fs,debugfs}     TEST ONLY (fixtures); never staged
#   Vendor/build-e2fsprogs/licenses/                NOTICE + per-library licences
#   Vendor/build-e2fsprogs/source/                  the exact tarball + this script (GPLv2 §3a source offer)
#
# Needs only Xcode CLT (curl, tar, make, cc, lipo, strip, shasum). No patches. The result links
# /usr/lib/libSystem.B.dylib only (libext2fs/uuid/blkid/e2p are linked statically); the script
# FAILS (exit 5) if otool -L shows anything else. build.sh does NOT run this script: an absent
# build leaves Contents/Helpers/e2fs absent and shrink/expand are simply reported unavailable.
#
# Exit codes: 2 toolchain missing, 3 source checksum mismatch, 4 missing licence, 5 build failed or a
# built binary links something other than libSystem, 6 download failed, 7 version mismatch.
#
# Test/override env (optional): LUSKO_E2FS_PIN, LUSKO_E2FS_OUT, LUSKO_E2FS_CACHE.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
PIN_FILE="${LUSKO_E2FS_PIN:-$HERE/Vendor/e2fsprogs/PIN}"
OUT="${LUSKO_E2FS_OUT:-$HERE/Vendor/build-e2fsprogs}"
# shellcheck disable=SC1090
source "$PIN_FILE"
CACHE="${LUSKO_E2FS_CACHE:-$HOME/Library/Caches/lusko-e2fsprogs}"

for tool in curl tar make cc lipo strip shasum otool; do
  command -v "$tool" >/dev/null 2>&1 || { echo "lusko-build-e2fsprogs: $tool not found (install Xcode command line tools)" >&2; exit 2; }
done

mkdir -p "$CACHE"
ARCHIVE="$CACHE/e2fsprogs-$VERSION.tar.gz"
if [ ! -f "$ARCHIVE" ]; then
  if ! curl -fsSL --max-time 300 -o "$ARCHIVE.part" "$SOURCE_URL"; then
    rm -f "$ARCHIVE.part"
    echo "lusko-build-e2fsprogs: could not download $SOURCE_URL" >&2
    exit 6
  fi
  mv "$ARCHIVE.part" "$ARCHIVE"
fi
GOT="$(shasum -a 256 "$ARCHIVE" | cut -d' ' -f1)"
if [ "$GOT" != "$SOURCE_SHA256" ]; then
  echo "lusko-build-e2fsprogs: sha256 MISMATCH (want $SOURCE_SHA256, got $GOT) — refusing" >&2
  rm -f "$ARCHIVE"
  exit 3
fi

PIN_SHA="$(shasum -a 256 "$PIN_FILE" | cut -d' ' -f1)"
SELF_SHA="$(shasum -a 256 "$0" | cut -d' ' -f1)"
if [ -f "$OUT/.complete" ] && grep -qx "pin=$PIN_SHA" "$OUT/.complete" && grep -qx "script=$SELF_SHA" "$OUT/.complete"; then
  echo "lusko-build-e2fsprogs: up to date ($OUT)"
  exit 0
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/lusko-e2fs.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
rm -rf "$OUT"
mkdir -p "$OUT/bin" "$OUT/licenses" "$OUT/source"
tar -xzf "$ARCHIVE" -C "$WORK"
SRC="$WORK/e2fsprogs-$VERSION"
[ -d "$SRC" ] || { echo "lusko-build-e2fsprogs: tarball has no e2fsprogs-$VERSION/" >&2; exit 3; }

HOST_ARCH="$(uname -m)"
ALL="$STAGED $TEST_ONLY"
for arch in $ARCHS; do
  B="$WORK/build-$arch"
  mkdir -p "$B"
  host_flag=()
  [ "$arch" = "$HOST_ARCH" ] || host_flag=(--host="$arch-apple-darwin")
  echo "▸ configuring e2fsprogs $VERSION for $arch"
  ( cd "$B" && CC="cc" CFLAGS="-arch $arch -mmacosx-version-min=$DEPLOYMENT_TARGET -O2" \
      LDFLAGS="-arch $arch -mmacosx-version-min=$DEPLOYMENT_TARGET" \
      "$SRC/configure" ${host_flag[@]+"${host_flag[@]}"} --disable-nls --disable-fuse2fs --disable-uuidd \
      --disable-e2initrd-helper --prefix="$B/prefix" >"$WORK/configure-$arch.log" 2>&1 ) \
    || { tail -30 "$WORK/configure-$arch.log" >&2; exit 5; }
  echo "▸ building ($arch)"
  ( cd "$B" && make -j"$(sysctl -n hw.logicalcpu)" >"$WORK/make-$arch.log" 2>&1 ) \
    || { tail -30 "$WORK/make-$arch.log" >&2; exit 5; }
  mkdir -p "$WORK/out-$arch"
  cp "$B/e2fsck/e2fsck" "$B/resize/resize2fs" "$B/misc/mke2fs" "$B/debugfs/debugfs" "$WORK/out-$arch/"
done

for name in $ALL; do
  inputs=()
  for arch in $ARCHS; do inputs+=("$WORK/out-$arch/$name"); done
  if [ "${#inputs[@]}" -eq 1 ]; then cp "${inputs[0]}" "$OUT/bin/$name"; else lipo -create "${inputs[@]}" -output "$OUT/bin/$name"; fi
  strip -x "$OUT/bin/$name"
  chmod 0755 "$OUT/bin/$name"
  # Only libSystem may be linked: a dylib path outside /usr/lib breaks on any other Mac.
  bad="$(otool -L "$OUT/bin/$name" | tail -n +2 | awk '{print $1}' | grep -v -E '^/usr/lib/libSystem\.B\.dylib$' || true)"
  if [ -n "$bad" ]; then echo "lusko-build-e2fsprogs: $name links $bad — refusing" >&2; exit 5; fi
done

# Version check on the staged tools (they print "e2fsck 1.47.4 (...)" with -V).
for name in $STAGED; do
  v="$("$OUT/bin/$name" -V 2>&1 </dev/null | head -1 || true)"
  case "$v" in *"$VERSION"*) ;; *) echo "lusko-build-e2fsprogs: $name -V says '$v', expected $VERSION" >&2; exit 7 ;; esac
done

# Licences: NOTICE (carries the GPL/LGPL texts and says which component is under which) + each library own text where one exists.
[ -s "$SRC/NOTICE" ] || { echo "lusko-build-e2fsprogs: tarball lacks NOTICE" >&2; exit 4; }
cp "$SRC/NOTICE" "$OUT/licenses/NOTICE"
for lib in e2p ext2fs et ss uuid blkid support; do
  for cand in COPYING LICENSE NOTICE; do
    if [ -s "$SRC/lib/$lib/$cand" ]; then cp "$SRC/lib/$lib/$cand" "$OUT/licenses/lib-$lib-$cand"; fi
  done
done
cat > "$OUT/licenses/README-SOURCE.txt" <<TXT
Lusko ships unmodified e2fsprogs $VERSION (e2fsck, resize2fs) as separate executables, never linked into Lusko.
The exact source is the pinned tarball (SHA-256 $SOURCE_SHA256, $SOURCE_URL) and the build recipe
Tools/lusko-build-e2fsprogs.sh from the Lusko source tree. The tarball is downloadable at no charge from
https://github.com/Solar-io/lusko/releases/tag/third-party-sources-1
TXT

cp "$ARCHIVE" "$OUT/source/"
cp "$0" "$OUT/source/"

{
  echo "pin=$PIN_SHA"
  echo "script=$SELF_SHA"
  for name in $ALL; do echo "$name=$(shasum -a 256 "$OUT/bin/$name" | cut -d' ' -f1)"; done
} > "$OUT/.complete"
echo "✓ e2fsprogs $VERSION built: $(ls "$OUT/bin" | tr '\n' ' ')"
