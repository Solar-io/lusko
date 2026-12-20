#!/usr/bin/perl
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Lusko
#
# I8.4: lays an MBR or GPT disk image around an ext partition fixture (Tests/Fixtures/shrink/make-fixtures.sh),
# for the expand device tests. It is the fixture writer of the shell tests; the Swift core never sees it.
#
#   compose-image.pl mbr|gpt <ext.part> <out.img>      prints "size=<bytes>"
#
# Layout (a SHRUNK Pi-style image): sector 0 table, a 16 MiB "boot" partition at sector 2048 holding random
# bytes (so a test can prove expand left it alone), the ext partition at sector 40960. MBR disk signature
# 0xA1B2C3D4. GPT: 128 entries of 128 bytes, backup at the (1 MiB-aligned) end, fixed GUIDs.
use strict;
use warnings;
use Compress::Zlib;

my ($kind, $part, $out) = @ARGV;
die "usage: $0 mbr|gpt <ext.part> <out.img>\n" unless $kind && $part && $out && ($kind eq 'mbr' || $kind eq 'gpt');

my $root_start = 40960;
my $boot_start = 2048;
my $boot_sectors = 32768;
my $part_sectors = (-s $part) / 512;
my $root_end = $root_start + $part_sectors - 1;
my $total = $kind eq 'gpt' ? int(($root_end + 1 + 32 + 1 + 2047) / 2048) * 2048 : $root_end + 1;

sub guid { my $n = shift; return pack('C16', map { ($n * 16 + $_ + 1) & 0xFF } 0 .. 15); }
my $disk_guid = pack('C16', map { 0xD0 + $_ } 0 .. 15);
my $fat_type = pack('C16', 0xA2, 0xA0, 0xD0, 0xEB, 0xE5, 0xB9, 0x33, 0x44, 0x87, 0xC0, 0x68, 0xB6, 0xB7, 0x26, 0x99, 0xC7);
my $linux_type = pack('C16', 0xAF, 0x3D, 0xC6, 0x0F, 0x83, 0x84, 0x72, 0x47, 0x8E, 0x79, 0x3D, 0x69, 0xD8, 0x47, 0x7D, 0xE4);

open(my $fh, '+>', $out) or die "cannot create $out: $!\n";
binmode $fh;
truncate($fh, $total * 512) or die "truncate: $!\n";

sub put { my ($sector, $bytes) = @_; seek($fh, $sector * 512, 0); print $fh $bytes or die "write: $!\n"; }

# Random "boot partition" contents.
open(my $rand, '<', '/dev/urandom') or die;
binmode $rand;
my $boot = '';
read($rand, $boot, $boot_sectors * 512) == $boot_sectors * 512 or die "urandom\n";
put($boot_start, $boot);

my $sector0 = "\0" x 512;
if ($kind eq 'mbr') {
    substr($sector0, 0x1B8, 4) = pack('V', 0xA1B2C3D4);
    my @entries = ([0x0C, $boot_start, $boot_sectors], [0x83, $root_start, $part_sectors]);
    for my $i (0 .. $#entries) {
        my ($type, $start, $size) = @{$entries[$i]};
        substr($sector0, 0x1BE + 16 * $i, 16) = pack('C4 C4 V V', 0, 0xFE, 0xFF, 0xFF, $type, 0xFE, 0xFF, 0xFF, $start, $size);
    }
} else {
    my $last_lba = $total - 1;
    substr($sector0, 0x1BE, 16) = pack('C4 C4 V V', 0, 0, 2, 0, 0xEE, 0xFF, 0xFF, 0xFF, 1, $last_lba > 0xFFFFFFFF ? 0xFFFFFFFF : $last_lba);
    my $entries = "\0" x (128 * 128);
    my @list = ([$fat_type, guid(1), $boot_start, $boot_start + $boot_sectors - 1, 'boot'],
                [$linux_type, guid(2), $root_start, $root_end, 'root']);
    for my $i (0 .. $#list) {
        my ($type, $unique, $first, $last, $name) = @{$list[$i]};
        my $entry = $type . $unique . pack('Q< Q< Q<', $first, $last, 0) . substr(join('', map { pack('v', ord($_)) } split //, $name) . ("\0" x 72), 0, 72);
        substr($entries, $i * 128, 128) = $entry;
    }
    my $entries_crc = crc32($entries);
    my $header = sub {
        my ($my, $alt, $entries_lba) = @_;
        my $h = 'EFI PART' . pack('V V V V', 0x00010000, 92, 0, 0) . pack('Q< Q< Q< Q<', $my, $alt, 34, $total - 34)
              . $disk_guid . pack('Q< V V V', $entries_lba, 128, 128, $entries_crc);
        substr($h, 16, 4) = pack('V', crc32($h));
        return $h . ("\0" x (512 - length($h)));
    };
    put(1, $header->(1, $total - 1, 2));
    put(2, $entries);
    put($total - 33, $entries);
    put($total - 1, $header->($total - 1, 1, $total - 33));
}
substr($sector0, 510, 2) = pack('C2', 0x55, 0xAA);
put(0, $sector0);

# The ext partition, streamed.
open(my $in, '<', $part) or die "cannot read $part: $!\n";
binmode $in;
seek($fh, $root_start * 512, 0);
my $buffer;
while (my $n = read($in, $buffer, 1 << 20)) { print $fh $buffer or die "write: $!\n"; }
close $fh or die "close: $!\n";
print 'size=', $total * 512, "\n";
