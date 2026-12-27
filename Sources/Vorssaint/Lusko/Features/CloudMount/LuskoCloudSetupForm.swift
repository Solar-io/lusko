// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H4. What the add-account sheet collects, how it is validated, and
// the rc parameters it becomes (docs/lusko/WPH-CLOUD-MOUNT.md §7.5 step 2, §6.1).
// Port of the intent of Stash `app/browser/cloud/providers.ts` `providerParams`.
//
// TEST-LINKED and PURE (Foundation only).
//
// SECRETS. A field the provider table marks secret (`LuskoCloudFormField.isSecret`)
// and a user-supplied OAuth client secret are carried here only as values the
// sheet typed. They go ONCE into the rc `config/create` request (`obscure: true`)
// and nowhere else: not into `config.json` (`LuskoCloudAccount` has no such field),
// not into a log line (`LuskoCloudSetupSession` logs through `LuskoRedaction`).
//
// ALLOW-LIST OF KEYS. Only the keys the provider table names are accepted. An
// unknown key is refused instead of forwarded, because rc `config/create` would
// accept any backend option (`pass_command`, `ssh`, `shell_type`...) and some of
// those run programs.

import Foundation

/// What the sheet collected for one new account.
struct LuskoCloudSetupInput: Equatable, Sendable {
    var kind: LuskoCloudProviderKind
    var label: String
    /// Form providers: the field values by key (`LuskoCloudFormField.key`). Empty for OAuth.
    var fields: [String: String] = [:]
    /// OAuth providers, under "Advanced": the user's own client. Nil uses the build file,
    /// then rclone's built-in client (`LuskoCloudClientResolver`).
    var userClient: LuskoCloudClientCredentials?
}

/// A reason the sheet cannot continue. Closed, so the sheet maps each to one line
/// and no value (a password) can end up in a message.
enum LuskoCloudFormIssue: Equatable, Sendable {
    case labelMissing
    case labelTooLong
    case fieldMissing(String)
    case fieldInvalid(String)
    case fieldUnknown(String)
    case clientIDInvalid
    case clientSecretInvalid
    /// Client entry on a provider that signs in with a form, or form fields on an OAuth one.
    case notForThisProvider
    case tooManyAccounts
}

enum LuskoCloudSetupForm {
    static let maxValueLength = 4096
    static let maxClientSecretLength = 512

    // MARK: Validation

    /// All problems with `input`, in table order. Empty means the sheet may continue.
    /// `existingCount` is the number of accounts already in `config.json`.
    static func validate(_ input: LuskoCloudSetupInput, existingCount: Int) -> [LuskoCloudFormIssue] {
        var issues: [LuskoCloudFormIssue] = []
        if existingCount >= LuskoCloudMountConfig.maxAccounts { issues.append(.tooManyAccounts) }

        let label = input.label.trimmingCharacters(in: .whitespacesAndNewlines)
        if label.isEmpty { issues.append(.labelMissing) }
        else if label.count > LuskoCloudAccount.maxLabelLength { issues.append(.labelTooLong) }

        switch LuskoCloudProviders.provider(for: input.kind).auth {
        case .oauth:
            if !input.fields.isEmpty { issues.append(.notForThisProvider) }
            if let client = input.userClient {
                if !LuskoCloudBuildClients.isPlausibleClientID(client.clientID) {
                    issues.append(.clientIDInvalid)
                }
                if let secret = client.clientSecret, !isPlausibleSecret(secret, limit: maxClientSecretLength) {
                    issues.append(.clientSecretInvalid)
                }
            }
        case .megaSDK:
            if input.userClient != nil { issues.append(.notForThisProvider) }
            issues += validateMega(input.fields)
        case .form(let table):
            if input.userClient != nil { issues.append(.notForThisProvider) }
            let known = Set(table.map(\.key))
            for key in input.fields.keys.sorted() where !known.contains(key) {
                issues.append(.fieldUnknown(key))
            }
            for field in table {
                let raw = input.fields[field.key] ?? ""
                let value = field.isSecret ? raw : raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if value.isEmpty {
                    if field.isRequired { issues.append(.fieldMissing(field.key)) }
                    continue
                }
                if !isValidFieldValue(value, field: field, kind: input.kind) {
                    issues.append(.fieldInvalid(field.key))
                }
            }
        }
        return issues
    }

