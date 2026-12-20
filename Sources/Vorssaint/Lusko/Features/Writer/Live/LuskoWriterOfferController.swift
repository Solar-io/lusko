// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW3, decision 9. APP-ONLY. Runs a pending rewrite offer on screen: shows the pill, arms the accept key (and only then),
// watches for the events that dismiss the offer silently (typing, a caret move, a click, a focus change), dismisses it after 8 s,
// and hands an accepted offer to `apply`. The rules live in `LuskoWriterOfferBook` (pure, unit-tested); this class is the glue and
// is UNTESTED live (the maintainer's proof). Global key and mouse monitors need the permissions the Writer tap already has. Monitors exist only
// while an offer is pending. Nothing here logs or stores text.

import AppKit

@MainActor
final class LuskoWriterOfferController {
    private let book: LuskoWriterOfferBook
    private let pill = LuskoWriterOfferPill()
    /// Applies an accepted offer (the flow's verified write). Called on the main thread; the flow moves it to its own queue.
    var apply: ((LuskoWriterPendingOffer) -> Void)?
    /// Called after the offer ends either way, so the flow can refresh `writer status`.
    var onChange: (() -> Void)?
    /// An offer ended without being accepted, and how (the flow forgets the reviewed hash of a typed-past review offer).
    var onDismissed: ((LuskoWriterPendingOffer, LuskoWriterOfferDismissal) -> Void)?

    private var monitors: [Any] = []
    private var focusObserver: NSObjectProtocol?
    private var expiry: DispatchWorkItem?
    private var acceptBinding: LuskoWriterHotkeyBinding = .none

    init(book: LuskoWriterOfferBook) { self.book = book }

    /// The offer is already stored in the book; this puts it on screen. `axRect` is where the sentence ends, or nil.
    func show(_ offer: LuskoWriterPendingOffer, axRect: CGRect?, startAX: CGRect? = nil, settings: LuskoWriterSettings) {
        guard book.isPending else { return }
        acceptBinding = settings.hotkeyBindings[.accept] ?? .none
        pill.show(preview: LuskoWriterOfferPreview.text(offer.rewritten), keyName: LuskoWriterOfferPreview.keyName(acceptBinding),
                  axRect: axRect, startAX: startAX)
        LuskoWriterHotkeyDriver.shared.syncAccept(pending: true, active: true)
        installMonitors()
        let task = DispatchWorkItem { [weak self] in self?.expireNow() }
        expiry = task
        DispatchQueue.main.asyncAfter(deadline: .now() + settings.waitingSeconds, execute: task)
        onChange?()
    }

    /// Ends the offer silently (or on purpose, for Escape).
    func dismiss(_ kind: LuskoWriterOfferDismissal) {
        guard let ended = book.dismiss(kind) else { return }
        teardown()
        onDismissed?(ended, kind)
    }

    private func expireNow() {
        if book.expireIfDue() { teardown() }
    }

    /// The accept key was pressed: take the offer exactly once and apply it.
    func accept() {
        guard let offer = book.takeForAccept() else {
            teardown()
            return
        }
        teardown()
        apply?(offer)
    }

    private func teardown() {
        expiry?.cancel()
        expiry = nil
        removeMonitors()
        pill.hide()
        LuskoWriterHotkeyDriver.shared.syncAccept(pending: false, active: true)
        onChange?()
    }

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        if let keys = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown], handler: { [weak self] event in
            let code = event.keyCode
            MainActor.assumeIsolated {
                guard let self else { return }
                // The accept chord itself is not "typing on" (the hot key owns it; this is only a belt for a monitor that sees it too).
                if case .chord(let chord) = self.acceptBinding, Int64(code) == chord.keyCode { return }
                self.dismiss(LuskoWriterOfferDismissal.forKey(code: code))
            }
        }) { monitors.append(keys) }
        if let clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss(.click) }
        }) { monitors.append(clicks) }
        focusObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.dismiss(.focusChange) } }
    }

    private func removeMonitors() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        if let focusObserver { NSWorkspace.shared.notificationCenter.removeObserver(focusObserver) }
        focusObserver = nil
    }
}
