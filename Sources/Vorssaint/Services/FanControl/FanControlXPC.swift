// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum FanControlIdentifiers {
    static let appBundleID = FanControlSigning.appBundleID
    static let helperID = FanControlSigning.helperID
    static let plistName = "\(helperID).plist"

    // LUSKO: nil in a build without a Developer ID team, which must then accept no one.
    static let appCodeRequirement = codeRequirement(teamID: FanControlSigning.teamID,
                                                    identifier: appBundleID)
    static let helperCodeRequirement = codeRequirement(teamID: FanControlSigning.teamID,
                                                       identifier: helperID)

    /// LUSKO: only a Developer ID signature of this team and identifier passes.
    /// Development certificates do not: those builds have no hardened runtime,
    /// so other code could be loaded into them and speak to the root helper.
    static func codeRequirement(teamID: String, identifier: String) -> String? {
        func matches(_ value: String, _ pattern: String) -> Bool {
            value.range(of: pattern, options: .regularExpression) == value.startIndex..<value.endIndex
        }
        guard matches(teamID, "[A-Z0-9]{10}"), matches(identifier, "[A-Za-z0-9.-]+") else { return nil }
        return "anchor apple generic"
            + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
            + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
            + " and certificate leaf[subject.OU] = \"\(teamID)\""
            + " and identifier \"\(identifier)\""
    }
}

@objc protocol FanControlXPCProtocol {
    func status(withReply reply: @escaping (Data) -> Void)
    func startMaximumCooling(withReply reply: @escaping (Data) -> Void)
    func applyConfiguration(_ configuration: Data, withReply reply: @escaping (Data) -> Void)
    func heartbeat(withReply reply: @escaping (Data) -> Void)
    func restoreAutomatic(withReply reply: @escaping (Data) -> Void)
}

enum FanControlIPC {
    static func encode(_ response: FanControlResponse) -> Data {
        // Every value in this closed response model is JSON encodable. Keeping
        // one deterministic fallback avoids ever violating the XPC reply shape.
        (try? JSONEncoder().encode(response))
            ?? Data(#"{"succeeded":false,"snapshot":{"fans":[],"isCooling":false},"error":"controlFailed"}"#.utf8)
    }

    static func decode(_ data: Data) -> FanControlResponse? {
        try? JSONDecoder().decode(FanControlResponse.self, from: data)
    }

    static func encode(_ configuration: FanControlConfiguration) -> Data? {
        try? JSONEncoder().encode(configuration)
    }

    static func decodeConfiguration(_ data: Data) -> FanControlConfiguration? {
        guard let configuration = try? JSONDecoder().decode(FanControlConfiguration.self,
                                                              from: data),
              FanControlPolicy.validConfiguration(configuration) else { return nil }
        return configuration
    }
}