    /// The MEGA sheet: an email, and optionally a password and a 2FA code. A missing password is
    /// not an issue here: the sign-in step decides whether a stored session can stand in for it.
    private static func validateMega(_ fields: [String: String]) -> [LuskoCloudFormIssue] {
        var issues: [LuskoCloudFormIssue] = []
        let known = Set(LuskoCloudProviders.megaFields.map(\.key))
        for key in fields.keys.sorted() where !known.contains(key) { issues.append(.fieldUnknown(key)) }
        let email = (fields["email"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if email.isEmpty { issues.append(.fieldMissing("email")) }
        else if !LuskoCloudAccount.isPlausibleMegaAccount(email) { issues.append(.fieldInvalid("email")) }
        if let password = fields["password"], !password.isEmpty,
           password.count > maxValueLength || containsControl(password) { issues.append(.fieldInvalid("password")) }
        if let code = fields["code"], !code.isEmpty,
           code.trimmingCharacters(in: .whitespacesAndNewlines).range(of: #"^[0-9]{6}$"#, options: .regularExpression) == nil {
            issues.append(.fieldInvalid("code"))
        }
        return issues
    }

    private static func isPlausibleSecret(_ value: String, limit: Int) -> Bool {
        !value.isEmpty && value.count <= limit && !containsControl(value)
            && value.rangeOfCharacter(from: .whitespaces) == nil
    }

    private static func containsControl(_ value: String) -> Bool {
        value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || $0.value == 0x7F }
    }

    private static func isValidFieldValue(_ value: String, field: LuskoCloudFormField,
                                          kind: LuskoCloudProviderKind) -> Bool {
        guard value.count <= maxValueLength, !containsControl(value) else { return false }
        if field.isSecret { return true }
        switch (kind, field.key) {
        case (.s3, "provider"):
            return matches(value, #"^[A-Za-z0-9._-]{1,40}$"#)
        case (.s3, "access_key_id"):
            return matches(value, #"^\S{1,256}$"#)
        case (.s3, "region"):
            return matches(value, #"^[A-Za-z0-9._-]{1,64}$"#)
        case (.s3, "endpoint"):
            // A bare host or a full URL. Anything with a scheme must be http or https,
            // and no user info (a password in a URL would land in the config as text).
            guard !value.contains(where: \.isWhitespace) else { return false }
            if value.contains("://") { return isHTTPURLWithHost(value) }
            return matches(value, #"^[A-Za-z0-9.-]+(:[0-9]{1,5})?(/\S*)?$"#)
        case (.webdav, "url"):
            return isHTTPURLWithHost(value)
        case (.webdav, "vendor"):
            return matches(value, #"^[A-Za-z0-9._-]{1,40}$"#)
        case (.webdav, "user"), (.sftp, "user"), (.ftp, "user"):
            return value.count <= 128
        case (.sftp, "host"), (.ftp, "host"):
            return matches(value, #"^[A-Za-z0-9.:\-\[\]]{1,253}$"#)
        case (.sftp, "key_file"):
            return value.hasPrefix("/") || value.hasPrefix("~/")
        case (.sftp, "port"), (.ftp, "port"):
            // 1 to 65535. rc takes it as text, so it is checked as a number here.
            guard matches(value, #"^[0-9]{1,5}$"#), let port = Int(value) else { return false }
            return (1...65535).contains(port)
        case (.ftp, "tls"):
            return ftpTLSModes.contains(value)
        default:
            return false
        }
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }

    private static func isHTTPURLWithHost(_ value: String) -> Bool {
        guard !value.contains(where: \.isWhitespace),
              let url = URL(string: value),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return false }
        return true
    }

    // MARK: Ids

    /// A new account id from its label: lowercase, digits and hyphens, at most 40
    /// characters, unique among `existing`. Falls back to the provider name when the
    /// label has nothing usable in it. Nil only if 99 collisions in a row (cap is 32).
    static func accountID(label: String, kind: LuskoCloudProviderKind, existing: Set<String>) -> String? {
        var slug = ""
        var lastWasHyphen = true // so a leading separator is dropped
        for scalar in label.lowercased().unicodeScalars {
            let isAlnum = (scalar.value >= 0x30 && scalar.value <= 0x39) || (scalar.value >= 0x61 && scalar.value <= 0x7A)
            if isAlnum {
                slug.unicodeScalars.append(scalar)
                lastWasHyphen = false
            } else if !lastWasHyphen {
                slug += "-"
                lastWasHyphen = true
            }
        }
        while slug.hasSuffix("-") { slug.removeLast() }
        if slug.isEmpty { slug = kind.rawValue }
        let base = String(slug.prefix(LuskoCloudAccount.maxIDLength - 3))
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let root = base.isEmpty ? kind.rawValue : base
        if !existing.contains(root) { return root }
        for number in 2...99 {
            let candidate = "\(root)-\(number)"
            if !existing.contains(candidate) { return candidate }
        }
        return nil
    }

    // MARK: rc parameters

    /// The `parameters` object for rc `config/create`. Form providers: every non-empty
    /// field. OAuth providers: only `client_id` / `client_secret`, and only when the
    /// resolved client names one (rclone's built-in client otherwise).
    /// Precondition: `validate` returned no issues.
    static func createParameters(for input: LuskoCloudSetupInput,
                                 client: LuskoCloudClient) -> [String: LuskoJSONValue] {
        var parameters: [String: LuskoJSONValue] = [:]
        switch LuskoCloudProviders.provider(for: input.kind).auth {
        case .oauth:
            if let id = client.clientID { parameters["client_id"] = .string(id) }
            if let secret = client.clientSecret { parameters["client_secret"] = .string(secret) }
        case .megaSDK:
            // The sign-in goes to the MEGA SDK, never to rclone: no rc parameter is built from it.
            break
        case .form(let table):
            for field in table {
                let raw = input.fields[field.key] ?? ""
                let value = field.isSecret ? raw : raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { parameters[field.key] = .string(value) }
            }
            if input.kind == .ftp { applyFTPTLS(input.fields["tls"], to: &parameters) }
        }
        return parameters
    }

    /// The FTP TLS choice as rclone's two options. rclone's `tls` is IMPLICIT FTPS and
    /// `explicit_tls` is explicit FTPES (backend/ftp/ftp.go:71, :80); they cannot both be
    /// set. "off" and an empty choice set neither.
    static func applyFTPTLS(_ choice: String?, to parameters: inout [String: LuskoJSONValue]) {
        parameters["tls"] = nil
        parameters["explicit_tls"] = nil
        switch choice?.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "implicit"?: parameters["tls"] = .string("true")
        case "explicit"?: parameters["explicit_tls"] = .string("true")
        default: break
        }
    }

    /// The FTP TLS choices the form offers. Values, not labels.
    static let ftpTLSModes: Set<String> = ["off", "explicit", "implicit"]

    /// Every value in `input` that must never be logged or kept: secret form fields
    /// and the user's client secret. Used to register them with `LuskoRedaction` for
    /// the length of the call.
    static func secretValues(of input: LuskoCloudSetupInput) -> [String] {
        var values: [String] = []
        switch LuskoCloudProviders.provider(for: input.kind).auth {
        case .form(let table):
            for field in table where field.isSecret {
                if let value = input.fields[field.key], !value.isEmpty { values.append(value) }
            }
        case .megaSDK:
            for field in LuskoCloudProviders.megaFields where field.isSecret {
                if let value = input.fields[field.key], !value.isEmpty { values.append(value) }
            }
        case .oauth:
            break
        }
        if let secret = input.userClient?.clientSecret, !secret.isEmpty { values.append(secret) }
        return values
    }
}
