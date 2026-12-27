#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Lusko
#
# Regenerates the archive fixtures of WP-I I7.3 from image.img (written by make-source-fixtures.py,
# sha256 pinned in Tests/LuskoFlashSourcesTests.swift). Needs macOS /usr/bin/bsdtar (libarchive
# 3.7: pax, 7zip and lzip writers). Run make-source-fixtures.py first.
#
# The two stored-method RAR files are written byte by byte here (there is no free RAR writer);
# their layout follows the public RAR 4 / RAR 5 technical notes and libarchive reads them. The
# compressed RAR samples under archive/ are libarchive's own test files (BSD-2, see archive/COPYING).
import os, random, struct, subprocess, tempfile, zlib, hashlib

HERE = os.path.dirname(os.path.abspath(__file__))
# The archives hold the first 128 KiB of the pinned source image (it contains 4 random blocks),
# so every fixture stays small; the full 4 MiB paths are covered by the existing fixtures.
image = open(os.path.join(HERE, "image.img"), "rb").read()[:131072]
STAGE = tempfile.mkdtemp()
open(os.path.join(STAGE, "image.img"), "wb").write(image)
BSDTAR = "/usr/bin/bsdtar"


def put(name, data):
    with open(os.path.join(HERE, name), "wb") as f:
        f.write(data)


def tar(out, fmt_args, files, workdir):
    subprocess.check_call([BSDTAR, "-c", *fmt_args, "--no-mac-metadata", "--uid", "0", "--gid", "0", "--uname", "root", "--gname", "wheel", "-f", os.path.join(HERE, out), "-C", workdir, "--", *files])


# ---- images in tar.* / 7z / bare .lz
tar("image.img.lz", ["--format", "raw", "--lzip"], ["image.img"], STAGE)
tar("image.tar.gz", ["--format", "pax", "-z"], ["image.img"], STAGE)
tar("image.tar.bz2", ["--format", "pax", "-j"], ["image.img"], STAGE)
tar("image.tar.xz", ["--format", "pax", "-J"], ["image.img"], STAGE)
tar("image.tar.lz", ["--format", "pax", "--lzip"], ["image.img"], STAGE)
tar("image.7z", ["--format", "7zip", "--options", "7zip:compression=lzma2"], ["image.img"], STAGE)
for src, dst in (("image.tar.gz", "image.tgz"), ("image.tar.bz2", "image.tbz"), ("image.tar.xz", "image.txz")):
    put(dst, open(os.path.join(HERE, src), "rb").read())
import bz2
put("image.img.bz", bz2.compress(image, 9))
print("small image", len(image), hashlib.sha256(image).hexdigest())

with tempfile.TemporaryDirectory() as tmp:
    for name, data in (("a.img", image[:4096]), ("b.iso", image[:4096]), ("notes.txt", b"nothing to flash\n")):
        open(os.path.join(tmp, name), "wb").write(data)
    tar("two-images.tar.gz", ["--format", "pax", "-z"], ["a.img", "b.iso"], tmp)
    tar("no-image.7z", ["--format", "7zip"], ["notes.txt"], tmp)
    tar("two-images.7z", ["--format", "7zip"], ["a.img", "b.iso"], tmp)

    # pax-sparse: 16 MiB logical, data only at the start, the middle and the very end.
    sparse = os.path.join(tmp, "sparse.img")
    rng = random.Random(7)
    with open(sparse, "wb") as f:
        f.truncate(16 * 1024 * 1024)
        for off in (0, 8 * 1024 * 1024, 16 * 1024 * 1024 - 4096):
            f.seek(off); f.write(bytes(rng.getrandbits(8) for _ in range(4096)))
    tar("sparse.tar.gz", ["--format", "pax", "-z"], ["sparse.img"], tmp)
    h = hashlib.sha256(open(sparse, "rb").read()).hexdigest()
    print("sparse.img 16777216 sha256", h)

xz = open(os.path.join(HERE, "image.tar.xz"), "rb").read()
put("truncated.tar.xz", xz[:-100])


# ---- stored RAR 4 and RAR 5 containing image.img (written by hand)
def rar4():
    def block(btype, flags, body):
        head = struct.pack("<BHH", btype, flags, 7 + len(body)) + body
        return struct.pack("<H", zlib.crc32(head) & 0xFFFF) + head
    name = b"image.img"
    main = block(0x73, 0, b"\0" * 6)
    fbody = struct.pack("<IIBIIBBHI", len(image), len(image), 3, zlib.crc32(image) & 0xFFFFFFFF,
                        0x5A000000, 29, 0x30, len(name), 0o100644) + name
    fhead = struct.pack("<BHH", 0x74, 0x8000, 7 + len(fbody)) + fbody
    # LONG_BLOCK: ADD_SIZE is the first field of the body (pack size), already included above
    fblock = struct.pack("<H", zlib.crc32(fhead) & 0xFFFF) + fhead
    end = bytes.fromhex("3d7b00400700")
    return b"Rar!\x1a\x07\x00" + main + fblock + image + end


def vint(n):
    out = bytearray()
    while True:
        b = n & 0x7F; n >>= 7
        out.append(b | (0x80 if n else 0))
        if not n:
            return bytes(out)


def rar5():
    def block(body, data=b""):
        size = vint(len(body))
        crc = struct.pack("<I", zlib.crc32(size + body) & 0xFFFFFFFF)
        return crc + size + body + data
    name = b"image.img"
    main = block(vint(1) + vint(0) + vint(0))
    fbody = (vint(2) + vint(0x02) + vint(len(image)) + vint(0x04) + vint(len(image)) + vint(0o100644)
             + struct.pack("<I", zlib.crc32(image) & 0xFFFFFFFF) + vint(0) + vint(1) + vint(len(name)) + name)
    end = block(vint(5) + vint(0) + vint(0))
    return b"Rar!\x1a\x07\x01\x00" + main + block(fbody, image) + end


put("image-v4.rar", rar4())
put("image-v5.rar", rar5())
print("done; image sha256", hashlib.sha256(image).hexdigest())

# encrypted.7z (data encrypted, header not) is made with the 7-Zip command line, if present:
#   7z a -ppassword -mhe=off encrypted.7z image.img        (image.img = the same 128 KiB prefix)
# archive/*.rar are libarchive's test files (test_read_format_rar_noeof, rar5_stored, rar5_compressed,
# uudecoded unchanged); archive/COPYING is libarchive's licence file.
