// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One-time codes: the `otpauth://totp/...` parser (WPO-OTP §4.3). Foundation only, test-linked.
//
// Nothing here prints, logs or throws any part of the input. A refusal is a `LuskoOTPImportError` case, which carries
// no text. Parameters outside the allowed set are refused, never replaced by a default.

import Foundation

enum LuskoOTPURI {
    /// A single link is capped before it is parsed.
    static let maxBytes = 4096
    /// Display strings are bounded so a hostile link cannot fill the review list.
    static let maxLabelLength = 256

    /// Parses one `otpauth://totp/...` link. The text is trimmed first, because links arrive from the clipboard.
    static func parse(_ text: String) -> Result<LuskoOTPDraft, LuskoOTPImportError> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .failure(.empty) }
        if trimmed.utf8.count > maxBytes { return .failure(.tooLarge) }

        let scheme = "otpauth:"
        guard trimmed.lowercased().hasPrefix(scheme) else { return .failure(.notAnOTPLink) }
        var rest = String(trimmed.dropFirst(scheme.count))
        guard rest.hasPrefix("//") else { return .failure(.malformed) }
        rest.removeFirst(2)
        if let hash = rest.firstIndex(of: "#") { rest = String(rest[..<hash]) }

        let head: String
        let query: String
        if let mark = rest.firstIndex(of: "?") {
            head = String(rest[..<mark])
            query = String(rest[rest.index(after: mark)...])
        } else {
            head = rest
            query = ""
        }

        let type: String
        let rawLabel: String
        if let slash = head.firstIndex(of: "/") {
            type = String(head[..<slash])
            rawLabel = String(head[head.index(after: slash)...])
        } else {
            type = head
            rawLabel = ""
        }
        switch type.lowercased() {
        case "totp": break
        case "hotp": return .failure(.unsupportedType)
        default: return .failure(.malformed)
        }
        guard let label = rawLabel.removingPercentEncoding else { return .failure(.malformed) }

        var values: [String: String] = [:]
        for pair in query.split(separator: "&", omittingEmptySubsequences: true) {
            let key: String
            let rawValue: String
            if let equals = pair.firstIndex(of: "=") {
                key = String(pair[..<equals])
                rawValue = String(pair[pair.index(after: equals)...])
            } else {
                key = String(pair)
                rawValue = ""
            }
            guard let decodedKey = key.removingPercentEncoding?.lowercased(),
                  let value = rawValue.removingPercentEncoding else { return .failure(.malformed) }
            // A repeated parameter would let two readers disagree about which one counts.
            if values[decodedKey] != nil, ["secret", "issuer", "algorithm", "digits", "period"].contains(decodedKey) {
                return .failure(.malformed)
            }
            if values[decodedKey] == nil { values[decodedKey] = value }
        }

        // Each parameter is checked on its own so the refusal names the right one.
        var parameters = LuskoOTPParameters.default
        if let value = values["algorithm"] {
            switch value.trimmingCharacters(in: .whitespaces).uppercased() {
            case "SHA1": parameters.algorithm = .sha1
            case "SHA256": parameters.algorithm = .sha256
            case "SHA512": parameters.algorithm = .sha512
            default: return .failure(.badAlgorithm)
            }
        }
        if let value = values["digits"] {
            guard let digits = Int(value.trimmingCharacters(in: .whitespaces)),
                  LuskoOTPParameters.allowedDigits.contains(digits) else { return .failure(.badDigits) }
            parameters.digits = digits
        }
        if let value = values["period"] {
            guard let period = Int(value.trimmingCharacters(in: .whitespaces)),
                  LuskoOTPParameters.allowedPeriods.contains(period) else { return .failure(.badPeriod) }
            parameters.period = period
        }

        guard let secretText = values["secret"],
              !secretText.trimmingCharacters(in: .whitespaces).isEmpty else { return .failure(.missingSecret) }
        // The one place the key text becomes bytes and the 10 to 128 byte limit (§4.3) is checked.
        let secret: LuskoOTPSecret
        switch LuskoOTPBase32.secret(from: secretText) {
        case .success(let decoded): secret = decoded
        case .failure(let error): return .failure(error)
        }

        let names = splitLabel(label, issuerParameter: values["issuer"])
        return .success(LuskoOTPDraft(issuer: names.issuer, accountName: names.account, parameters: parameters,
                                      secret: secret))
    }

    /// `Issuer:account` splits on the first colon. The `issuer` parameter wins; when it disagrees with the label's
    /// prefix the parameter is kept and the label's remainder is the account (§4.3). Also used by the migration
    /// decoder, whose `name` field follows the same convention.
    static func splitLabel(_ label: String, issuerParameter: String?) -> (issuer: String, account: String) {
        var labelIssuer = ""
        var account = label
        if let colon = label.firstIndex(of: ":") {
            labelIssuer = String(label[..<colon])
            account = String(label[label.index(after: colon)...])
        }
        let parameter = issuerParameter?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let issuer = parameter.isEmpty ? labelIssuer : parameter
        return (clip(issuer), clip(account))
    }

    private static func clip(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxLabelLength))
    }
}
