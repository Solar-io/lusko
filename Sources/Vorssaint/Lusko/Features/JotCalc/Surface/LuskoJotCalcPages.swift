// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// JotCalc's window (the web view, `LuskoJotCalcSession`) and its settings page. APP-ONLY.

import AppKit
import SwiftUI

extension LuskoJotCalcFeature: LuskoAppSurface, LuskoSettingsSurface {
    @MainActor
    static func appView() -> AnyView { AnyView(LuskoJotCalcWindowContent()) }

    @MainActor
    static func settingsView(instanceID: String) -> AnyView { AnyView(LuskoJotCalcSettingsPage()) }

    /// Adding the tool puts it in the Lusko menu once. Removing it closes its window; the sheets stay.
    static func sync() {
        LuskoJotCalcPlacement.placeOnFirstInstall(isInstalled: AppFeature.jotCalc.isAvailable)
        guard !AppFeature.jotCalc.isAvailable else { return }
        MainActor.assumeIsolated { LuskoAppWindow.existing(descriptor.id)?.closeIfOpen() }
    }
}

private struct LuskoJotCalcWindowContent: NSViewRepresentable {
    func makeNSView(context: Context) -> LuskoJotCalcHolder { LuskoJotCalcHolder() }
    func updateNSView(_ view: LuskoJotCalcHolder, context: Context) {}
}

/// Holds the web view while its window is open, and says when the window closes.
private final class LuskoJotCalcHolder: NSView {
    private var closing: NSObjectProtocol?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, closing == nil else { return }
        LuskoJotCalcSession.shared.show(in: self)
        closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window,
                                                         queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                LuskoJotCalcSession.shared.windowClosed()
                if let observer = self?.closing { NotificationCenter.default.removeObserver(observer) }
                self?.closing = nil
            }
        }
    }
}

struct LuskoJotCalcSettingsPage: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(LuskoJotCalcDefaults.liveRatesKey) private var liveRates = true

    private var words: LuskoJotCalcStrings { LuskoJotCalcStrings(language: l10n.language) }

    private var version: String {
        guard let url = LuskoJotCalcSession.bundledRoot?.appendingPathComponent("version.json"),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
        return json["version"] as? String ?? ""
    }

    var body: some View {
        Form {
            Section(words.ratesSection) {
                Toggle(words.liveRates, isOn: $liveRates)
                Text(liveRates ? words.ratesOn : words.ratesOff)
                    .font(.callout)
                    .foregroundStyle(LuskoTheme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Link(words.coinGeckoCredit, destination: URL(string: "https://www.coingecko.com")!)
                Link(words.ecbCredit, destination: URL(string: "https://frankfurter.dev")!)
            }
            Section(words.sheetsSection) {
                Text(words.sheetsKept)
                    .font(.callout)
                    .foregroundStyle(LuskoTheme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section(words.aboutSection) {
                Text(words.licence(version: version))
                    .font(.callout)
                    .foregroundStyle(LuskoTheme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Link(words.sourceCode, destination: LuskoJotCalcWeb.sourceURL)
                HStack(spacing: 8) {
                    Button(words.licenceText) { openBundled("LICENSE.txt") }
                    Button(words.credits) { openBundled("NOTICE.txt") }
                }
            }
        }
        .formStyle(.mixer)
    }

    private func openBundled(_ name: String) {
        guard let url = LuskoJotCalcSession.bundledRoot?.appendingPathComponent(name) else { return }
        NSWorkspace.shared.open(url)
    }
}
