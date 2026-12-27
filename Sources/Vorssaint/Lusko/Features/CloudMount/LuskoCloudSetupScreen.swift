// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H5. What the Add account sheet shows at each step of the H4 setup
// session (docs/lusko/WPH-CLOUD-MOUNT.md §7.5, §16, §18).
//
// TEST-LINKED and PURE. The sheet in `Surface/` draws `LuskoCloudSetupScreen` and
// the field copy below; it decides no wording and no enabled flag itself.
//
// Steps: choose a provider, fill in details (form providers type keys; OAuth
// providers get "Continue in browser" and an Advanced disclosure for their own
// client), then the session's phases: starting, WAITING FOR YOUR BROWSER (with
// Cancel), checking the connection, then connected or a failure. Every failure
// that the session reports as "nothing was saved" says so.

import Foundation

/// Where the sheet is. `.session` carries the H4 phase as the session reports it.
enum LuskoCloudSetupStep: Equatable, Sendable {
    case chooseProvider
    case details
    case session(LuskoCloudSetupPhase)
}

enum LuskoCloudSetupMode: Equatable, Sendable {
    case add
    /// "Sign in again" on a kept account, by its label.
    case reconnect(label: String)
}

/// The buttons along the bottom of the sheet.
enum LuskoCloudSetupButton: Equatable, Sendable {
    case back
    case cancel
    case continueInBrowser
    case connect
    case tryAgain
    case mountNow
    case done

    var title: String {
        switch self {
        case .back:              return "Back"
        case .cancel:            return "Cancel"
        case .continueInBrowser: return "Continue in Browser"
        case .connect:           return "Connect"
        case .tryAgain:          return "Try Again"
        case .mountNow:          return "Mount Now"
        case .done:              return "Done"
        }
    }
}

struct LuskoCloudSetupScreen: Equatable, Sendable {
    let title: String
    let detail: String?
    let tone: LuskoCloudTone
    let showsSpinner: Bool
    /// The form is shown and editable.
    let showsForm: Bool
    let formEditable: Bool
    let leading: LuskoCloudSetupButton?
    let secondary: LuskoCloudSetupButton?
    let primary: LuskoCloudSetupButton?
    /// The network notice (§6.2) is shown on the provider and details steps.
    let showsNetworkNotice: Bool
}

enum LuskoCloudSetupSheetStrings {
    static let chooseTitle = "Add a cloud account"
    static let chooseDetail = "Choose where your files are. You can add more accounts later."
    static let signInWithBrowser = "Sign in with your browser"
    static let s3Line = "Access key and secret"
    static let webdavLine = "Server address and password"
    static let sftpLine = "Host and key or password"
    static let b2Line = "Application key ID and key"
    static let ftpLine = "Host, login and encryption"
    static let megaLine = "Email, password and code"
    static let megaFormDetail = "Lusko signs in to MEGA and checks that your files load. Nothing is saved until that works. If you are already signed in through Capture+, leave the password empty."
    static let megaCodeTitle = "Enter your authentication code"
    static let megaCodeDetail = "MEGA sent a 6-digit code to your authenticator app. Nothing was saved yet."
    static let megaWrongCodeDetail = "That code was not accepted. Enter the current 6-digit code."
    static let megaLoadingTitle = "Loading your MEGA files"
    static let megaLoadingDetail = "The first time can take a minute."
    static let megaDeleteNotice = "Deleting a file or folder on this mount moves it to MEGA's Rubbish Bin. Folders with more than about 4,500 items cannot be listed and show \"Folder too large\"."

    static func addTitle(_ provider: String) -> String { "Add \(provider)" }
    static func reconnectTitle(_ label: String) -> String { "Sign in to \(label) again" }
    static func oauthDetail(_ provider: String) -> String {
        "Lusko opens \(provider) in your browser. Sign in there, then come back here. Lusko never sees your password."
    }
    static let formDetail = "Lusko checks these details by listing your top folder. Nothing is saved until that works."
    static let reconnectFormDetail = "Enter the details again. Lusko checks them by listing your top folder."

