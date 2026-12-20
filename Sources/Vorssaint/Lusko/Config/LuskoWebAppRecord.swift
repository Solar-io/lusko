// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-A → WP-C and WP-D. THE record type for a pinned web app.
//
// It lives here, in WP-A, deliberately: WP-C needs it to build a `WKWebView`
// and WP-D needs it to build a menu bar item, and if each package defined its
// own the two would drift within a week. WP-A owns the SHAPE; WP-C owns what
// is done with it.
//
// Ported from the pre-fork Lusko at
// `Sources/LuskoModules/WebPortal/WebAppConfig.swift`, with `ModuleID`
// (deleted with the old host) replaced by a plain string id.

import Foundation

// MARK: - Policies

/// How a link to a host outside the environment's allowed set is handled.
enum LuskoExternalLinkPolicy: String, Codable, Sendable, CaseIterable {
    /// The default. A pinned app panel with no address bar is a terrible
    /// browser, and someone who clicks an external link wants their real
    /// browser, with their real tabs and their real extensions.
    case openInDefaultBrowser
    /// For an internal app that legitimately spans hosts.
    case allowInPanel
    /// Show the blocked state and let the user choose.
    case ask
}

/// The memory trade-off, made explicit and made the user's.
enum LuskoKeepWarmPolicy: String, Codable, Sendable, CaseIterable {
    case always
    case grace
    case never

    /// Seconds after the panel closes before the web view is torn down.
    /// `nil` means never tear it down.
    var graceSeconds: Double? {
        switch self {
        case .always: return nil
        case .grace:  return 90
        case .never:  return 0
        }
    }
}

/// Offering presets is a compatibility workaround for sites that gate on the
/// UA string. The settings UI should say so in those words rather than dressing
/// it up as a feature.
enum LuskoUserAgentChoice: Codable, Sendable, Equatable, Hashable {
    case `default`
    case safari
    case chrome
    case custom(String)

    var stringValue: String? {
        switch self {
        case .default: return nil
        case .safari:
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        case .chrome:
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                + "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36"
        case .custom(let text): return text.isEmpty ? nil : text
        }
    }

    // Encoded as a tagged string so the file stays readable and hand-editable:
    // "default", "safari", "chrome", or "custom:<text>".
    init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "default": self = .default
        case "safari":  self = .safari
        case "chrome":  self = .chrome
        default:
            if raw.hasPrefix("custom:") {
                self = .custom(String(raw.dropFirst("custom:".count)))
            } else {
                self = .default
            }
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .default:          try container.encode("default")
        case .safari:           try container.encode("safari")
        case .chrome:           try container.encode("chrome")
        case .custom(let text): try container.encode("custom:\(text)")
        }
    }
}

// MARK: - Environment

/// One named environment of a pinned web app — "home" and "work" against the
/// same application, each with its own cookie jar.
struct LuskoWebEnvironment: Codable, Sendable, Identifiable, Equatable, Hashable {
    /// Stable and user-visible ("work", "home") rather than a UUID, precisely
    /// so a future global mode can be "select the environment whose id matches
    /// the current mode".
    var id: String
    var name: String
    var url: URL

    /// The isolated storage jar, passed to `WKWebsiteDataStore(forIdentifier:)`.
    ///
    /// **Generated once and never regenerated.** Changing it silently logs the
    /// user out of that environment, with no error and nothing to see. `nil`
    /// means one has not been assigned yet; `LuskoConfigStore` assigns it and
    /// WRITES IT BACK, because a value regenerated every launch is the same bug
    /// with extra steps.
    var dataStoreIdentifier: UUID?

    /// Hosts this environment may navigate to in-panel. Everything else is an
    /// external link. Defaults to the URL's own host.
    var allowedHosts: [String]

    /// Default false, pinned to this environment's exact host, and it should
    /// paint an undismissable warning strip when it is on.
    var allowsInsecureTLS: Bool

    init(id: String,
         name: String,
         url: URL,
         dataStoreIdentifier: UUID? = nil,
         allowedHosts: [String]? = nil,
         allowsInsecureTLS: Bool = false) {
        self.id = id
        self.name = name
        self.url = url
        self.dataStoreIdentifier = dataStoreIdentifier
        self.allowedHosts = allowedHosts ?? LuskoWebURLInput.defaultAllowedHosts(for: url)
        self.allowsInsecureTLS = allowsInsecureTLS
    }

