// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Network Analyzer: "Your Mac" on the map. The pure parts: what Location Services said (as one state), the words for
// each state, the pin on the 360 x 180 plane and the curved arc from it to a marker. Foundation-only, so the test
// target links it. The CoreLocation side is LuskoNetLocator.swift. TEST-LINKED.
//
// Ported from Nolvi's net view (home, locState, the quadratic arcs).

import Foundation

/// Where "Your Mac" stands. Only `.ok` draws the pin and the arcs.
enum LuskoNetLocState: Equatable {
    /// Not asked yet this session.
    case unknown
    /// The in-app explanation is showing; the macOS prompt has not been raised.
    case asking
    /// The macOS prompt or a one-shot fix is pending.
    case locating
    case ok
    /// The user chose Not Now.
    case declined
    case denied
    /// Location Services is off for the whole Mac.
    case off
    case unavailable
}

/// What macOS reports, folded to what the analyzer needs (CoreLocation's enum cannot be built in a test).
enum LuskoNetAuth: Equatable {
    case notDetermined, denied, allowed
}

struct LuskoNetHome: Equatable {
    let lat: Double
    let lon: Double
}

enum LuskoNetHomeLogic {
    /// The state after macOS answered. Services off wins over any authorization: nothing can be asked then.
    static func state(servicesEnabled: Bool, auth: LuskoNetAuth) -> LuskoNetLocState {
        if !servicesEnabled { return .off }
        return auth == .denied ? .denied : .locating
    }

    /// The strip under the map for a state that has no pin; empty when there is nothing to say.
    static func note(_ s: LuskoNetLocState) -> String {
        switch s {
        case .ok, .asking, .locating, .unknown: return ""
        case .declined: return LuskoNetStrings.homeDeclined
        case .denied: return LuskoNetStrings.homeDenied
        case .off: return LuskoNetStrings.homeOff
        case .unavailable: return LuskoNetStrings.homeUnavailable
        }
    }

    /// The states whose note offers "Open Location Services…".
    static func offersSettings(_ s: LuskoNetLocState) -> Bool { s == .denied || s == .off }

    /// "Origin" in the top strip: the city when the geocoder gave one, else the coordinates.
    static func originLabel(place: String?, home: LuskoNetHome) -> String {
        if let p = place?.trimmingCharacters(in: .whitespaces), !p.isEmpty { return p }
        return coordinates(home)
    }

    /// "48.9 N, 2.4 E", one decimal: city level, which is all a reduced-accuracy fix is good for.
    static func coordinates(_ h: LuskoNetHome) -> String {
        func part(_ v: Double, _ pos: String, _ neg: String) -> String {
            String(format: "%.1f %@", locale: .current, abs(v), v < 0 ? neg : pos)
        }
        return "\(part(h.lat, "N", "S")), \(part(h.lon, "E", "W"))"
    }

    /// "City, Country" from what the geocoder returned; the city or the country alone, or nil.
    static func placeName(city: String?, country: String?) -> String? {
        let c = city?.trimmingCharacters(in: .whitespaces) ?? "", k = country?.trimmingCharacters(in: .whitespaces) ?? ""
        if !c.isEmpty && !k.isEmpty { return "\(c), \(k)" }
        return !c.isEmpty ? c : (!k.isEmpty ? k : nil)
    }

    /// The pin on the plane. Out-of-range input is clamped to the globe.
    static func pin(_ h: LuskoNetHome) -> (x: Double, y: Double) {
        LuskoNetLogic.project(lon: min(180, max(-180, h.lon)), lat: min(90, max(-90, h.lat)))
    }

    /// A quadratic arc between two plane points. The control point sits half-way along and is lifted by a quarter of
    /// the distance (at most 40 units), so a long hop bows up and a short one stays nearly flat.
    struct Arc: Equatable {
        let x0: Double, y0: Double
        let cx: Double, cy: Double
        let x1: Double, y1: Double

        /// The point `t` (0...1) along the curve.
        func point(_ t: Double) -> (x: Double, y: Double) {
            let u = 1 - t
            return (u * u * x0 + 2 * u * t * cx + t * t * x1, u * u * y0 + 2 * u * t * cy + t * t * y1)
        }
    }

    static func arc(from a: (x: Double, y: Double), to b: (x: Double, y: Double)) -> Arc {
        let dist = ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot()
        return Arc(x0: a.x, y0: a.y, cx: (a.x + b.x) / 2, cy: (a.y + b.y) / 2 - min(40, dist * 0.25), x1: b.x, y1: b.y)
    }

    /// One arc per marker. A marker at the pin's own spot (the same city) has no length, so it gets none.
    static func arcs(from h: LuskoNetHome, to markers: [LuskoNetMarker]) -> [(marker: LuskoNetMarker, arc: Arc)] {
        let p = pin(h)
        return markers.compactMap { m in
            abs(m.x - p.x) < 0.01 && abs(m.y - p.y) < 0.01 ? nil : (m, arc(from: p, to: (m.x, m.y)))
        }
    }
}
