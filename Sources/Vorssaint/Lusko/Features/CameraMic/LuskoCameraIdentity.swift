// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. Which camera is which (docs/lusko/WPE-CAMERA-MIC.md §4.4).
//
// A camera's identity is `vid:pid` plus the USB serial number when it has one.
// It is NOT the `locationID`: that encodes the port, so moving the camera to
// another socket would orphan its presets (T8, mutation M-E8). `locationID` is
// carried only to tell two identical cameras apart.
//
// `AVCaptureDevice` does not expose the USB ids directly. Its `modelID` reads
// `"UVC Camera VendorID_7119 ProductID_10436"` (decimal), and its `uniqueID`
// starts with the hex `locationID`. That is the rule CameraController uses
// (`AVCaptureDevice+USB.swift`), written fresh here so it can be unit-tested.

import Foundation

struct LuskoCameraIdentity: Hashable, Sendable, CustomStringConvertible {
    let vendorID: UInt16
    let productID: UInt16
    /// `USB Serial Number`, or nil when the device reports none (the owner's
    /// camera reports none). An empty string is normalised to nil.
    let serial: String?
    /// The port. Tie-breaker only; never part of `key` or of equality.
    let locationID: UInt32?

    init(vendorID: UInt16, productID: UInt16, serial: String? = nil, locationID: UInt32? = nil) {
        self.vendorID = vendorID
        self.productID = productID
        let trimmed = serial?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.serial = (trimmed?.isEmpty ?? true) ? nil : trimmed
        self.locationID = locationID
    }

    /// `1bcf:28c4`, the spelling the logs and uvc-util use.
    var vidPid: String { String(format: "%04x:%04x", vendorID, productID) }

    /// The binding key: `vid:pid`, plus `:serial` when there is one. The port
    /// is deliberately absent.
    var key: String { serial.map { "\(vidPid):\($0)" } ?? vidPid }

    var description: String { key }

    // Equality and hashing follow `key`, so a replug into another port is the
    // same camera (T8).
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.key == rhs.key }
    func hash(into hasher: inout Hasher) { hasher.combine(key) }

    // MARK: AVCaptureDevice parsing

    /// `"UVC Camera VendorID_7119 ProductID_10436"` → (0x1bcf, 0x28c4).
    /// Decimal, as macOS writes it. Nil for any other shape.
    static func usbIDs(fromModelID modelID: String) -> (vendor: UInt16, product: UInt16)? {
        func number(after tag: String) -> UInt16? {
            guard let range = modelID.range(of: tag) else { return nil }
            let digits = modelID[range.upperBound...].prefix { $0.isASCII && $0.isNumber }
            return digits.isEmpty ? nil : UInt16(digits)
        }
        guard let vendor = number(after: "VendorID_"),
              let product = number(after: "ProductID_") else { return nil }
        return (vendor, product)
    }

    /// The hex `locationID` an `AVCaptureDevice.uniqueID` starts with, e.g.
    /// `"0x14200000"` + `"1bcf28c4"` → 0x14200000. Needs the `0x` prefix and
    /// eight hex digits after it; anything else is nil rather than a guess.
    static func locationID(fromUniqueID uniqueID: String) -> UInt32? {
        guard uniqueID.hasPrefix("0x") || uniqueID.hasPrefix("0X") else { return nil }
        let hex = uniqueID.dropFirst(2).prefix(8)
        guard hex.count == 8, hex.allSatisfy(\.isHexDigit) else { return nil }
        return UInt32(hex, radix: 16)
    }
}

/// The `match` object of a camera entry in config.json (§4.9).
struct LuskoCameraMatch: Equatable, Sendable {
    let vendorID: UInt16
    let productID: UInt16
    /// Nil matches any serial, which is the right default for a camera that
    /// reports none.
    let serial: String?

    init(vendorID: UInt16, productID: UInt16, serial: String? = nil) {
        self.vendorID = vendorID
        self.productID = productID
        self.serial = serial
    }

    init(_ identity: LuskoCameraIdentity) {
        self.init(vendorID: identity.vendorID, productID: identity.productID,
                  serial: identity.serial)
    }

    /// vid and pid must agree; a serial in the match must agree too. The
    /// `locationID` is never consulted.
    func matches(_ identity: LuskoCameraIdentity) -> Bool {
        guard identity.vendorID == vendorID, identity.productID == productID else { return false }
        if let serial { return identity.serial == serial }
        return true
    }

    /// `"0x1bcf"` / `"7119"` / 7119 → 0x1bcf.
    static func parseID(_ value: LuskoJSONValue?) -> UInt16? {
        if let int = value?.intValue { return UInt16(exactly: int) }
        guard let text = value?.stringValue?.trimmingCharacters(in: .whitespaces) else { return nil }
        if text.lowercased().hasPrefix("0x") { return UInt16(text.dropFirst(2), radix: 16) }
        return UInt16(text)
    }

    static func hexID(_ id: UInt16) -> String { String(format: "0x%04x", id) }
}