    // Hand-written so `allowedHosts` can default to the URL's host when the
    // key is simply absent from a file someone typed, rather than decoding as
    // an empty list that blocks every navigation including the first one.
    enum CodingKeys: String, CodingKey {
        case id, name, url, dataStoreIdentifier, allowedHosts, allowsInsecureTLS
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A scheme-less "youtube.com" is a valid URL with no host; read it as
        // the address it means. Anything with a scheme is taken exactly as
        // written (`LuskoWebURLInput`).
        let rawURL = try c.decode(String.self, forKey: .url)
        guard let url = LuskoWebURLInput.normalized(rawURL) else {
            throw DecodingError.dataCorruptedError(
                forKey: .url, in: c, debugDescription: "Invalid URL string.")
        }
        self.init(id: try c.decode(String.self, forKey: .id),
                  name: try c.decodeIfPresent(String.self, forKey: .name)
                      ?? c.decode(String.self, forKey: .id),
                  url: url,
                  dataStoreIdentifier: try c.decodeIfPresent(UUID.self,
                                                             forKey: .dataStoreIdentifier),
                  allowedHosts: try c.decodeIfPresent([String].self, forKey: .allowedHosts),
                  allowsInsecureTLS: try c.decodeIfPresent(Bool.self,
                                                           forKey: .allowsInsecureTLS) ?? false)
    }
}

// MARK: - Record

/// A pinned web app.
///
/// Adding one is a config edit, not a code change. If adding one ever needs a
/// Swift change, this design has regressed and that is the bug.
struct LuskoWebAppRecord: Codable, Sendable, Identifiable, Equatable {
    var id: String
    var displayName: String
    var symbolName: String
    var environments: [LuskoWebEnvironment]
    var defaultEnvironmentID: String
    var userAgent: LuskoUserAgentChoice
    /// `WKWebView.pageZoom`, clamped to 0.5 … 3.0 by `problems`.
    var zoom: Double
    var keepWarm: LuskoKeepWarmPolicy
    var externalLinkPolicy: LuskoExternalLinkPolicy
    /// Whether this record wants its own menu bar item. Becomes
    /// `LuskoFeatureInstance.wantsStatusItem`.
    var showInMenuBar: Bool

    init(id: String,
         displayName: String,
         symbolName: String = "globe",
         environments: [LuskoWebEnvironment],
         defaultEnvironmentID: String? = nil,
         userAgent: LuskoUserAgentChoice = .default,
         zoom: Double = 1.0,
         keepWarm: LuskoKeepWarmPolicy = .grace,
         externalLinkPolicy: LuskoExternalLinkPolicy = .openInDefaultBrowser,
         showInMenuBar: Bool = false) {
        self.id = id
        self.displayName = displayName
        self.symbolName = symbolName
        self.environments = environments
        self.defaultEnvironmentID = defaultEnvironmentID ?? environments.first?.id ?? ""
        self.userAgent = userAgent
        self.zoom = zoom
        self.keepWarm = keepWarm
        self.externalLinkPolicy = externalLinkPolicy
        self.showInMenuBar = showInMenuBar
    }

