#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Lusko
#
# Builds the Network Analyzer's two offline tables from DB-IP Lite CSVs (CC BY 4.0, IP Geolocation by DB-IP).
# Nothing here touches the network: download the inputs yourself.
#
#   Tools/lusko-build-net-geo.py --city dbip-city-lite-YYYY-MM.csv.gz --asn dbip-asn-lite-YYYY-MM.csv.gz \
#       [--out Resources/NetworkAnalyzer]
#
#   https://download.db-ip.com/free/dbip-city-lite-YYYY-MM.csv.gz   (about 86 MB)
#   https://download.db-ip.com/free/dbip-asn-lite-YYYY-MM.csv.gz    (about 7 MB)
#
# Outputs, each "magic, u8 version, u32 payload length, raw DEFLATE payload" (Apple's COMPRESSION_ZLIB reads it),
# all integers big-endian:
#
#   dbip-city.bin   "TGC1" v1. payload: u16 nCodes, nCodes x 2 ASCII bytes, u32 nPoints,
#                   nPoints x (u8 codeIndex, i16 lat in half degrees, i16 lon in half degrees),
#                   u32 n4, u32 n6, n4 x (u32 start, u16 point), n6 x (u64 start, u16 point).
#                   Latitude and longitude are rounded to 0.5 degrees (about 55 km); a row with the same country and
#                   point as the one before it is merged. Point 0 is "no data". IPv6 keeps the first 64 bits.
#   dbip-asn.bin    "TGA1" v1. payload: u32 nOrgs, nOrgs x (u32 asn, u8 nameLength, name UTF-8),
#                   u32 n4, u32 n6, n4 x (u32 start, u32 org), n6 x (u64 start, u32 org). Org 0 is "none".
#
# Each row runs to the next row's start; a gap in the CSV is point 0 / org 0.

import argparse
import csv
import gzip
import ipaddress
import os
import struct
import sys
import zlib

MAX_V4 = 0xFFFFFFFF
MAX_V6_HI = 0xFFFFFFFFFFFFFFFF


def open_text(path):
    return gzip.open(path, "rt", encoding="utf-8", newline="") if path.endswith(".gz") else open(path, encoding="utf-8", newline="")


def v4(s):
    a, b, c, d = s.split(".")
    return (int(a) << 24) | (int(b) << 16) | (int(c) << 8) | int(d)


def v6hi(s):
    return int.from_bytes(ipaddress.IPv6Address(s).packed[:8], "big")


class Table:
    """Rows of (start, value) with equal neighbours merged and gaps filled with `empty`."""

    def __init__(self, maxkey, empty):
        self.rows = []
        self.next = 0          # the first key not yet covered
        self.maxkey = maxkey
        self.empty = empty

    def add(self, start, end, value):
        if start < self.next:  # a sub-range inside a key already covered (IPv6 below /64)
            return
        if start > self.next:
            self.push(self.next, self.empty)
        self.push(start, value)
        self.next = end + 1

    def push(self, start, value):
        if self.rows and self.rows[-1][1] == value:
            return
        self.rows.append((start, value))

    def finish(self):
        if self.next <= self.maxkey:
            self.push(self.next, self.empty)
        return self.rows


def pack(magic, payload):
    return magic + bytes([1]) + struct.pack(">I", len(payload)) + zlib.compress(payload, 9)[2:-4]


def build_city(path):
    codes = {"ZZ": 0}
    points = {(0, 0, 0): 0}
    t4, t6 = Table(MAX_V4, 0), Table(MAX_V6_HI, 0)
    with open_text(path) as f:
        for r in csv.reader(f):
            start, end, _continent, cc, _region, _city, lat, lon = r[:8]
            if not (len(cc) == 2 and cc.isalpha()):
                cc = "ZZ"
            ci = codes.setdefault(cc, len(codes))
            pt = 0
            if cc != "ZZ":
                key = (ci, round(float(lat) * 2), round(float(lon) * 2))
                pt = points.setdefault(key, len(points))
            if ":" in start:
                t6.add(v6hi(start), v6hi(end), pt)
            else:
                t4.add(v4(start), v4(end), pt)
    if len(points) > 0xFFFF:
        sys.exit(f"{len(points)} points do not fit a u16 index")
    r4, r6 = t4.finish(), t6.finish()
    names = sorted(codes, key=codes.get)
    out = bytearray(struct.pack(">H", len(names)))
    for n in names:
        out += n.encode("ascii")
    out += struct.pack(">I", len(points))
    for (ci, la, lo), _ in sorted(points.items(), key=lambda kv: kv[1]):
        out += struct.pack(">Bhh", ci, la, lo)
    out += struct.pack(">II", len(r4), len(r6))
    for s, p in r4:
        out += struct.pack(">IH", s, p)
    for s, p in r6:
        out += struct.pack(">QH", s, p)
    print(f"city: {len(names)} countries, {len(points)} points, {len(r4)} v4 rows, {len(r6)} v6 rows, {len(out)} bytes raw")
    return pack(b"TGC1", bytes(out))


def build_asn(path):
    orgs = {(0, ""): 0}
    t4, t6 = Table(MAX_V4, 0), Table(MAX_V6_HI, 0)
    with open_text(path) as f:
        for r in csv.reader(f):
            start, end, asn, name = r[:4]
            org = orgs.setdefault((int(asn), name.encode("utf-8")[:255].decode("utf-8", "ignore")), len(orgs))
            if ":" in start:
                t6.add(v6hi(start), v6hi(end), org)
            else:
                t4.add(v4(start), v4(end), org)
    r4, r6 = t4.finish(), t6.finish()
    out = bytearray(struct.pack(">I", len(orgs)))
    for (asn, name), _ in sorted(orgs.items(), key=lambda kv: kv[1]):
        b = name.encode("utf-8")
        out += struct.pack(">IB", asn, len(b)) + b
    out += struct.pack(">II", len(r4), len(r6))
    for s, o in r4:
        out += struct.pack(">II", s, o)
    for s, o in r6:
        out += struct.pack(">QI", s, o)
    print(f"asn: {len(orgs)} orgs, {len(r4)} v4 rows, {len(r6)} v6 rows, {len(out)} bytes raw")
    return pack(b"TGA1", bytes(out))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--city", required=True)
    ap.add_argument("--asn", required=True)
    ap.add_argument("--out", default="Resources/NetworkAnalyzer")
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    for name, blob in (("dbip-city.bin", build_city(a.city)), ("dbip-asn.bin", build_asn(a.asn))):
        with open(os.path.join(a.out, name), "wb") as f:
            f.write(blob)
        print(f"{name}: {len(blob)} bytes")


if __name__ == "__main__":
    main()
