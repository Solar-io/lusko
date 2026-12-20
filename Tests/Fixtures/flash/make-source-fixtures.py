#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Lusko
#
# Regenerates the Lusko Flash source fixtures (WP-I I4) in this directory. The image is
# deterministic: 4 MiB, of which every eighth 4 KiB block is seeded-random and the rest zero, so
# the archives stay small while no decoder can pass by returning zeros (the random blocks sit
# at known offsets). Sizes and hashes are pinned in Tests/LuskoFlashSourcesTests.swift; if you
# change this script you change those numbers deliberately.
#
#   python3 make-source-fixtures.py            # writes image.img + the gz/bz2/xz/zip archives
import bz2, gzip, hashlib, lzma, os, random, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
rng = random.Random(20261016)
blocks = []
for i in range(1024):
    blocks.append(bytes(rng.getrandbits(8) for _ in range(4096)) if i % 8 == 3 else bytes(4096))
image = b"".join(blocks)
assert len(image) == 4 * 1024 * 1024


def put(name, data):
    with open(os.path.join(HERE, name), "wb") as f:
        f.write(data)


put("image.img", image)
put("image.img.gz", gzip.compress(image, 9, mtime=0))
put("image.img.bz2", bz2.compress(image, 9))
put("image.img.xz", lzma.compress(image, check=lzma.CHECK_CRC64))
with zipfile.ZipFile(os.path.join(HERE, "image.zip"), "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("README.txt", "a readme that is not the image\n")
    z.writestr("__MACOSX/._image.img", b"resource fork noise")
    z.writestr("pi/image.img", image)
with zipfile.ZipFile(os.path.join(HERE, "two-images.zip"), "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("a.img", image[:4096])
    z.writestr("b.iso", image[:4096])
with zipfile.ZipFile(os.path.join(HERE, "no-image.zip"), "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("notes.txt", "nothing to flash\n")
put("truncated.img.xz", lzma.compress(image, check=lzma.CHECK_CRC64)[:-200])
put("truncated.img.gz", gzip.compress(image, 9, mtime=0)[:-100])
print("image sha256", hashlib.sha256(image).hexdigest())
