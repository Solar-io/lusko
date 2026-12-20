// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slice I5. What the first 64 KiB of a decoded image says about it: a partition table
// (MBR signature or GPT header), an ISO 9660 volume and its label, and whether that label looks
// like a Windows installer. These feed the warnings (Etcher's "missing partition table" and
// "Windows image"). Foundation only, pure, fixture-tested.
//
// The Windows test is a HEURISTIC on the volume label (Microsoft installer media carry labels such
// as CCCOMA_X64FRE_EN-US_DV9 or Win11_23H2_English_x64). It can miss a renamed image and cannot
// prove a match; the warning says "looks like".

import Foundation

struct FlashImageTraits: Equatable {
    var hasMBRSignature = false
    var hasGPTHeader = false
    var isISO9660 = false
    var isoLabel = ""
    var looksLikeWindows = false

    var hasPartitionTable: Bool { hasMBRSignature || hasGPTHeader }
}

enum FlashImageInspector {
    /// Enough to see the ISO volume descriptor (sector 16, offset 32768, label at +40 for 32 bytes).
    static let headBytes = 64 * 1024

    static let windowsLabelPrefixes = ["CCCOMA", "CCSA", "CPBA", "CENA", "CRMA", "J_CC", "ESD-ISO", "WIN", "SSS_X", "GSP1"]

    static func inspect(head: Data) -> FlashImageTraits {
        var traits = FlashImageTraits()
        let bytes = [UInt8](head.prefix(headBytes))
        if bytes.count >= 512, bytes[510] == 0x55, bytes[511] == 0xAA { traits.hasMBRSignature = true }
        if bytes.count >= 520, Array(bytes[512..<520]) == Array("EFI PART".utf8) { traits.hasGPTHeader = true }
        let descriptor = 32768
        if bytes.count >= descriptor + 72, bytes[descriptor] == 1,
           Array(bytes[(descriptor + 1)..<(descriptor + 6)]) == Array("CD001".utf8) {
            traits.isISO9660 = true
            let label = bytes[(descriptor + 40)..<(descriptor + 72)]
            traits.isoLabel = String(decoding: label, as: UTF8.self)
                .trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
            let upper = traits.isoLabel.uppercased()
            traits.looksLikeWindows = windowsLabelPrefixes.contains { upper.hasPrefix($0) } || upper.contains("WINDOWS")
        }
        return traits
    }
}