    enum CodingKeys: String, CodingKey {
        case id, displayName, symbolName, environments, defaultEnvironmentID
        case userAgent, zoom, keepWarm, externalLinkPolicy, showInMenuBar
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            displayName: try c.decodeIfPresent(String.self, forKey: .displayName)
                ?? c.decode(String.self, forKey: .id),
            symbolName: try c.decodeIfPresent(String.self, forKey: .symbolName) ?? "globe",
            environments: try c.decodeIfPresent([LuskoWebEnvironment].self,
                                                forKey: .environments) ?? [],
            defaultEnvironmentID: try c.decodeIfPresent(String.self,
                                                        forKey: .defaultEnvironmentID),
            userAgent: try c.decodeIfPresent(LuskoUserAgentChoice.self,
                                             forKey: .userAgent) ?? .default,
            zoom: try c.decodeIfPresent(Double.self, forKey: .zoom) ?? 1.0,
            keepWarm: try c.decodeIfPresent(LuskoKeepWarmPolicy.self,
                                            forKey: .keepWarm) ?? .grace,
            externalLinkPolicy: try c.decodeIfPresent(LuskoExternalLinkPolicy.self,
                                                      forKey: .externalLinkPolicy)
                ?? .openInDefaultBrowser,
            showInMenuBar: try c.decodeIfPresent(Bool.self, forKey: .showInMenuBar) ?? false
        )
    }

    // MARK: Environment resolution

    /// The environment to show.
    ///
    /// The fallback order is **selected → declared default → first**, and the
    /// middle step is the one that matters: falling straight back to
    /// `environments[0]` silently ignores the author's stated default, which is
    /// wrong the moment the list is reordered.
    func environment(selected: String?) -> LuskoWebEnvironment? {
        if let selected, let match = environments.first(where: { $0.id == selected }) {
            return match
        }
        if let declared = environments.first(where: { $0.id == defaultEnvironmentID }) {
            return declared
        }
        return environments.first
    }

    func environment(id: String) -> LuskoWebEnvironment? {
        environments.first(where: { $0.id == id })
    }

    // MARK: The instance this record contributes

    var instance: LuskoFeatureInstance {
        LuskoFeatureInstance(id: id,
                             title: displayName,
                             symbolName: symbolName,
                             wantsStatusItem: showInMenuBar)
    }

    // MARK: Validation

    /// Problems that make part of this record unreachable.
    ///
    /// A duplicate id is not a crash and not a parse error: the first entry
    /// wins and the second becomes configuration the user can see in the file
    /// and cannot use, with nothing to say why. Naming it is the whole fix.
    var problems: [LuskoConfigProblem] {
        var found: [LuskoConfigProblem] = []
        let scope = "webApps[\(id)]"

        if id.isEmpty {
            found.append(LuskoConfigProblem(
                scope: "webApps", severity: .error,
                detail: "A web app has an empty \"id\". Give it a stable id; it is "
                    + "what its settings and its menu bar position are remembered under."))
        }
        if id.contains("/") {
            found.append(LuskoConfigProblem(
                scope: scope, severity: .error,
                detail: "The id contains \"/\", which is the separator Lusko uses "
                    + "between a feature and one of its instances. Rename it."))
        }

        for duplicate in LuskoWebAppRecord.duplicates(in: environments.map(\.id)) {
            found.append(LuskoConfigProblem(
                scope: scope, severity: .error,
                detail: "Two environments share the id \"\(duplicate)\". Only the "
                    + "first can ever be selected; rename the other."))
        }

        if environments.isEmpty {
            found.append(LuskoConfigProblem(
                scope: scope, severity: .error,
                detail: "No environments. Add at least one with a \"url\"."))
        } else if environment(id: defaultEnvironmentID) == nil {
            found.append(LuskoConfigProblem(
                scope: scope, severity: .warning,
                detail: "The default environment \"\(defaultEnvironmentID)\" does not "
                    + "exist. \"\(environments[0].id)\" is being used instead."))
        }

        for environment in environments where environment.url.host() == nil {
            found.append(LuskoConfigProblem(
                scope: "\(scope).\(environment.id)", severity: .error,
                detail: "The url \"\(environment.url.absoluteString)\" has no host."))
        }

        for environment in environments where environment.allowsInsecureTLS {
            found.append(LuskoConfigProblem(
                scope: "\(scope).\(environment.id)", severity: .warning,
                detail: "allowsInsecureTLS is on. Certificate errors for "
                    + "\(environment.url.host() ?? "this host") will not be reported."))
        }

        if !(0.5...3.0).contains(zoom) {
            found.append(LuskoConfigProblem(
                scope: scope, severity: .warning,
                detail: "zoom \(zoom) is outside 0.5 … 3.0 and will be clamped."))
        }

        return found
    }

    /// Values that appear more than once, in first-appearance order. No `Set`
    /// iteration, so the report is stable run to run.
    static func duplicates(in values: [String]) -> [String] {
        var seen: Set<String> = []
        var reported: Set<String> = []
        var result: [String] = []
        for value in values {
            if seen.contains(value), !reported.contains(value) {
                reported.insert(value)
                result.append(value)
            }
            seen.insert(value)
        }
        return result
    }
}
