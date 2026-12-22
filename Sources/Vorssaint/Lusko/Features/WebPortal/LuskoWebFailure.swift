// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-C. A classified load failure (ARCH §7.6), ported from
// `Sources/LuskoModules/WebPortal/WebFailure.swift`.
//
// Never a raw `NSError` description in front of a person. Every case carries
// enough to write a sentence someone can act on, and the fallback case carries
// the raw error VERBATIM rather than swallowing it — a message we cannot
// interpret is more useful raw than paraphrased.
//
// `classify` takes a domain and a code rather than an `NSError`, so the whole
// thing is testable with no network and no WebKit.

import Foundation

enum LuskoWebFailure: Equatable, Sendable {
    /// The host is only reachable on the tailnet and we are not on it.
    case tailnetUnreachable(host: String)
    /// An ordinary host we could not reach.
    case hostUnreachable(host: String)
    case tlsUntrusted(host: String)
    case httpError(code: Int, host: String)
    case timedOut(host: String, seconds: Double?)
    case other(domain: String, code: Int, message: String)

    /// Suffixes that mean "this name only resolves on the tailnet". The whole
    /// point of matching them is so the message can say *tailnet* rather than
    /// *network* — a tailnet-only address opened off-tailnet is the single most likely
    /// user-visible failure this feature has (ARCH §9.4).
    static let tailnetSuffixes = [".ts.net", ".internal"]

    static func isTailnetHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }
        return tailnetSuffixes.contains { host.hasSuffix($0) }
    }

    /// Maps a `URLError`-style domain/code pair onto a class.
    static func classify(domain: String,
                         code: Int,
                         host: String?,
                         message: String,
                         elapsed: Double? = nil) -> LuskoWebFailure {
        let hostName = host ?? LuskoToolWords.text("this site")

        guard domain == NSURLErrorDomain else {
            return .other(domain: domain, code: code, message: message)
        }

        switch code {
        case NSURLErrorCannotFindHost,
             NSURLErrorCannotConnectToHost,
             NSURLErrorNetworkConnectionLost,
             NSURLErrorNotConnectedToInternet,
             NSURLErrorDNSLookupFailed:
            return isTailnetHost(host)
                ? .tailnetUnreachable(host: hostName)
                : .hostUnreachable(host: hostName)

        // A certificate problem is NOT a reachability problem, even on a
        // tailnet host. Collapsing the two would send the user to check
        // Tailscale when the fix is a keychain trust.
        case NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasBadDate,
             NSURLErrorServerCertificateHasUnknownRoot,
             NSURLErrorServerCertificateNotYetValid,
             NSURLErrorSecureConnectionFailed:
            return .tlsUntrusted(host: hostName)

        case NSURLErrorTimedOut:
            return .timedOut(host: hostName, seconds: elapsed)

        default:
            return .other(domain: domain, code: code, message: message)
        }
    }

    /// An HTTP status on the MAIN FRAME. Anything under 400 is not a failure.
    static func classify(httpStatus: Int, host: String?) -> LuskoWebFailure? {
        guard httpStatus >= 400 else { return nil }
        return .httpError(code: httpStatus, host: host ?? LuskoToolWords.text("this site"))
    }

    // MARK: - Presentation

    var title: String {
        switch self {
        case .tailnetUnreachable(let host): return String(format: LuskoToolWords.text("%@ is not reachable right now"), "\(host)")
        case .hostUnreachable(let host):    return String(format: LuskoToolWords.text("Could not reach %@"), "\(host)")
        case .tlsUntrusted(let host):
            return String(format: LuskoToolWords.text("%@ has a certificate this Mac does not trust"), "\(host)")
        case .httpError(let code, _):       return String(format: LuskoToolWords.text("The site returned HTTP %@"), "\(code)")
        case .timedOut(let host, _):        return String(format: LuskoToolWords.text("%@ took too long to answer"), "\(host)")
        case .other:                        return LuskoToolWords.text("The page could not be loaded")
        }
    }

    func detail(tailscaleState: String? = nil) -> String {
        switch self {
        case .tailnetUnreachable(let host):
            var text = String(format: LuskoToolWords.text("%@ is only reachable on the Tailscale network. "), "\(host)")
                + LuskoToolWords.text("You are not on the tailnet right now.")
            if let tailscaleState {
                text += String(format: LuskoToolWords.text("\n\nTailscale reports: %@."), "\(tailscaleState)")
            }
            return text

        case .hostUnreachable(let host):
            return String(format: LuskoToolWords.text("%@ did not answer. It may be down, or this Mac may be offline."), "\(host)")

        case .tlsUntrusted(let host):
            return String(format: LuskoToolWords.text("%@ presented a certificate this Mac cannot verify. The right fix is to trust its certificate authority in Keychain Access. As a last resort you can turn off TLS verification for this one environment in its settings, which will mark the panel with a warning that cannot be dismissed."), "\(host)")

        case .httpError(let code, let host):
            return String(format: LuskoToolWords.text("%@ answered with status %@. %@"), "\(host)", "\(code)", "\(LuskoWebFailure.meaning(of: code))")

        case .timedOut(_, let seconds):
            if let seconds {
                // `MetricFormat.locale` is upstream's one place for "numbers
                // follow the reader's region", and their repository test
                // requires every on-screen decimal to name it.
                return String(format: LuskoToolWords.text("No response after %.0f seconds."),
                              locale: MetricFormat.locale, seconds)
            }
            return LuskoToolWords.text("No response before the request timed out.")

        case .other(let domain, let code, let message):
            return "\(message)\n\n\(domain) \(code)"
        }
    }

    static func meaning(of code: Int) -> String {
        switch code {
        case 401: return LuskoToolWords.text("That usually means you need to sign in.")
        case 403: return LuskoToolWords.text("That usually means your account is not allowed here.")
        case 404: return LuskoToolWords.text("That usually means the address is wrong or the page has moved.")
        case 500...599: return LuskoToolWords.text("That is a fault on the server, not on this Mac.")
        default: return ""
        }
    }

    var symbolName: String {
        switch self {
        case .tailnetUnreachable: return "network.slash"
        case .hostUnreachable:    return "wifi.exclamationmark"
        case .tlsUntrusted:       return "lock.trianglebadge.exclamationmark"
        case .httpError:          return "exclamationmark.octagon"
        case .timedOut:           return "clock.badge.exclamationmark"
        case .other:              return "exclamationmark.triangle"
        }
    }

    /// The raw text a copy button hands over. Only the `other` case has
    /// anything the user could not read off the screen.
    var copyableDetail: String? {
        if case .other(let domain, let code, let message) = self {
            return "\(domain) \(code): \(message)"
        }
        return nil
    }
}

/// Reads the Tailscale backend state, when the CLI is present (ARCH §9.4).
///
/// If the CLI is absent the message says only what it knows. It never
/// guesses — telling a user to "turn on Tailscale" when Tailscale is not
/// installed is worse than saying nothing.
enum LuskoTailscaleProbe {
    static let cliPath = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"

    static var isPresent: Bool {
        FileManager.default.isExecutableFile(atPath: cliPath)
    }

    /// `Running`, `Stopped`, `NeedsLogin`, or nil when we cannot tell.
    static func backendState() -> String? {
        guard isPresent else { return nil }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: cliPath)
        process.arguments = ["status", "--json"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let state = object["BackendState"] as? String else { return nil }
        return state
    }
}