    static let starting = "Starting…"
    static let startingDetail = "Getting the sign-in ready."
    static let openingBrowser = "Opening your browser…"
    static let waitingTitle = "Waiting for your browser"
    static func waitingDetail(_ provider: String) -> String {
        "Finish signing in to \(provider) in your browser. This window moves on by itself when you are done."
    }
    static let checkingTitle = "Checking the connection"
    static let checkingDetail = "Lusko is listing your top folder. Nothing is saved until this works."
    static func connectedTitle(_ label: String) -> String { "\(label) is connected" }
    static func connectedDetail(_ location: String) -> String { "It appears in Finder as \(location) when it is mounted." }
    static let reconnectedDetail = "The account is signed in again."
    static let portBusyTitle = LuskoCloudSetupStrings.portBusy
    static let portBusyDetail = "Another app on this Mac is using the sign-in port. Finish or close that sign-in, then try again."
    static let failedTitle = "Could not connect"
    static let cancelledTitle = "Sign-in cancelled"

    static let nameLabel = "Name"
    static let namePlaceholder = "My Dropbox"
    static let advanced = "Use your own OAuth client"
    static let advancedDetail = "Optional. Only if you created an OAuth client with this provider. The secret is stored in Lusko's encrypted cloud config, never in config.json."
    static let clientID = "Client ID"
    static let clientSecret = "Client secret (optional)"
    static let chooseKeyFile = "Choose…"
}

// MARK: - Field copy

struct LuskoCloudFieldCopy: Equatable, Sendable {
    let label: String
    let placeholder: String
    /// A fixed list the field picks from, or empty for free text.
    let choices: [String]
}

enum LuskoCloudSetupCopy {
    static func providerLine(_ kind: LuskoCloudProviderKind) -> String {
        switch kind {
        case .drive, .onedrive, .dropbox, .box, .pcloud: return LuskoCloudSetupSheetStrings.signInWithBrowser
        case .s3:     return LuskoCloudSetupSheetStrings.s3Line
        case .webdav: return LuskoCloudSetupSheetStrings.webdavLine
        case .sftp:   return LuskoCloudSetupSheetStrings.sftpLine
        case .b2:     return LuskoCloudSetupSheetStrings.b2Line
        case .ftp:    return LuskoCloudSetupSheetStrings.ftpLine
        case .mega:   return LuskoCloudSetupSheetStrings.megaLine
        }
    }

    /// Labels for the keys in `LuskoCloudProviders` forms. Unknown keys fall back to the key.
    static func field(_ key: String, kind: LuskoCloudProviderKind) -> LuskoCloudFieldCopy {
        switch (kind, key) {
        case (.s3, "provider"):
            return LuskoCloudFieldCopy(label: "Service", placeholder: "AWS",
                                       choices: ["AWS", "Cloudflare", "Wasabi", "DigitalOcean", "Minio", "Other"])
        case (.s3, "access_key_id"):
            return LuskoCloudFieldCopy(label: "Access key ID", placeholder: "AKIA…", choices: [])
        case (.s3, "secret_access_key"):
            return LuskoCloudFieldCopy(label: "Secret access key", placeholder: "Required", choices: [])
        case (.s3, "region"):
            return LuskoCloudFieldCopy(label: "Region", placeholder: "Optional, for example us-east-1", choices: [])
        case (.s3, "endpoint"):
            return LuskoCloudFieldCopy(label: "Endpoint", placeholder: "Optional, for services other than AWS", choices: [])
        case (.webdav, "url"):
            return LuskoCloudFieldCopy(label: "Server address", placeholder: "https://cloud.example.com/remote.php/dav/files/me", choices: [])
        case (.webdav, "vendor"):
            return LuskoCloudFieldCopy(label: "Server type", placeholder: "other",
                                       choices: ["nextcloud", "owncloud", "sharepoint", "fastmail", "other"])
        case (_, "user"):
            return LuskoCloudFieldCopy(label: "User name", placeholder: kind == .sftp ? "Required" : "Optional", choices: [])
        case (_, "pass"):
            return LuskoCloudFieldCopy(label: "Password", placeholder: kind == .sftp ? "Or use a key file" : "Optional", choices: [])
        case (.sftp, "host"):
            return LuskoCloudFieldCopy(label: "Host", placeholder: "server.example.com", choices: [])
        case (.sftp, "key_file"):
            return LuskoCloudFieldCopy(label: "Private key file", placeholder: "~/.ssh/id_ed25519", choices: [])
        case (.b2, "account"):
            return LuskoCloudFieldCopy(label: "Application key ID", placeholder: "Required", choices: [])
        case (.b2, "key"):
            return LuskoCloudFieldCopy(label: "Application key", placeholder: "Required", choices: [])
        case (.ftp, "host"):
            return LuskoCloudFieldCopy(label: "Host", placeholder: "ftp.example.com", choices: [])
        case (.sftp, "port"):
            return LuskoCloudFieldCopy(label: "Port", placeholder: "22", choices: [])
        case (.ftp, "port"):
            return LuskoCloudFieldCopy(label: "Port", placeholder: "21", choices: [])
        case (.ftp, "tls"):
            return LuskoCloudFieldCopy(label: "Encryption", placeholder: "off",
                                       choices: ["off", "explicit", "implicit"])
        case (.mega, "email"):
            return LuskoCloudFieldCopy(label: "Email", placeholder: "you@example.com", choices: [])
        case (.mega, "password"):
            return LuskoCloudFieldCopy(label: "Password", placeholder: "Empty uses your Capture+ sign-in", choices: [])
        case (.mega, "code"):
            return LuskoCloudFieldCopy(label: "Authentication code", placeholder: "6 digits", choices: [])
        default:
            return LuskoCloudFieldCopy(label: key, placeholder: "", choices: [])
        }
    }

