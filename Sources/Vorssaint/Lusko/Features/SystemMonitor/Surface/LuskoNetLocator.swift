// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Network Analyzer: the one-shot Location Services request behind "Your Mac". APP-ONLY (CoreLocation).
//
// ONE fix, reduced accuracy (city level), then the manager is released: no continuous tracking, nothing written to
// disk, nothing sent by Lusko. The city name comes from CLGeocoder, which asks Apple's geocoding service about that
// one coordinate (docs/PRIVACY.md). It is only ever started after the in-app explanation (LuskoNetworkAnalyzerModel).

import CoreLocation
import Foundation

final class LuskoNetLocator: NSObject, CLLocationManagerDelegate {
    /// How long to wait for a fix before saying "not available" (a Mac with no Wi-Fi positioning never answers).
    static let timeout: TimeInterval = 20

    private let onState: (LuskoNetLocState) -> Void
    private let onFix: (LuskoNetHome, String?) -> Void
    private var manager: CLLocationManager?
    private var geocoder: CLGeocoder?
    private var requestedAuth = false
    private var requestedFix = false
    private var timer: DispatchWorkItem?
    private var finished = false

    init(onState: @escaping (LuskoNetLocState) -> Void, onFix: @escaping (LuskoNetHome, String?) -> Void) {
        self.onState = onState
        self.onFix = onFix
    }

    /// Creating the manager reports the current authorization once, which drives everything below.
    func start() {
        guard manager == nil, !finished else { return }
        let m = CLLocationManager()
        m.delegate = self
        m.desiredAccuracy = kCLLocationAccuracyReduced
        manager = m
        let t = DispatchWorkItem { [weak self] in self?.finish(.unavailable) }
        timer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeout, execute: t)
    }

    func cancel() {
        finished = true
        release()
    }

    // MARK: Delegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        // `locationServicesEnabled()` can block, so it is asked off the main thread.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let enabled = CLLocationManager.locationServicesEnabled()
            DispatchQueue.main.async { self?.authorizationChanged(status, servicesEnabled: enabled) }
        }
    }

    private func authorizationChanged(_ status: CLAuthorizationStatus, servicesEnabled: Bool) {
        guard !finished, let manager else { return }
        let auth: LuskoNetAuth
        switch status {
        case .notDetermined: auth = .notDetermined
        case .restricted, .denied: auth = .denied
        default: auth = .allowed
        }
        let state = LuskoNetHomeLogic.state(servicesEnabled: servicesEnabled, auth: auth)
        guard state == .locating else { finish(state); return }
        onState(.locating)
        switch auth {
        case .notDetermined:
            if !requestedAuth {
                requestedAuth = true
                manager.requestWhenInUseAuthorization()
            }
        default:
            if !requestedFix {
                requestedFix = true
                manager.requestLocation()
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard !finished, let loc = locations.last else { return }
        let home = LuskoNetHome(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude)
        finished = true
        timer?.cancel()
        manager.delegate = nil
        self.manager = nil
        onFix(home, nil)
        let g = CLGeocoder()
        geocoder = g
        g.reverseGeocodeLocation(loc) { [weak self] marks, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.geocoder = nil
                if let p = marks?.first, let name = LuskoNetHomeLogic.placeName(city: p.locality ?? p.administrativeArea, country: p.country) {
                    self.onFix(home, name)
                }
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard !finished else { return }
        if (error as? CLError)?.code == .denied { finish(.denied) } else { finish(.unavailable) }
    }

    // MARK: Ending

    private func finish(_ state: LuskoNetLocState) {
        guard !finished else { return }
        finished = true
        release()
        onState(state)
    }

    private func release() {
        timer?.cancel()
        timer = nil
        manager?.delegate = nil
        manager = nil
    }
}
