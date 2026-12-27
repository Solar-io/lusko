// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io

// Who the app and the root fan helper trust: each other, as signed by the team
// that built them. build.sh compiles a generated copy of this file in its place
// (Tools/lusko-fan-signing.sh), with the team of the Developer ID it signs with.
// These are the values of a build that has none, and they trust nobody.
enum FanControlSigning {
    static let teamID = ""
    #if VORSSAINT_DEVELOPMENT
    static let appBundleID = "cloud.noet.lusko.dev"
    static let helperID = "cloud.noet.lusko.dev.fan-control"
    #else
    static let appBundleID = "cloud.noet.lusko"
    static let helperID = "com.vorssaint.utils.fan-control"
    #endif
}