    /// One plain sentence per validation issue, shown under the form. Never a value.
    static func issue(_ issue: LuskoCloudFormIssue, kind: LuskoCloudProviderKind) -> String {
        switch issue {
        case .labelMissing:          return "Give the account a name."
        case .labelTooLong:          return "The name can be at most 80 characters."
        case .fieldMissing(let key): return "\(field(key, kind: kind).label) is required."
        case .fieldInvalid(let key): return "\(field(key, kind: kind).label) does not look right."
        case .fieldUnknown:          return "This form has a field Lusko does not know."
        case .clientIDInvalid:       return "The client ID cannot contain spaces or quotes."
        case .clientSecretInvalid:   return "The client secret cannot contain spaces."
        case .notForThisProvider:    return "These details do not apply to this provider."
        case .tooManyAccounts:       return "Lusko can hold 32 cloud accounts. Remove one to add another."
        }
    }
}

// MARK: - Screens

enum LuskoCloudSetupScreens {
    static func screen(step: LuskoCloudSetupStep, kind: LuskoCloudProviderKind?,
                       mode: LuskoCloudSetupMode, label: String,
                       location: String) -> LuskoCloudSetupScreen {
        let providerTitle = kind.map { LuskoCloudProviders.provider(for: $0).title } ?? ""
        let isOAuth: Bool
        if let kind, case .oauth = LuskoCloudProviders.provider(for: kind).auth { isOAuth = true } else { isOAuth = false }
        let isMega = kind == .mega
        let isReconnect: Bool
        if case .reconnect = mode { isReconnect = true } else { isReconnect = false }
        let title: String
        if case .reconnect(let name) = mode { title = LuskoCloudSetupSheetStrings.reconnectTitle(name) }
        else { title = LuskoCloudSetupSheetStrings.addTitle(providerTitle) }

        switch step {
        case .chooseProvider:
            return LuskoCloudSetupScreen(
                title: LuskoCloudSetupSheetStrings.chooseTitle, detail: LuskoCloudSetupSheetStrings.chooseDetail,
                tone: .neutral, showsSpinner: false, showsForm: false, formEditable: false,
                leading: nil, secondary: .cancel, primary: nil, showsNetworkNotice: true)

        case .details, .session(.idle):
            let detail = isOAuth ? LuskoCloudSetupSheetStrings.oauthDetail(providerTitle)
                : isMega ? LuskoCloudSetupSheetStrings.megaFormDetail
                : (isReconnect ? LuskoCloudSetupSheetStrings.reconnectFormDetail : LuskoCloudSetupSheetStrings.formDetail)
            return LuskoCloudSetupScreen(
                title: title, detail: detail, tone: .neutral, showsSpinner: false,
                showsForm: true, formEditable: true,
                leading: isReconnect ? nil : .back, secondary: .cancel,
                primary: isOAuth ? .continueInBrowser : .connect, showsNetworkNotice: !isReconnect)

        case .session(.checkingPort), .session(.creating):
            return working(title: LuskoCloudSetupSheetStrings.starting, detail: LuskoCloudSetupSheetStrings.startingDetail)
        case .session(.awaitingBrowser):
            return working(title: LuskoCloudSetupSheetStrings.openingBrowser, detail: nil)
        case .session(.waitingForSignIn):
            return working(title: LuskoCloudSetupSheetStrings.waitingTitle,
                           detail: LuskoCloudSetupSheetStrings.waitingDetail(providerTitle))
        case .session(.testing):
            if isMega {
                return working(title: LuskoCloudSetupSheetStrings.megaLoadingTitle,
                               detail: LuskoCloudSetupSheetStrings.megaLoadingDetail)
            }
            return working(title: LuskoCloudSetupSheetStrings.checkingTitle, detail: LuskoCloudSetupSheetStrings.checkingDetail)

        case .session(.done):
            return LuskoCloudSetupScreen(
                title: LuskoCloudSetupSheetStrings.connectedTitle(label),
                detail: isReconnect ? LuskoCloudSetupSheetStrings.reconnectedDetail
                                    : LuskoCloudSetupSheetStrings.connectedDetail(location),
                tone: .positive, showsSpinner: false, showsForm: false, formEditable: false,
                leading: nil, secondary: isReconnect ? nil : .done,
                primary: isReconnect ? .done : .mountNow, showsNetworkNotice: false)

        case .session(.failed(let failure)) where failure == .megaCodeRequired || failure == .megaWrongCode:
            // Not a failure to the owner: MEGA wants the code. The form comes back with the code field and
            // keeps what was typed, so one more field is all that is asked.
            return LuskoCloudSetupScreen(
                title: LuskoCloudSetupSheetStrings.megaCodeTitle,
                detail: failure == .megaWrongCode ? LuskoCloudSetupSheetStrings.megaWrongCodeDetail
                                                  : LuskoCloudSetupSheetStrings.megaCodeDetail,
                tone: failure == .megaWrongCode ? .caution : .neutral, showsSpinner: false,
                showsForm: true, formEditable: true,
                leading: nil, secondary: .cancel, primary: .connect, showsNetworkNotice: false)

        case .session(.failed(let failure)):
            let isPortBusy = failure == .portBusy
            let isInput: Bool
            if case .invalidInput = failure { isInput = true } else { isInput = false }
            return LuskoCloudSetupScreen(
                title: isPortBusy ? LuskoCloudSetupSheetStrings.portBusyTitle : LuskoCloudSetupSheetStrings.failedTitle,
                detail: isPortBusy ? LuskoCloudSetupSheetStrings.portBusyDetail : failure.message,
                tone: isPortBusy ? .caution : .critical, showsSpinner: false,
                // A refusal keeps what was typed (secrets aside), so Try Again edits it.
                showsForm: isInput, formEditable: isInput,
                leading: nil, secondary: .cancel, primary: .tryAgain, showsNetworkNotice: false)

        case .session(.cancelled):
            return LuskoCloudSetupScreen(
                title: LuskoCloudSetupSheetStrings.cancelledTitle, detail: nil, tone: .neutral,
                showsSpinner: false, showsForm: false, formEditable: false,
                leading: nil, secondary: nil, primary: .done, showsNetworkNotice: false)
        }
    }

    /// Every in-flight phase: a spinner, the reason, and Cancel. Cancel is ALWAYS
    /// there while the session runs, because `LuskoCloudSetupSession.cancel()` works
    /// from any phase and deletes the half-made remote.
    private static func working(title: String, detail: String?) -> LuskoCloudSetupScreen {
        LuskoCloudSetupScreen(
            title: title, detail: detail, tone: .progress, showsSpinner: true,
            showsForm: false, formEditable: false,
            leading: nil, secondary: .cancel, primary: nil, showsNetworkNotice: false)
    }
}
