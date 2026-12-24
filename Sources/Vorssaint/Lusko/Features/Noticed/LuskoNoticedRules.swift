// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Lusko noticed: what is worth offering, which apps are never looked at, and the trigger a new snippet is given.
// Pure. TEST-LINKED.

import Foundation

enum LuskoNoticedRules {
    static let minimumLength = 8
    static let maximumLength = 200
    static let timesNeeded = 5
    static let daysNeeded = 2
    static let movesNeeded = 4
    static let window: TimeInterval = 30 * 24 * 3600
    static let snooze: TimeInterval = 14 * 24 * 3600
    static let nevers = 3

    // MARK: Which text

    /// The line as it would be offered, or nil when it must never be: not one line of 8 to 200 characters, neither two
    /// words nor an address, or anything that looks like a secret or a number.
    static func eligibleLine(_ raw: String) -> String? {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let breaks = CharacterSet.newlines.union(.controlCharacters)
        guard line.count >= minimumLength, line.count <= maximumLength,
              !line.unicodeScalars.contains(where: { breaks.contains($0) && $0 != "\u{200D}" }),
              !looksSecret(line) else { return nil }
        if isAddress(line) { return line }
        let words = line.split(whereSeparator: \.isWhitespace).filter { $0.contains { $0.isLetter || $0.isNumber } }
        guard words.count >= 2, line.contains(where: \.isLetter) else { return nil }
        return line
    }

    static func looksSecret(_ line: String) -> Bool {
        if FilerSecretCheck.looksLikeSecret(line) { return true }
        // A line about a password or a key, in English or German.
        if matches(line, #"(?i)\b(passwor[dt]|passcode|passphrase|kennwor[dt])\w*|\b(secret|pin|token|wifi|wi-fi|wlan|geheim|geheimnis)\b|\b(key|schlüssel)\s*:"#) {
            return true
        }
        // A named setting given a value (`HF_TOKEN=…`, `DB_PASS: …`): the underscore hides the word from the rule above.
        if matches(line, #"(?i)[a-z0-9]_(token|secret|pass|pwd|key)\s*[=:]\s*\S{6,}"#) { return true }
        // Card, account and phone numbers: nine digits or more, spaces and dashes allowed between them.
        if matches(line, #"(?:\d[ \-]?){8}\d"#) { return true }
        // One-time codes: a short number next to the word that says so.
        if matches(line, #"(?i)\b(code|otp|passcode|pin|verification|2fa)\b"#),
           matches(line, #"(?<!\d)(?:\d{4,8}|\d{3}[ \-]\d{3})(?!\d)"#) {
            return true
        }
        // Links that carry a login or a key.
        return matches(line, #"://[^/\s]*:[^/\s]*@"#)
            || matches(line, #"(?i)[?&#](token|key|apikey|api_key|secret|password|sig|signature|code|auth|access_token)="#)
    }

    /// An email address, a web address or a street address that is the whole line.
    static func isAddress(_ line: String) -> Bool {
        if matches(line, #"^[^\s@]+@[^\s@]+\.[A-Za-z]{2,}$"#) { return true }
        if matches(line, #"^(https?://|www\.)\S+\.\S+$"#)
            || matches(line, #"^[A-Za-z0-9\-]+(\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}/\S*$"#) { return true }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.address.rawValue) else { return false }
        let whole = NSRange(line.startIndex..., in: line)
        return detector.firstMatch(in: line, range: whole)?.range == whole
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    // MARK: Which apps

    /// Terminals and editors with one, remote desktop and virtual machines. Password managers are `LuskoNeverLearn`'s.
    static let neverApps: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "net.kovidgoyal.kitty", "org.alacritty", "io.alacritty",
        "com.github.wez.wezterm", "com.mitchellh.ghostty", "dev.warp.Warp-Stable", "co.zeit.hyper", "org.tabby",
        "com.termius-dmg.mac", "com.termius.mac", "com.raphaelamorim.rio", "dev.commandline.waveterm",
        "com.lemonmojo.RoyalTSX.App", "com.vandyke.SecureCRT",
        "com.microsoft.rdc.macos", "com.apple.ScreenSharing", "com.apple.RemoteDesktop", "com.teamviewer.TeamViewer",
        "com.philandro.anydesk", "com.p5sys.jump.mac.viewer", "com.realvnc.vncviewer", "com.citrix.receiver.icaviewer.mac",
        "com.nomachine.nxplayer", "com.vmware.horizon", "com.moonlight-stream.Moonlight", "com.carriez.rustdesk",
        "com.vmware.fusion", "org.virtualbox.app.VirtualBox", "org.virtualbox.app.VirtualBoxVM", "com.utmapp.UTM",
        "com.apple.loginwindow", "com.apple.SecurityAgent",
        "dev.warp.Warp-Preview", "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.vscodium",
        "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf", "dev.zed.Zed", "dev.zed.Zed-Preview",
        "com.google.android.studio",
    ]
    private static let neverPrefixes = ["com.parallels.", "com.jetbrains."]

    /// Lusko itself (release and developer builds) is one of them.
    static func isExcluded(_ bundleID: String?, added: [String], ownBundleID: String? = Bundle.main.bundleIdentifier,
                           defaults: UserDefaults = .standard) -> Bool {
        guard let bundleID else { return false }
        return bundleID == ownBundleID || bundleID.hasPrefix("cloud.noet.lusko") || neverApps.contains(bundleID)
            || neverPrefixes.contains { bundleID.hasPrefix($0) } || added.contains(bundleID)
            || LuskoNeverLearn.covers(bundleID, in: defaults)
    }

    // MARK: Snippets

    static func isCovered(_ line: String, by snippets: [TextSnippet]) -> Bool {
        snippets.contains { $0.replacement.contains(line) }
    }

    /// `;tfym` for "Thanks for your message", `;email` and `;link` for addresses, numbered when taken.
    static func trigger(for line: String, existing: [TextSnippet]) -> String {
        let oneWord = !line.contains(" ")
        let base: String
        if oneWord, line.contains("@") {
            base = ";email"
        } else if oneWord, isAddress(line) {
            base = ";link"
        } else {
            let initials = line.split(whereSeparator: \.isWhitespace)
                .compactMap { word in word.first { $0.isLetter || $0.isNumber } }
                .prefix(4)
            base = ";" + String(initials).lowercased()
        }
        var trigger = base
        var number = 2
        while TextSnippetSupport.triggerProblem(trigger, ignoresCase: true, others: existing) == .duplicate {
            trigger = base + String(number)
            number += 1
        }
        return trigger
    }
}
