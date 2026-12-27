// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H1. The rclone rc request shape and the error mapping (port of
// Stash `app/browser/cloud/rc-client.ts`: `RC_METHODS`, `RcError`, `cloudLoginReason`).
// docs/lusko/WPH-CLOUD-MOUNT.md §3.
//
// TEST-LINKED and PURE. The socket transport (HTTP/1.1 over AF_UNIX, basic auth)
// is `LuskoRcTransport`, implemented in Live/. Tests use a fake transport.
//
// SECRETS. An rc error body can echo the request's `input`, and an input can carry
// a password or a code. Classification reads the body's `error` field ALONE, as
// Stash does. The message text never leaves this file: callers get a closed
// `LuskoCloudLoginReason`, never the upstream string.

import Foundation

/// The rc methods Cloud Mount calls. The names are rclone's, verified against Stash.
enum LuskoRcMethod: String, CaseIterable, Sendable {
    case version = "core/version"
    case quit = "core/quit"
    case about = "operations/about"
    case list = "operations/list"
    case configCreate = "config/create"
    case configUpdate = "config/update"
    case configGet = "config/get"
    case configDelete = "config/delete"
    case configProviders = "config/providers"
    case oauthStatus = "config/oauthstatus"
    case oauthStop = "config/oauthstop"
    case jobStatus = "job/status"
    case jobStop = "job/stop"
    case serveStart = "serve/start"
    case serveStop = "serve/stop"
    case serveList = "serve/list"
    case serveTypes = "serve/types"
    case vfsStats = "vfs/stats"
    case vfsForget = "vfs/forget"
    case vfsQueue = "vfs/queue"
    case vfsQueueSetExpiry = "vfs/queue-set-expiry"
    // Share Files. No purge and no recursive delete is nameable here.
    case copyFile = "operations/copyfile"
    case deleteFile = "operations/deletefile"
    case removeEmptyFolder = "operations/rmdir"
    case publicLink = "operations/publiclink"
    case stats = "core/stats"
    case jobList = "job/list"
    case jobStopGroup = "job/stopgroup"
}

/// One rc call: a method and its parameters.
struct LuskoRcRequest: Equatable, Sendable {
    let method: LuskoRcMethod
    let params: [String: LuskoJSONValue]

    init(_ method: LuskoRcMethod, _ params: [String: LuskoJSONValue] = [:]) {
        self.method = method
        self.params = params
    }

    /// The HTTP body. Rclone rc takes a JSON object.
    func body() throws -> Data {
        try JSONSerialization.data(withJSONObject: params.mapValues { $0.foundationObject })
    }
}

/// The transport seam. The Live implementation speaks HTTP over the rc unix socket.
protocol LuskoRcTransport: AnyObject {
    /// Sends one request. Returns the parsed JSON object, or throws `LuskoRcError`.
    func send(_ request: LuskoRcRequest) throws -> LuskoJSONValue
}

/// A sign-in or access failure, named by a closed, secret-free reason.
enum LuskoCloudLoginReason: String, Equatable, Sendable {
    /// The OAuth grant was revoked or its refresh token is gone (`invalid_grant`).
    case authExpired = "auth_expired"
    /// A refused password or key (`couldn't login`, `failed to authenticate`).
    case badCredentials = "bad_credentials"
    /// The provider's rate limit (429, 509, "Too many concurrent").
    case rateLimited = "rate_limited"
    /// No route to the provider.
    case network = "network"
    /// The server's certificate is not trusted (SFTP/WebDAV/FTP over TLS).
    case certUntrusted = "cert_untrusted"
    /// A sign-in failed for a reason this build does not name.
    case loginFailed = "login_failed"
}

/// An rc failure, mapped to one of four codes plus a closed login reason.
struct LuskoRcError: Error, Equatable, Sendable {
    enum Code: String, Sendable {
        case remoteUnavailable = "remote_unavailable"
        case notFound = "not_found"
        case writeDenied = "write_denied"
        case quota = "quota"
    }

    let code: Code
    let status: Int
    /// Set when the failure is a sign-in or access failure. Drives "Sign in again".
    let loginReason: LuskoCloudLoginReason?

    /// Maps an rc failure to a `LuskoRcError`. `body` is the raw response text.
    static func classify(status: Int, body: String) -> LuskoRcError {
        let errorText = errorField(of: body)
        if let reason = loginReason(for: errorText) {
            return LuskoRcError(code: .remoteUnavailable, status: 504, loginReason: reason)
        }
        // Quota and not-found text is matched on the error field as well. An echoed
        // `input` must not decide the class.
        if errorText.range(of: #"quota|storage full|insufficient storage|no space left"#,
                           options: [.regularExpression, .caseInsensitive]) != nil {
            return LuskoRcError(code: .quota, status: 507, loginReason: nil)
        }
        if status == 404 || errorText.range(of: #"not found|does not exist|directory not found|object not found"#,
                                            options: [.regularExpression, .caseInsensitive]) != nil {
            return LuskoRcError(code: .notFound, status: 404, loginReason: nil)
        }
        if status == 403 || errorText.range(of: #"permission denied|access ?denied|forbidden|read.only file ?system"#,
                                            options: [.regularExpression, .caseInsensitive]) != nil {
            return LuskoRcError(code: .writeDenied, status: 403, loginReason: nil)
        }
        return LuskoRcError(code: .remoteUnavailable, status: 504, loginReason: nil)
    }

    /// rc's body is `{"error": "...", "input": {...}}`. Only `error` is read. A body
    /// that is not JSON contributes nothing, so a raw HTML page cannot classify a call.
    static func errorField(of body: String) -> String {
        guard let data = body.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = object["error"] as? String else { return "" }
        return text
    }

    /// The login classifier, for the v1 providers. Order matters, as in Stash: the
    /// OAuth "token expired" text is checked before the generic login text.
    static func loginReason(for text: String) -> LuskoCloudLoginReason? {
        func matches(_ pattern: String) -> Bool {
            text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
        if matches(#"\binvalid_grant\b|maybe token expired\?|token expired and there's no refresh token|empty token found - please run"#) {
            return .authExpired
        }
        if matches(#"tls: failed to verify certificate: x509:|x509: certificate (signed by unknown authority|has expired|is not valid)"#) {
            return .certUntrusted
        }
        if matches(#"Rate limit reached|Try again|temporarily not available|Too many connections|Too many concurrent|\b429\b|\b509\b"#) {
            return .rateLimited
        }
        if matches(#"no such host|connection refused|network is unreachable|i/o timeout|TLS handshake|connection reset|dial tcp|context deadline exceeded"#) {
            return .network
        }
        if matches(#"couldn't login:|login with previous auth keys failed|failed to authenticate|401 Unauthorized|ssh: unable to authenticate"#) {
            return .badCredentials
        }
        return nil
    }
}

private extension LuskoJSONValue {
    /// The Foundation object `JSONSerialization` writes.
    var foundationObject: Any {
        switch self {
        case .null:            return NSNull()
        case .bool(let v):     return v
        case .int(let v):      return v
        case .double(let v):   return v
        case .string(let v):   return v
        case .array(let v):    return v.map(\.foundationObject)
        case .object(let v):   return v.mapValues(\.foundationObject)
        }
    }
}
