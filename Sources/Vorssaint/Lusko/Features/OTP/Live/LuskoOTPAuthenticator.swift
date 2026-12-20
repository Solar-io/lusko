// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes (WPO-OTP §5.3): the LocalAuthentication gate. APP-ONLY. One `LAContext` per attempt with
// `.deviceOwnerAuthentication`: Touch ID, Apple Watch, or the login password. Cancel or failure leaves the codes
// locked. The Keychain items carry no access control (§5.4); this gate is the app's own.

import Foundation
import LocalAuthentication

final class LuskoOTPLiveAuthenticator: LuskoOTPAuthenticating {
    private var context: LAContext?

    func authenticate(reason: String) async -> LuskoOTPAuthResult {
        // A new context every time, so one attempt's success is never reused by the next (§5.3).
        let context = LAContext()
        var probe: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &probe) else {
            return Self.unavailable(probe)
        }
        self.context = context
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            return ok ? .success : .failed
        } catch {
            return Self.result(for: error as NSError)
        }
    }

    /// Relock: an in-flight dialog is dismissed and the context can not be reused.
    func invalidate() {
        context?.invalidate()
        context = nil
    }

    /// The policy cannot be evaluated. Only a Mac with no passcode is `.unavailable` (see `LuskoOTPAuthMapping`).
    static func unavailable(_ error: NSError?) -> LuskoOTPAuthResult {
        LuskoOTPAuthMapping.probeFailure(domain: error?.domain, code: error?.code)
    }

    /// An attempt that ran and did not succeed. Cancel, system cancel and app cancel (a relock) are the person
    /// or the app saying no; anything else is a failed attempt.
    static func result(for error: NSError) -> LuskoOTPAuthResult {
        guard error.domain == LAError.errorDomain, let code = LAError.Code(rawValue: error.code) else { return .failed }
        switch code {
        case .userCancel, .appCancel, .systemCancel: return .cancelled
        default: return .failed
        }
    }
}
