// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The "About using Lusko" notice. Shown on first run (the second onboarding step), linked from Settings > About,
// and published as docs/DISCLAIMER.md (the README links that file). `markdown` is the single source for all three:
// Tests/LuskoDisclaimerTests.swift fails when docs/DISCLAIMER.md drifts from it.
// Written from the shared app-disclaimer template, minus its hosted-service section: Lusko runs only on the user's
// Mac. The sync paragraph describes what Lusko really does (Filer note sync to a server the person configures, off by
// default); it makes no encryption claim.
// English only, like the report window.

import Foundation

enum LuskoDisclaimer {
    static let title = "About using Lusko"

    /// Plain paragraphs, inline markdown (**bold**) only; "- " starts a bullet. Blank-line separated in `markdown`.
    static let blocks: [String] = [
        "**Lusko is provided as is, free, with no warranty and no support.** It is a personal project shared in case it is useful to you. There is no guarantee that it works, that it keeps working, or that it is suitable for any purpose.",
        "**Your data is your responsibility.**",
        "- Lusko stores your data on your own Mac.",
        "- Software can fail. An update, a bug or a mistake could damage or delete your data.",
        "- Keep your own backups. Use the built-in export and the automatic nightly backup, and copy them somewhere safe.",
        "- We do not keep backups of your data and cannot recover it for you.",
        "**Your data stays on your Mac unless you send it.** Problem reports and Share Files short links go through a Lusko service, so what you send that way reaches us. Other features connect to outside services or servers you set up. If you turn on Filer note sync, your notes are sent to the server you configure, so use one you trust. It is off by default.",
        "**No support.** You are welcome to report a problem or suggest an idea through the in-app \"Report a Problem or Idea\" option. Reports are read, but there is no promise of a reply, a fix or a timeline.",
        "**Limitation of liability.** To the fullest extent the law allows, the authors are not liable for any loss or damage, including loss of data, arising from using or being unable to use Lusko.",
        "By using Lusko, you accept these terms.",
    ]

    /// The text of docs/DISCLAIMER.md: a bullet sits directly under the line before it, everything else after a blank line.
    static var markdown: String {
        var out = "# \(title)"
        for block in blocks { out += (block.hasPrefix("- ") ? "\n" : "\n\n") + block }
        return out + "\n"
    }
}
